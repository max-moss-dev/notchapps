import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A session's task, running, waiting or over, as its panel shows it.
struct SessionTask {
    enum State: Equatable {
        case working, waiting, asking, done, interrupted

        var isOver: Bool { self == .done || self == .interrupted }

        var label: String {
            switch self {
            case .working: "Working"
            case .waiting: "Needs you"
            case .asking: "Asks you"
            case .done: "Done"
            case .interrupted: "Interrupted"
            }
        }

        var color: Color {
            switch self {
            case .working: ClaudeLook.soft
            case .waiting, .asking: Color(red: 0.95, green: 0.8, blue: 0.25)
            case .done: Color(red: 0.3, green: 0.8, blue: 0.5)
            case .interrupted: Color(red: 1, green: 0.72, blue: 0.35)
            }
        }

        /// The state of a session's row. `ClaudeCodeHooks` names its rows after what they are.
        static func of(_ activity: IslandService.Activity) -> State {
            let key = activity.key
            if key.hasPrefix("ask-") { return .asking }
            if key.hasPrefix("wait-") { return .waiting }
            if key.hasPrefix("done-") || activity.content.level == .history {
                return activity.content.status == .warning ? .interrupted : .done
            }
            return activity.waits ? .waiting : .working
        }
    }

    /// What `IslandService.expandedID` holds while this panel is open.
    let id: String
    /// The row the panel belongs to.
    let content: IslandContent
    let state: State
    var destination: AgentSessionDestination?
    /// When a session that is not running now last did something, in words.
    var lastActive: String?
    var dismiss: (() -> Void)?

    var canReply: Bool { state.isOver && destination?.resumeCommand != nil }
    var openTitle: String { destination?.source == "codex" ? "Open in Codex" : "Open in Claude" }
}

/// The open row of a task, the same for every state: what the task is and where it runs, then the answer (a finished
/// one, with a field to reply) or what it is doing now (a running one), and the buttons. As tall as what it says, up to
/// `bodyMost` of scrolling text.
struct IslandTaskPanel: View {
    let task: SessionTask
    /// The activity behind the row, when it has one (a recent session has none).
    var activity: IslandService.Activity?
    var indent: CGFloat = 42
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    @ObservedObject private var usage = ClaudeUsageStore.shared
    @State private var detail: ClaudeSessionDetail?
    @State private var textHeight: CGFloat = 0
    @State private var showsRequest = false

    static let bodyMost: CGFloat = 310

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                information
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(IslandHeightReporter { textHeight = $0 })
            }
            .frame(height: min(Self.bodyMost, textHeight))
            // Text that goes on below fades out; text that fits stays crisp to its last line.
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.9),
                                         .init(color: textHeight > Self.bodyMost ? .clear : .black, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            if task.canReply, let destination = task.destination {
                IslandReplyBox(destination: destination, options: task.content.replyOptions) {
                    withAnimation(IslandMotion.swipe) { service.expandedID = nil }
                }
            }
            buttons
        }
        .padding(.leading, indent)
        .padding(.trailing, 2)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(IslandHeightReporter { service.reportPanelHeight($0, for: task.id) })
        .task(id: task.destination?.session) { await usage.refresh() }
        .task(id: task.destination?.transcriptPath) {
            // A running session writes on: read it again every few seconds while the panel is open.
            let path = task.destination?.transcriptPath
            var seen: Date?
            while !Task.isCancelled {
                // Nothing written since the last look: nothing to read.
                let written = path.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
                if let written, written != seen {
                    seen = written
                    let read = await Task.detached(priority: .userInitiated) { ClaudeSessionDetail.read(transcript: path) }.value
                    if !Task.isCancelled, read != detail { detail = read }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    // MARK: What it says

    private var information: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if task.state.isOver {
                request
                if let answer = task.content.fullText ?? detail?.lastText {
                    Rectangle().fill(IslandLamp.warm.opacity(0.09)).frame(height: 0.5)
                    prose(answer, size: 12.5, opacity: 0.92)
                } else {
                    dim(task.state == .interrupted ? "Stopped before a reply." : "No reply to show.")
                }
                if let step = detail?.steps.last { dim("Last step · \(step)", lines: 1) }
            } else {
                if let now = current {
                    labelled(task.state == .working ? "Now" : "Waiting for") {
                        Text(now).font(.system(size: 12.5, weight: .medium)).foregroundStyle(IslandLamp.cream)
                            .lineLimit(3).textSelection(.enabled)
                    }
                }
                if task.state == .working, let said = detail?.lastText {
                    prose(said, size: 11.5, opacity: 0.74, lines: 4)
                }
                request
                if let steps = detail?.steps, !steps.isEmpty {
                    labelled("Recent steps") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                                Text(step).font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(IslandLamp.cream.opacity(0.45)).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title = detail?.title, title != task.content.title {
                Text(title).font(IslandLamp.title(14)).foregroundStyle(IslandLamp.cream).lineLimit(2)
            }
            HStack(spacing: 5) {
                // A recent session is only known by when it last wrote: it is not said to be done.
                Circle().fill(task.lastActive == nil ? task.state.color : IslandLamp.cream.opacity(0.4)).frame(width: 6, height: 6)
                Text(task.lastActive.map { "Last active \($0)" } ?? task.state.label)
                    .foregroundStyle(task.lastActive == nil ? task.state.color : IslandLamp.cream.opacity(0.6))
                if task.content.startedAt != nil, !task.state.isOver {
                    IslandLiveText(content: task.content) { Text($0).monospacedDigit().foregroundStyle(IslandLamp.cream.opacity(0.8)) }
                } else if task.state.isOver, let took = task.content.trailing {
                    Text("in \(took)").monospacedDigit().foregroundStyle(IslandLamp.cream.opacity(0.6))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            if !place.isEmpty { dim(place, lines: 2) }
            if let line = usageLine { dim(line, lines: 1) }
        }
    }

    /// The tokens this session has spent so far, and what they would cost at API prices.
    private var usageLine: String? {
        guard let id = task.destination?.session, let used = usage.usage(ofSession: id), used.tally.total > 0 else { return nil }
        var parts = ["\(TokenTally.short(used.tally.total)) tokens",
                     "\(TokenTally.short(used.tally.input + used.tally.cacheWrite + used.tally.cacheRead)) in",
                     "\(TokenTally.short(used.tally.output)) out"]
        if let cost = used.cost { parts.append("≈ " + IslandClaudeApp.money(cost)) }
        return parts.joined(separator: " · ")
    }

    /// The folder and branch, where it was started, when, and which model answers.
    private var place: String {
        let path = detail?.directory ?? task.destination?.directory
        let folder = path.map { ($0 as NSString).abbreviatingWithTildeInPath }
        let from: String? = switch detail?.entrypoint {
        case "claude-desktop": "Claude app"
        case "claude-vscode": "VS Code"
        case "cli": "Terminal"
        case "sdk-cli": "Script"
        default: nil
        }
        let started = detail?.startedAt.map { date -> String in
            let today = Calendar.current.isDateInToday(date)
            return "started " + date.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        }
        return [folder, detail?.branch.map { "⎇ \($0)" }, from, started, detail?.model.map(ClaudePricing.displayName)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The step under way, or what the session waits for.
    private var current: String? {
        let line = task.content.subtitle
        guard task.state == .asking else { return line }
        return [task.content.title, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// What was asked: the newest request, and what the session started with when that was something else.
    @ViewBuilder private var request: some View {
        if let first = detail?.firstPrompt {
            let latest = detail?.latestPrompt
            let long = [first, latest ?? ""].contains { $0.count > 110 || $0.contains("\n") }
            VStack(alignment: .leading, spacing: 6) {
                if let latest { asked("Asked now", latest, lines: 2) }
                asked(latest == nil ? "Request" : "Started with", first, lines: latest == nil ? 2 : 1)
                if long {
                    Button { withAnimation(OrcMotion.snappy) { showsRequest.toggle() } } label: {
                        Text(showsRequest ? "Show less" : "Show the whole request")
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ClaudeLook.soft)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                }
            }
        }
    }

    private func asked(_ title: String, _ text: String, lines: Int) -> some View {
        labelled(title) {
            Text(text).font(.system(size: 11.5)).foregroundStyle(IslandLamp.cream.opacity(0.72))
                .lineLimit(showsRequest ? nil : lines).textSelection(.enabled)
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.38))
            content()
        }
    }

    private func prose(_ text: String, size: CGFloat, opacity: Double, lines: Int? = nil) -> some View {
        Text(Self.markdown(text))
            .font(.system(size: size))
            .foregroundStyle(IslandLamp.cream.opacity(opacity))
            .lineSpacing(3)
            .lineLimit(lines)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dim(_ text: String, lines: Int? = nil) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.48)).lineLimit(lines)
    }

    // MARK: Buttons

    /// The only way from the notch to the session's own window.
    @ViewBuilder private var buttons: some View {
        let destination = task.destination.flatMap { $0.mayOpenSession ? $0 : nil }
        if destination != nil || task.dismiss != nil {
            HStack(spacing: 8) {
                if let destination {
                    button(task.openTitle, icon: "arrow.up.right.square") {
                        service.openSession(destination, from: activity, store: store)
                    }
                }
                if let dismiss = task.dismiss {
                    button("Dismiss", icon: "xmark") { withAnimation(OrcMotion.snappy) { dismiss() } }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func button(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .labelStyle(IslandActionLabelStyle(hasIcon: true))
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(IslandLamp.warm.opacity(0.12)))
                .foregroundStyle(IslandLamp.cream)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    /// Bold, italics, code and links rendered; line breaks and list dashes kept as written.
    private static func markdown(_ text: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        for run in result.runs where run.inlinePresentationIntent?.contains(.code) == true {
            result[run.range].font = .system(size: 11.5, design: .monospaced)
            result[run.range].backgroundColor = IslandLamp.warm.opacity(0.12)
        }
        return result
    }
}

/// The answers a finished turn offered as buttons, and a field to reply (text, pasted or dropped images).
struct IslandReplyBox: View {
    let destination: AgentSessionDestination
    let options: [String]
    let sent: () -> Void
    @State private var draft = ""
    @State private var images: [URL] = []
    @State private var failed = false
    @State private var note: String?

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !options.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                        Button { send(option, withImages: false) } label: {
                            Text(option).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(index == 0 ? IslandLamp.cream : IslandLamp.warm.opacity(0.14)))
                                .foregroundStyle(index == 0 ? IslandLamp.ink : IslandLamp.cream)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
            }
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images, id: \.self) { url in
                            ZStack(alignment: .topTrailing) {
                                if let image = NSImage(contentsOf: url) {
                                    Image(nsImage: image).resizable().scaledToFill().frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                Button { images.removeAll { $0 == url } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(IslandLamp.cream, .black.opacity(0.7))
                                }
                                .buttonStyle(.plain).offset(x: 5, y: -5)
                            }
                            .padding(.top, 5).padding(.trailing, 5)
                        }
                    }
                }
                .frame(height: 50)
            }
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    if draft.isEmpty {
                        Text("Reply or paste an image…").font(.system(size: 12.5)).foregroundStyle(IslandLamp.cream.opacity(0.4)).allowsHitTesting(false)
                    }
                    IslandReplyField(text: $draft, onSubmit: { send(draft, withImages: true) }, onPasteImage: pasteImage)
                }
                .frame(height: 22)
                Button { send(draft, withImages: true) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? IslandLamp.cream : IslandLamp.warm.opacity(0.25))
                .disabled(!canSend)
            }
            .padding(.leading, 12).padding(.trailing, 5).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(0.10)))
            .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in attach(providers); return true }
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.6))
            }
            if failed {
                Text("Could not find the agent command.").font(.system(size: 11)).foregroundStyle(.red.opacity(0.9))
            }
        }
    }

    /// An image on the clipboard (and no text) is attached; false leaves the paste to the text field.
    private func pasteImage() -> Bool {
        let board = NSPasteboard.general
        var added = false
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls where UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                images.append(url); added = true
            }
        }
        if !added, board.string(forType: .string) == nil, let image = (board.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first,
           let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let url = Self.folder().appendingPathComponent("\(UUID().uuidString).png")
            if (try? png.write(to: url)) != nil { images.append(url); added = true }
        }
        return added
    }

    private static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("orc-island-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Pasted or dropped images (data or files) become files the agent can read.
    private func attach(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                    let url = Self.folder().appendingPathComponent("\(UUID().uuidString).png")
                    guard (try? png.write(to: url)) != nil else { return }
                    DispatchQueue.main.async { images.append(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil),
                          UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return }
                    DispatchQueue.main.async { images.append(url) }
                }
            }
        }
    }

    @MainActor private func send(_ text: String, withImages: Bool) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attached = withImages ? images : []
        guard !typed.isEmpty || !attached.isEmpty else { return }
        var message = typed.isEmpty ? "See the attached image." : typed
        if !attached.isEmpty { message += "\n\n" + attached.map { "Image: \($0.path)" }.joined(separator: "\n") }
        switch destination.send(message) {
        case .started: sent()
        case .handedToApp:
            note = "Copied. Paste it into the session (⌘V)."
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { sent() }
        case .failed: failed = true
        }
    }
}


/// A one-line text field that sends on Return and lets the owner take an image off the clipboard when pasting.
private struct IslandReplyField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onPasteImage: () -> Bool

    final class Field: NSTextView {
        var onSubmit: () -> Void = {}
        var onPasteImage: () -> Bool = { false }

        override func paste(_ sender: Any?) {
            if onPasteImage() { return }
            pasteAsPlainText(sender)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v" {
                paste(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76, !event.modifierFlags.contains(.shift) { onSubmit() } else { super.keyDown(with: event) }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IslandReplyField
        init(_ parent: IslandReplyField) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = Field(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 12.5)
        view.textColor = NSColor(IslandLamp.cream)
        view.insertionPointColor = NSColor(IslandLamp.glow)
        view.textContainerInset = NSSize(width: 0, height: 3)
        // One line that scrolls sideways; the view must have a real size or it cannot be clicked.
        view.minSize = NSSize(width: 0, height: 22)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? Field else { return }
        view.onSubmit = onSubmit
        view.onPasteImage = onPasteImage
        if view.string != text { view.string = text }
    }
}
