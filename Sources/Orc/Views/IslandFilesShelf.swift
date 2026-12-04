import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// One shelf item as the island shows it, with where its content lives on disk.
struct IslandShelfItem: Identifiable, Equatable {
    let item: ShelfItem
    /// The kept file (nil for a link).
    let fileURL: URL?
    /// A link's address.
    let link: URL?

    var id: String { item.id }
    var name: String { item.name }
    var kind: String { item.kind }

    var symbol: String {
        switch kind {
        case "video": "play.fill"
        case "audio": "waveform"
        case "link": "link"
        case "image": "photo"
        case "folder": "folder.fill"
        default: "doc.fill"
        }
    }
}

/// Thumbnails for the shelf and the pad, made by Quick Look (images, video frames, PDFs) and kept in memory.
@MainActor
final class IslandThumbnails: ObservableObject {
    static let shared = IslandThumbnails()
    @Published private(set) var images: [String: NSImage] = [:]
    private var pending = Set<String>()

    func request(_ key: String, url: URL, side: CGFloat = 160) {
        guard images[key] == nil, !pending.contains(key) else { return }
        pending.insert(key)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            let image = representation?.nsImage
            Task { @MainActor in
                self.pending.remove(key)
                self.images[key] = image ?? NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }

    func request(_ item: IslandShelfItem) {
        if let url = item.fileURL { request(item.id, url: url) }
    }
}

// MARK: Shelf

/// The Media app (id `files`): screenshots, screen recordings and what was carried to the notch, as thumbnails, each one dragged straight into another app (a chat
/// field, a mail, a browser upload) as the real file, with a lifted card under the pointer.
struct IslandFilesShelf: View {
    let app: MiniAppDefinition
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    let visible: Bool

    @ObservedObject private var shelf = ShelfStore.shared
    @State private var filter: String?
    @State private var problem: String?
    @Namespace private var chipSpace

    private static let filters: [(title: String, kind: String?)] = [("All", nil), ("Photos", "image"), ("Video", "video"),
                                                                    ("Audio", "audio"), ("Docs", "docs")]
    private let columns = [GridItem(.adaptive(minimum: IslandGeometry.shelfTile, maximum: IslandGeometry.shelfTile), spacing: 8)]

    private var items: [IslandShelfItem] {
        shelf.items.filter { item in
            switch filter {
            case nil: true
            case "docs": !["image", "video", "audio"].contains(item.kind)
            case let kind?: item.kind == kind
            }
        }
        // Screenshots and recordings pile up here; the grid draws only what is on screen.
        .prefix(500)
        .compactMap(shelf.entry(for:))
    }

    var body: some View { page.islandPreviews(service, store) }

    private var page: some View {
        let items = items
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(problem ?? "Drag into any app", systemImage: problem == nil ? "hand.draw" : "exclamationmark.triangle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandLamp.cream.opacity(0.5))
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                Spacer(minLength: 8)
                IslandHeaderButton(title: "Add files…", icon: "plus", kind: .add) { choose() }
                ForEach(Self.filters, id: \.title) { option in
                    chip(option.title, selected: filter == option.kind) {
                        withAnimation(OrcMotion.snappy) { filter = option.kind }
                    }
                }
            }
            .frame(height: 24)

            if items.isEmpty { emptyState } else { grid(items) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(OrcMotion.gentle, value: shelf.items)
    }

    private func report(_ height: CGFloat) { service.resize(app, height: height) }

    private func grid(_ items: [IslandShelfItem]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    tile(item, index: index)
                }
            }
            .padding(.vertical, 2)
            // The row of filters above and the room around the grid.
            .modifier(IslandHeightReporter { report($0 + 8 + 24 + 8 + 12) })
        }
    }

    private func tile(_ item: IslandShelfItem, index: Int) -> some View {
        IslandKeptTile(item: item, service: service, store: store) { problem = $0 }
            .modifier(IslandMotion.Stagger(index: index, shown: visible))
    }

    /// Empty: the pad's dashed ring in lamplight, saying where files come from.
    private var emptyState: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [IslandLamp.glow.opacity(0.24), .clear], center: .center, startRadius: 2, endRadius: 34))
                    .frame(width: 68, height: 68)
                Circle()
                    .strokeBorder(IslandLamp.glow.opacity(0.5), style: StrokeStyle(lineWidth: 1.25, dash: [3, 4]))
                    .frame(width: 46, height: 46)
                Image(systemName: filter == nil ? "tray.and.arrow.down" : "line.3.horizontal.decrease")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(IslandLamp.glow)
            }
            .frame(width: 56, height: 56)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(filter == nil ? "The shelf is empty" : "Nothing of this kind yet")
                    .font(IslandLamp.title(14)).foregroundStyle(IslandLamp.cream)
                Text("Screenshots and recordings land here. Carry a file or folder to the notch to keep it too.")
                    .font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.58))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 300, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: IslandGeometry.shelfTile * 2, alignment: .center)
        .modifier(IslandMotion.Stagger(index: 0, shown: visible))
        .onAppear { report(8 + 24 + 8 + IslandGeometry.shelfTile * 2 + 12) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(IslandLamp.cream.opacity(selected ? 1 : 0.6))
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background {
                    // The selected plate slides between the chips on the filter's spring.
                    if selected {
                        Capsule().fill(IslandLamp.warm.opacity(0.16))
                            .overlay(Capsule().strokeBorder(IslandLamp.warm.opacity(0.12), lineWidth: 0.5))
                            .matchedGeometryEffect(id: "filter", in: chipSpace)
                    } else {
                        Capsule().fill(IslandLamp.warm.opacity(0.04))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Shelf"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { @MainActor in
            for url in urls {
                do { try await shelf.add(file: url) } catch { problem = error.localizedDescription }
            }
        }
    }
}

/// One thumbnail. Hover lights its edge and shows its name; pressing sinks it a little; dragging leaves a ghost behind.
struct IslandShelfTile: View {
    let item: IslandShelfItem
    let image: NSImage?
    let onOpen: () -> Void
    let onOpenOutside: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onMoved: (NSPoint) -> Void
    let onEnded: () -> Void

    @State private var hovering = false
    @State private var pressed = false
    @State private var lifted = false

    private let side = IslandGeometry.shelfTile

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            artwork
            // Pictures show themselves; anything else always carries its name.
            LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                .opacity(hovering || !["image", "video"].contains(item.kind) ? 1 : 0)
            Text(item.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(IslandLamp.cream)
                .lineLimit(1)
                .padding(.horizontal, 6).padding(.bottom, 5)
                .opacity(hovering || !["image", "video"].contains(item.kind) ? 1 : 0)
                .offset(y: hovering ? 0 : 1)
            if item.kind == "video" || item.kind == "audio" || item.kind == "link" {
                Image(systemName: item.symbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(IslandLamp.cream)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(.black.opacity(0.55)))
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovering ? IslandLamp.glow.opacity(0.8) : IslandLamp.warm.opacity(0.08), lineWidth: hovering ? 1.5 : 0.5)
        )
        .shadow(color: IslandMediaStyle.accent.opacity(hovering && !lifted ? 0.38 : 0), radius: 10)
        .scaleEffect(pressed ? 0.94 : 1)
        .opacity(lifted ? 0.3 : 1)
        .saturation(lifted ? 0 : 1)
        .animation(OrcMotion.press, value: pressed)
        .animation(OrcMotion.snappy, value: hovering)
        .animation(OrcMotion.gentle, value: lifted)
        .overlay(
            IslandMediaDragSurface(item: item, image: image,
                                   onHover: { hovering = $0 },
                                   onPress: { pressed = $0 },
                                   onClick: onOpen,
                                   onOpen: onOpenOutside,
                                   onCopy: onCopy,
                                   onDelete: onDelete,
                                   onLift: { up in
                                       lifted = up
                                       if !up { onEnded() }
                                   },
                                   onMoved: onMoved)
        )
        // Above the mouse surface, so that its press does not open or drag the file.
        .overlay(alignment: .topLeading) {
            if hovering && !lifted {
                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(Circle().fill(Color.black.opacity(0.72))).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Move to the Trash")
                .padding(4)
            }
        }
        .help(item.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityHint(["image", "video"].contains(item.kind) ? "Drag into another app, or click to see it large" : "Drag into another app, or click to open it")
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: Text("Move to Trash")) { onDelete() }
    }

    @ViewBuilder private var artwork: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: side, height: side)
                .transition(.opacity)
        } else {
            ZStack {
                IslandLamp.warm.opacity(0.07)
                Image(systemName: item.symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(IslandLamp.cream.opacity(0.45))
            }
        }
    }
}

// MARK: Dragging out

/// The tile's mouse handling in AppKit, because a SwiftUI `onDrag` cannot set the drag's look, follow it across the
/// screen or tell when it lands: an `NSDraggingSource` that writes the real file (a readable copy, see
/// `IslandShelfDrag.writer`) and carries a rendered card.
struct IslandMediaDragSurface: NSViewRepresentable {
    let item: IslandShelfItem
    let image: NSImage?
    let onHover: (Bool) -> Void
    let onPress: (Bool) -> Void
    let onClick: () -> Void
    /// "Open" in the right-click menu: always in the file's own app.
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onLift: (Bool) -> Void
    let onMoved: (NSPoint) -> Void

    func makeNSView(context: Context) -> IslandMediaDragView {
        let view = IslandMediaDragView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: IslandMediaDragView, context: Context) {
        view.item = item
        view.image = image
        view.onHover = onHover
        view.onPress = onPress
        view.onClick = onClick
        view.onOpen = onOpen
        view.onCopy = onCopy
        view.onDelete = onDelete
        view.onLift = onLift
        view.onMoved = onMoved
    }
}

final class IslandMediaDragView: NSView, NSDraggingSource {
    var item: IslandShelfItem?
    var image: NSImage?
    var onHover: ((Bool) -> Void)?
    var onPress: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onOpen: (() -> Void)?
    var onCopy: (() -> Void)?
    var onDelete: (() -> Void)?
    var onLift: ((Bool) -> Void)?
    var onMoved: ((NSPoint) -> Void)?

    private var downPoint: NSPoint?
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard item != nil else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        add("Open", "arrow.up.forward.app", #selector(chooseOpen))
        if item?.fileURL != nil { add("Show in Finder", "folder", #selector(chooseReveal)) }
        add("Copy", "doc.on.doc", #selector(chooseCopy))
        menu.addItem(.separator())
        add("Move to Trash", "trash", #selector(chooseDelete))
        return menu
    }

    @objc private func chooseOpen() {
        DispatchQueue.main.async { [onOpen] in onOpen?() }
    }

    @objc private func chooseReveal() {
        if let url = item?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc private func chooseCopy() {
        DispatchQueue.main.async { [onCopy] in onCopy?() }
    }

    @objc private func chooseDelete() {
        DispatchQueue.main.async { [onDelete] in onDelete?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        downPoint = event.locationInWindow
        dragging = false
        onPress?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let start = downPoint else { return }
        let moved = hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y)
        guard moved > 4 else { return }
        dragging = true
        onPress?(false)
        beginDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        onPress?(false)
        if !dragging, downPoint != nil { onClick?() }
        downPoint = nil
        dragging = false
    }

    private func beginDrag(with event: NSEvent) {
        guard let item, let writer = IslandShelfDrag.writer(for: item) else {
            NSSound.beep()
            return
        }
        let card = IslandShelfDrag.card(for: item, image: image)
        let point = convert(event.locationInWindow, from: nil)
        let frame = NSRect(x: point.x - card.size.width / 2, y: point.y - card.size.height / 2,
                           width: card.size.width, height: card.size.height)
        let dragItem = NSDraggingItem(pasteboardWriter: writer)
        dragItem.setDraggingFrame(frame, contents: card)
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        IslandController.shared.isDraggingFromShelf = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onHover?(false)
        onLift?(true)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        onMoved?(screenPoint)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        IslandController.shared.isDraggingFromShelf = false
        if operation != [] { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        onLift?(false)
    }
}

@MainActor
enum IslandShelfDrag {
    /// The kept file under its own name, so the receiving app shows "Sunset.jpg".
    static func writer(for item: IslandShelfItem) -> NSPasteboardWriting? {
        if let link = item.link { return link as NSURL }
        return item.fileURL.map { $0 as NSURL }
    }

    /// The card under the pointer: the thumbnail lifted on a soft shadow, with the name below it.
    static func card(for item: IslandShelfItem, image: NSImage?) -> NSImage {
        let renderer = ImageRenderer(content: IslandDragCard(item: item, image: image))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        return renderer.nsImage ?? image ?? NSWorkspace.shared.icon(for: .data)
    }
}

private struct IslandDragCard: View {
    let item: IslandShelfItem
    let image: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color(red: 0.17, green: 0.15, blue: 0.13)
                    Image(systemName: item.symbol).font(.system(size: 28, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.7))
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(IslandLamp.cream.opacity(0.85), lineWidth: 1.5))
            .rotationEffect(.degrees(-3))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            Text(item.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(IslandLamp.cream)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .frame(maxWidth: 140)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(16)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Helipad

/// The landing pad that slides out of the notch for a carried file: a ring that glows warmer as the file comes
/// closer, the carried thumbnails settling onto it, and a check once they are in the library.
struct IslandHelipadView: View {
    let helipad: IslandHelipad
    @ObservedObject private var thumbnails = IslandThumbnails.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var proximity: CGFloat { helipad.stage == .approaching ? helipad.proximity : 1 }
    /// The content arrives once the pad has slid out far enough to hold it.
    private var reveal: CGFloat { min(max((proximity - 0.35) / 0.5, 0), 1) }
    private var armed: Bool { helipad.armed || helipad.stage != .approaching }
    private var accent: Color { IslandMediaStyle.accent }

    /// Several places to drop: a tile for each; one place: the plain pad.
    private var showsTiles: Bool { helipad.stage == .approaching && helipad.targets.count > 1 }

    var body: some View {
        Group {
            if showsTiles { tiles } else { plain }
        }
        .opacity(reveal)
        .offset(y: (1 - reveal) * -10)
        .blur(radius: (1 - reveal) * 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(OrcMotion.snappy, value: armed)
        .animation(OrcMotion.bouncy, value: helipad.stage)
        .onAppear { requestThumbnails() }
        .onChange(of: helipad.items) { _ in requestThumbnails() }
        .accessibilityElement(children: .combine)
    }

    /// One tile per place the drop can go (Media, a character in Try-on...); the one under the pointer lights up.
    private var tiles: some View {
        HStack(spacing: 6) {
            ForEach(helipad.targets) { target in
                let hot = armed && helipad.armedTarget == target.id
                VStack(spacing: 5) {
                    ZStack {
                        Circle().strokeBorder(accent.opacity(hot ? 0.95 : 0.35), style: StrokeStyle(lineWidth: 1.5, dash: hot ? [] : [3, 4]))
                        if let url = target.image, let image = thumbnails.images[url.path] {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 38, height: 38).clipShape(Circle())
                        } else {
                            Image(systemName: target.symbol).font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(hot ? accent : IslandLamp.cream.opacity(0.7))
                        }
                    }
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(accent.opacity(hot ? 0.28 : 0.06)))
                    .scaleEffect(hot ? 1.14 : 1)
                    Text(target.title).font(.system(size: 10.5, weight: hot ? .bold : .medium)).lineLimit(1)
                        .foregroundStyle(IslandLamp.cream.opacity(hot ? 1 : 0.6))
                    Text(target.app).font(.system(size: 9, weight: .medium)).lineLimit(1)
                        .foregroundStyle(IslandLamp.cream.opacity(hot ? 0.7 : 0.35))
                }
                .frame(width: IslandDropZone.tileWidth - 6)
            }
        }
        .animation(OrcMotion.bouncy, value: helipad.armedTarget)
    }

    private var plain: some View {
        HStack(spacing: 14) {
            pad
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(IslandLamp.title(14))
                    .foregroundStyle(IslandLamp.cream)
                Text(subtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(IslandLamp.cream.opacity(0.58))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .id(titleKey)
            .transition(OrcMotion.arrive)
            .frame(maxWidth: 190, alignment: .leading)
        }
    }

    private var pad: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(armed ? 0.55 : 0.18 + 0.2 * proximity), .clear],
                                     center: .center, startRadius: 4, endRadius: 44))
                .frame(width: 88, height: 88)
                .blur(radius: 6)
            Circle()
                .strokeBorder(accent.opacity(armed ? 0.95 : 0.45),
                              style: StrokeStyle(lineWidth: 1.5, dash: armed ? [] : [3, 4]))
                .frame(width: 54, height: 54)
                .rotationEffect(.degrees(armed ? 90 : 0))
            if case .parked = helipad.stage, !reduceMotion {
                IslandSaveWaves(color: accent)
                    .transition(.identity)
            }
            center
        }
        .frame(width: 60, height: 60)
    }

    @ViewBuilder private var center: some View {
        switch helipad.stage {
        case .parked:
            Image(systemName: "checkmark")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(IslandLamp.ink)
                .frame(width: 40, height: 40)
                .background(Circle().fill(accent))
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(IslandLamp.cream)
                .frame(width: 40, height: 40)
                .background(Circle().fill(IslandLamp.warm.opacity(0.14)))
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        default:
            stack
        }
    }

    /// Up to three carried thumbnails fanned out; they settle flat onto the pad once it is armed.
    private var stack: some View {
        let shown = Array(helipad.items.compactMap(\.fileURL).prefix(3))
        return ZStack {
            if shown.allSatisfy({ thumbnails.images[$0.path] == nil }) {
                Image(systemName: helipad.items.first?.symbol ?? "arrow.down.to.line")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .offset(y: armed ? 2 : -2)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element) { index, url in
                    let spread = Double(index) - Double(shown.count - 1) / 2
                    Group {
                        if let image = thumbnails.images[url.path] {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            IslandLamp.warm.opacity(0.12)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(IslandLamp.cream.opacity(0.8), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .rotationEffect(.degrees(armed ? spread * 4 : spread * 12))
                    .offset(x: CGFloat(spread) * (armed ? 4 : 9), y: armed ? 2 : -4)
                    .scaleEffect(helipad.stage == .landing ? 0.8 : 1)
                }
            }
        }
    }

    private var titleKey: String {
        switch helipad.stage {
        case .approaching: armed ? "armed" : "near"
        case .landing: "landing"
        case .parked: "parked"
        case .failed: "failed"
        }
    }

    private var title: String {
        switch helipad.stage {
        case .approaching: armed ? (helipad.target?.armedTitle ?? "Let go to keep") : "Keep on the shelf"
        case .landing: helipad.target?.workingTitle ?? "Keeping…"
        case .parked: helipad.target?.doneTitle ?? "On the shelf"
        case .failed: "Couldn't keep that"
        }
    }

    private var subtitle: String {
        let count = helipad.items.count
        let label = count == 1 ? (helipad.items.first?.name ?? "") : "\(count) items"
        switch helipad.stage {
        case .approaching: return armed ? label : "Bring it over the pad"
        case .landing: return label
        case .parked(let parked): return helipad.result ?? (parked == 1 ? "Drag it out from the notch any time" : "\(parked) items, ready to drag out")
        case .failed(let message): return message
        }
    }

    private func requestThumbnails() {
        for url in helipad.items.compactMap(\.fileURL).prefix(3) { thumbnails.request(url.path, url: url, side: 80) }
        for url in helipad.targets.compactMap(\.image) { thumbnails.request(url.path, url: url, side: 80) }
    }
}

private struct IslandSaveWaves: View {
    let color: Color
    @State private var expanded = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { index in
                Circle()
                    .strokeBorder(color, lineWidth: 1.5)
                    .frame(width: 44, height: 44)
                    .scaleEffect(expanded ? 2.05 : 0.88)
                    .opacity(expanded ? 0 : 0.78)
                    .animation(.easeOut(duration: 0.72).delay(Double(index) * 0.14), value: expanded)
            }
        }
        .task {
            await Task.yield()
            expanded = true
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
