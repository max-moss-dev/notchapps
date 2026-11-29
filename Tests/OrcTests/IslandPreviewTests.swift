import AppKit
import AVFoundation
import Testing
@testable import Orc

private let flat = IslandGeometry(screenFrame: NSRect(x: 0, y: 0, width: 1680, height: 1050), notch: CGSize(width: 0, height: 24),
                                  hasNotch: false)

private func png(width: Int, height: Int, shade: CGFloat = 0) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                               bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.setColor(NSColor(deviceRed: shade, green: 0.5, blue: 0.5, alpha: 1), atX: 0, y: 0)
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

private func picture(width: Int, height: Int, in folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("\(width)x\(height).png")
    try png(width: width, height: height).write(to: url)
    return url
}

/// A second of grey video.
private func video(width: Int, height: Int, in folder: URL) async throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("clip.mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                       AVVideoWidthKey: width, AVVideoHeightKey: height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32ARGB, nil, &buffer)
    let frame = try #require(buffer)
    for time in [0, 1] {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(time), timescale: 1)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return url
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("previews-\(UUID().uuidString)", isDirectory: true)
}

@Suite struct IslandPreviewTests {
    @Test func aPictureOrVideoIsReadForItsSizeAndOtherFilesAreNot() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try picture(width: 40, height: 30, in: folder)
        let shown = try #require(IslandPreview.picture(id: "a", url: url))
        #expect(shown.pixels == CGSize(width: 40, height: 30) && !shown.isVideo)
        #expect(IslandPreview.load(url, longest: 20)?.width == 20)
        let clip = try await video(width: 320, height: 180, in: folder)
        let played = await IslandPreview.video(id: "v", url: clip)
        #expect(played?.pixels == CGSize(width: 320, height: 180) && played?.isVideo == true)
        let text = folder.appendingPathComponent("not-a-picture.png")
        try Data("text".utf8).write(to: text)
        #expect(IslandPreview.picture(id: "b", url: text) == nil)
        #expect(await IslandPreview.video(id: "c", url: text) == nil)
    }

    @Test func theIslandGrowsToHoldAPreviewWithinItsLimits() {
        let wide = flat.previewSize(for: CGSize(width: 3000, height: 1000))
        #expect(wide.width == flat.widestWidth && wide.height >= IslandGeometry.previewLeast && wide.height < flat.tallestHeight)
        let tall = flat.previewSize(for: CGSize(width: 800, height: 2400))
        #expect(tall.width == flat.expandedWidth && tall.height == flat.tallestHeight)
        let large = flat.previewSize(for: CGSize(width: 2400, height: 1800))
        #expect(large.width > flat.expandedWidth && large.height == flat.tallestHeight)
        // A tiny picture is enlarged to a readable size, not blown up to fill the island.
        #expect(IslandGeometry.previewLimit(for: CGSize(width: 36, height: 18)) == CGSize(width: 360, height: 180))
        #expect(IslandGeometry.previewLimit(for: CGSize(width: 900, height: 600)) == CGSize(width: 900, height: 600))
    }

    @MainActor @Test func theIslandShowsAPreviewAndGoesBack() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        let shown = try #require(IslandPreview.picture(id: "a", url: picture(width: 1600, height: 1200, in: folder)))
        // A closed island shows no preview.
        service.showPreview(shown, store: store)
        #expect(service.preview == nil)
        service.setOpen(true, store: store, at: .launcher)
        let normal = service.size(in: store)
        service.showPreview(shown, store: store)
        #expect(service.preview == shown && service.bigView)
        #expect(service.size(in: store).height > normal.height && service.size(in: store).width > normal.width)
        #expect(service.staysWhenPointerLeaves(in: store))
        service.closePreview()
        #expect(service.preview == nil && !service.bigView && service.size(in: store) == normal)
        // A size the user dragged to comes back after the preview.
        service.setBig(true, store: store)
        let dragged = service.size(in: store)
        service.showPreview(shown, store: store)
        #expect(service.size(in: store).height >= dragged.height && service.size(in: store).width >= dragged.width)
        service.closePreview()
        #expect(service.size(in: store) == dragged)
        // The settings and closing the island forget the preview.
        service.showPreview(shown, store: store)
        service.showingSettings = true
        #expect(service.preview == nil && !service.bigView)
        service.showingSettings = false
        service.showPreview(shown, store: store)
        service.close(store: store)
        #expect(service.preview == nil && !service.bigView)
    }
}

/// Copied pictures are files of the shared storage: one each, deleted everywhere at once.
@MainActor
@Suite struct SharedPictureTests {
    private func make(_ folder: URL, _ board: NSPasteboard, _ shelf: ShelfStore) throws -> ClipboardHistory {
        let defaults = try #require(UserDefaults(suiteName: "shared-picture-\(UUID().uuidString)"))
        let history = ClipboardHistory(folder: folder.appendingPathComponent("clipboard"), shelf: shelf,
                                       pasteboard: board, defaults: defaults)
        history.announce = { _ in }
        return history
    }

    private func copy(_ data: Data, to board: NSPasteboard, _ history: ClipboardHistory) {
        board.clearContents()
        board.setData(data, forType: .png)
        history.check()
    }

    @Test func aCopiedPictureIsOneFileThatMediaListsAndDeletingItThereForgetsIt() throws {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let shelf = ShelfStore(root: folder.appendingPathComponent("shelf"))
        let history = try make(folder, board, shelf)
        let data = try png(width: 6, height: 4)
        copy(data, to: board, history)
        copy(try png(width: 5, height: 5), to: board, history)
        copy(data, to: board, history)
        #expect(history.items.count == 2 && shelf.items.count == 2)
        let item = history.items[0]
        let kept = try #require(history.storedItem(item))
        let url = try #require(history.imageURL(item))
        #expect(kept.capture == .clipboard && kept.name.hasPrefix("Copied ") && kept.id == item.stored)
        // Deleted in Media.
        try shelf.remove(kept)
        #expect(history.items.count == 1 && !FileManager.default.fileExists(atPath: url.path))
        // Deleted in Clipboard: it leaves Media too.
        history.delete(history.items[0])
        #expect(history.items.isEmpty && shelf.items.isEmpty)
    }

    @Test func aScreenshotOnTheClipboardIsNotKeptTwiceAndClearLeavesIt() throws {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let shelf = ShelfStore(root: folder.appendingPathComponent("shelf"))
        let history = try make(folder, board, shelf)
        let shot = try shelf.add(data: png(width: 8, height: 8), name: "Screenshot.png", capture: .screenshot)
        #expect(history.copy(stored: shot))
        history.check()
        #expect(history.copy(stored: shot))
        #expect(shelf.items.count == 1 && history.items.map(\.stored) == [shot.id])
        #expect(board.data(forType: .png) != nil)
        copy(try png(width: 3, height: 3, shade: 1), to: board, history)
        #expect(shelf.items.count == 2)
        // Clear forgets what the clipboard brought and leaves what the app captured.
        history.clear()
        #expect(shelf.items.map(\.id) == [shot.id] && shelf.url(for: shot) != nil)
    }

    @Test func picturesOfAnEarlierHistoryMoveToTheSharedStorage() throws {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let own = folder.appendingPathComponent("clipboard")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try png(width: 4, height: 4).write(to: own.appendingPathComponent("1-2.png"))
        NativeAppFile<[ClipItem]>("history.json", folder: own)
            .save([ClipItem(kind: .image, text: "4 × 4", imageFile: "1-2.png"), ClipItem(kind: .text, text: "word")])
        let shelf = ShelfStore(root: folder.appendingPathComponent("shelf"))
        let history = try make(folder, board, shelf)
        history.moveEarlierPictures()
        #expect(shelf.captures(.clipboard).count == 1 && history.items.count == 2)
        #expect(history.imageURL(history.items[0]) == shelf.url(for: shelf.items[0]))
        #expect(!FileManager.default.fileExists(atPath: own.appendingPathComponent("1-2.png").path))
        // A second run, and a restart, change nothing.
        history.moveEarlierPictures()
        #expect(try make(folder, board, shelf).items.map(\.stored) == history.items.map(\.stored) && shelf.items.count == 1)
    }
}
