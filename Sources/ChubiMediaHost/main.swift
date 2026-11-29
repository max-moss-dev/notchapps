import Darwin
import Foundation

// The NotchApps browser extension's native messaging host. The browser starts it (stdio, 4-byte length + JSON per
// message) and it relays each message as one JSON line to NotchApps' `media.sock`, and each line from there back to
// the extension. When NotchApps is not running it keeps trying to connect and drops what arrives meanwhile.

let socketPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/NotchApps/media.sock").path
let stdoutLock = NSLock()
let socketLock = NSLock()
var socketFD: Int32 = -1

signal(SIGPIPE, SIG_IGN)

func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var offset = 0
    while offset < bytes.count {
        let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if written <= 0 { return false }
        offset += written
    }
    return true
}

func readExactly(_ fd: Int32, _ count: Int) -> [UInt8]? {
    var buffer = [UInt8](repeating: 0, count: count)
    var offset = 0
    while offset < count {
        let got = buffer[offset...].withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if got <= 0 { return nil }
        offset += got
    }
    return buffer
}

/// One message to the extension.
func sendToExtension(_ json: [UInt8]) {
    var length = UInt32(json.count).littleEndian
    let header = withUnsafeBytes(of: &length) { Array($0) }
    stdoutLock.lock()
    _ = writeAll(STDOUT_FILENO, header + json)
    stdoutLock.unlock()
}

func connectSocket() -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        socketPath.withCString { name in _ = strncpy(buffer.baseAddress!.assumingMemoryBound(to: CChar.self), name, capacity - 1) }
    }
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if result != 0 { close(fd); return -1 }
    return fd
}

// NotchApps → extension: connect, say hello so the extension resends its state, relay lines; reconnect when it goes.
Thread.detachNewThread {
    while true {
        let fd = connectSocket()
        // NotchApps is not running (or is just starting): look again soon, so the notch fills right after launch.
        guard fd >= 0 else { usleep(400_000); continue }
        socketLock.lock(); socketFD = fd; socketLock.unlock()
        let hello = "{\"type\":\"hello\",\"browserPID\":\(getppid())}\n"
        socketLock.lock(); _ = writeAll(fd, Array(hello.utf8)); socketLock.unlock()
        sendToExtension(Array("{\"type\":\"hello\"}".utf8))
        var pending = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let got = read(fd, &buffer, buffer.count)
            if got <= 0 { break }
            pending.append(contentsOf: buffer[0..<got])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Array(pending[..<newline])
                pending.removeSubrange(...newline)
                if !line.isEmpty { sendToExtension(line) }
            }
        }
        socketLock.lock(); socketFD = -1; socketLock.unlock()
        close(fd)
        usleep(300_000)
    }
}

// Extension → NotchApps. JSON from the browser has no raw newlines, so each message is one line.
while let header = readExactly(STDIN_FILENO, 4) {
    let length = Int(UInt32(header[0]) | UInt32(header[1]) << 8 | UInt32(header[2]) << 16 | UInt32(header[3]) << 24)
    guard length > 0, length <= 1_048_576, let body = readExactly(STDIN_FILENO, length) else { break }
    socketLock.lock()
    if socketFD >= 0, !writeAll(socketFD, body + [UInt8(ascii: "\n")]) { shutdown(socketFD, SHUT_RDWR) }
    socketLock.unlock()
}
// The browser closed the connection (extension reloaded, browser quit).
exit(0)
