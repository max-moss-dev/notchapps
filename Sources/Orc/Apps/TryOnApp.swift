import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Try-on app: keep pictures of people or characters, drop a product (clothes, an accessory) on one, and Codex
/// makes a picture of that character wearing it. Needs the Codex CLI.
struct IslandTryOnApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var codex = CodexService.shared
    @ObservedObject private var tryOn = TryOnStore.shared

    @State private var selectedID: String?
    @State private var shownResultID: String?
    @State private var problem = ""
    @State private var renaming: String?
    @State private var draftName = ""
    @State private var overPlus = false
    @State private var composer: Composer?
    @State private var description = ""
    @State private var overCharacter: String?
    @State private var overHero = false
    @State private var overHeroDrop = false
    @State private var knownResults = TryOnStore.shared.results.count

    /// What the inline form below the header is for: a new character, or a product for the selected one.
    private enum Composer: Equatable {
        case character
        case product(String)
    }

    private static let colors = [Color(red: 0.98, green: 0.62, blue: 0.80), Color(red: 0.62, green: 0.40, blue: 0.96)]
    private var accent: Color { Self.colors[1] }

    var body: some View {
        Group {
            switch codex.status {
            case .unknown:
                NativeAppNotice(icon: "tshirt.fill", colors: Self.colors, title: "Looking for Codex…", detail: "")
            case .missing:
                NativeAppNotice(icon: "tshirt.fill", colors: Self.colors, title: "Try-on needs Codex",
                                detail: "Install the Codex CLI and it turns on by itself.", action: "Check again") { codex.refresh() }
            case .needsLogin:
                NativeAppNotice(icon: "tshirt.fill", colors: Self.colors, title: "Sign in to Codex",
                                detail: "Run  codex login  in Terminal, then come back.", action: "Check again") { codex.refresh() }
            case .ready:
                page
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { codex.refresh(); selectedID = selectedID ?? tryOn.characters.first?.id }
        // A product sent from anywhere (the notch, a drop): flip to its card.
        .onChange(of: tryOn.results.count) { count in
            guard count > knownResults else { knownResults = count; return }
            knownResults = count
            if let newest = items.first { slide = .leading; withAnimation(OrcMotion.snappy) { shownResultID = newest.id } }
        }
        // Opened from a notification: that character, with the new picture shown.
        .onReceive(tryOn.$focus) { focus in
            guard let focus else { return }
            if let id = focus.characterID, tryOn.character(id) != nil { selectedID = id }
            shownResultID = focus.resultID
            composer = nil
            DispatchQueue.main.async { tryOn.focus = nil }
        }
    }

    private var current: TryOnCharacter? { tryOn.character(selectedID) ?? tryOn.characters.first }

    /// Nobody to dress yet: one clear way to add, nothing else.
    private var isEmpty: Bool { tryOn.characters.isEmpty && tryOn.generations.isEmpty }

    /// What the carousel flips through: this character's results, the newest first.
    private var items: [TryOnResult] { current.map { tryOn.results(for: $0.id) } ?? [] }

    private var shownIndex: Int { items.firstIndex { $0.id == shownResultID } ?? 0 }

    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                NativeAppHeader(title: "Try-on", detail: headerDetail) { EmptyView() }
                // With characters, the round Add in the strip is the one way to add more.
                if !isEmpty { strip }
                if let composer { form(composer) }
                if let current { carousel(current) } else if composer == nil { empty }
                if !problem.isEmpty {
                    Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5)).lineLimit(2)
                }
            }
            .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 10)
            // The notch grows to fit the page, a form included.
            .modifier(IslandHeightReporter(changed: report))
        }
    }

    private var headerDetail: String {
        let running = tryOn.results.filter { $0.state == .running }.count
        if running == 0 { return "Drop products on a character" }
        return running == 1 ? "Codex is working…" : "Codex is making \(running) pictures…"
    }

    private func report(_ height: CGFloat) {
        if let app = service.app(.tryOn, in: store) { service.resize(app, height: height + 12) }
    }

    // MARK: Characters

    /// A thin strip: characters are for choosing who wears it, the carousel gets the room.
    private var strip: some View {
        HStack(spacing: 8) {
            characterRow
            if let current {
                NativeAppButton(icon: "plus", title: "Add products", tint: accent,
                                help: "Pictures of clothes or accessories for \(current.name) (pick several), or describe one") { open(.product(current.id)) }
            }
        }
    }

    private var characterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tryOn.characters) { character in tile(character) }
                ForEach(tryOn.generations) { generation in generating(generation) }
                Button { open(.character) } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Circle().strokeBorder(IslandLamp.cream.opacity(overPlus ? 0.9 : 0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .foregroundStyle(IslandLamp.cream.opacity(0.6))
                }
                .buttonStyle(.plain).focusable(false)
                .help("Add a person or character: choose a picture, or drop one here")
                .onDrop(of: [.fileURL, .image], isTargeted: $overPlus) { providers in
                    Task { @MainActor in
                        guard let file = await TryOnImport.file(from: providers) else { problem = "That is not a picture."; return }
                        add(file)
                    }
                    return true
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 2)
        }
    }

    private func tile(_ character: TryOnCharacter) -> some View {
        let selected = character.id == current?.id
        let hot = overCharacter == character.id
        let busy = tryOn.results(for: character.id).contains { $0.state == .running }
        return Button { selectedID = character.id; shownResultID = nil } label: {
            Picture(url: tryOn.url(character.photo), side: 30)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(accent.opacity(hot ? 1 : selected ? 0.95 : 0), lineWidth: hot ? 3 : 2))
                .overlay(alignment: .topTrailing) {
                    if busy && !selected { Circle().fill(accent).frame(width: 8, height: 8).overlay(Circle().strokeBorder(.black.opacity(0.5), lineWidth: 1)) }
                }
                .opacity(selected || hot ? 1 : 0.6)
                .scaleEffect(hot ? 1.15 : 1)
                .animation(OrcMotion.bouncy, value: hot)
        }
        .buttonStyle(.plain).focusable(false)
        .help("\(character.name): drop products here to try them on")
        .onDrop(of: [.fileURL, .image], isTargeted: Binding(get: { overCharacter == character.id },
                                                            set: { overCharacter = $0 ? character.id : (overCharacter == character.id ? nil : overCharacter) })) { providers in
            drop(providers, on: character)
            return true
        }
        .contextMenu {
            Button("See large") { viewCharacter(character) }
            Button("Rename…") { draftName = character.name; renaming = character.id }
            Button("Delete", role: .destructive) { tryOn.removeCharacter(character.id); selectedID = nil }
        }
        .popover(isPresented: Binding(get: { renaming == character.id }, set: { if !$0 { renaming = nil } })) {
            HStack {
                TextField("Name", text: $draftName).textFieldStyle(.roundedBorder).frame(width: 140)
                    .onSubmit { tryOn.rename(character.id, to: draftName); renaming = nil }
                Button("Save") { tryOn.rename(character.id, to: draftName); renaming = nil }
            }.padding(10)
        }
    }

    private var empty: some View {
        NativeAppNotice(icon: "person.crop.square.badge.plus", colors: Self.colors, title: "Add a person or character",
                        detail: "Pick a picture to start. Then drag products from the browser onto them.",
                        action: "Add a character") { open(.character) }
    }

    // MARK: Carousel

    /// The picture takes what the notch can give: the page's tallest height less the rows around it.
    private var heroHeight: CGFloat { max(200, service.geometry.availablePageHeight - 150) }

    private func carousel(_ character: TryOnCharacter) -> some View {
        let list = items
        let index = min(shownIndex, max(list.count - 1, 0))
        let shown = list.isEmpty ? nil : list[index]
        return VStack(spacing: 9) {
            hero(character, list: list, index: index, shown: shown)
            if !list.isEmpty { pager(list, index: index) }
        }
        // Arrow keys and a sideways two-finger swipe flip through the pictures while the pointer is on them.
        .background(CarouselKeys(active: composer == nil, overHero: overHero,
                                 step: { move($0, in: list, from: index) }))
    }

    private func hero(_ character: TryOnCharacter, list: [TryOnResult], index: Int, shown: TryOnResult?) -> some View {
        let corner = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let hot = overHeroDrop
        return ZStack {
            if let shown {
                card(shown, character)
                    .id(shown.id + shown.state.rawValue)
                    .transition(.asymmetric(insertion: .move(edge: slide).combined(with: .opacity),
                                            removal: .move(edge: slide == .trailing ? .leading : .trailing).combined(with: .opacity)))
            } else {
                emptyHero(character)
            }
            if let shown {
                VStack {
                    HStack(spacing: 5) { Spacer(minLength: 0); actions(shown) }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .opacity(overHero || shown.state != .done ? 1 : 0.55)
            }
            if list.count > 1 {
                HStack {
                    arrow("chevron.left", enabled: index > 0, help: "Newer") { move(-1, in: list, from: index) }
                    Spacer(minLength: 0)
                    arrow("chevron.right", enabled: index < list.count - 1, help: "Older") { move(1, in: list, from: index) }
                }
                .padding(.horizontal, 8)
                .opacity(overHero ? 1 : 0.35)
            }
        }
        .frame(maxWidth: .infinity).frame(height: heroHeight)
        .background(corner.fill(Color.black.opacity(0.3)))
        .clipShape(corner)
        .overlay(corner.strokeBorder(hot ? accent : Color.white.opacity(0.1), lineWidth: hot ? 2 : 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 14).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            if value.translation.width < -40 { move(1, in: list, from: index) }
            else if value.translation.width > 40 { move(-1, in: list, from: index) }
        })
        .onHover { overHero = $0 }
        .onDrop(of: [.fileURL, .image], isTargeted: $overHeroDrop) { providers in
            drop(providers, on: character)
            return true
        }
    }

    private func arrow(_ symbol: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.black.opacity(0.5)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).focusable(false)
        .opacity(enabled ? 1 : 0.25).disabled(!enabled)
        .help(help)
    }

    /// One slide: the finished picture, a shimmering card while Codex works, or why a try failed.
    @ViewBuilder
    private func card(_ result: TryOnResult, _ character: TryOnCharacter) -> some View {
        switch result.state {
        case .running: workingCard(result)
        case .failed: failedCard(result, character)
        case .done:
            if let picture = result.picture {
                let url = tryOn.url(picture)
                ZStack(alignment: .bottomLeading) {
                    Picture(url: url, side: heroHeight, fill: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                        .onTapGesture { view(result, startingAtProduct: false) }
                        .help("Click to see it large. Drag it out, or use the buttons")
                    productBadge(result)
                }
            }
        }
    }

    /// The product that was tried on, small in the corner.
    @ViewBuilder
    private func productBadge(_ result: TryOnResult) -> some View {
        if let product = result.product {
            Picture(url: tryOn.url(product), side: 52)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .padding(10)
                .contentShape(Rectangle())
                .onTapGesture { view(result, startingAtProduct: true) }
                .help("The product. Click to see it large")
        }
    }

    private func emptyHero(_ character: TryOnCharacter) -> some View {
        VStack(spacing: 10) {
            Picture(url: tryOn.url(character.photo), side: 150, fill: false)
                .frame(height: 150).opacity(0.45)
                .onTapGesture { viewCharacter(character) }
                .help("Click to see \(character.name) large")
            Text("Drop products onto \(character.name)")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.85))
            Text("Several at once is fine. Each result appears here.")
                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.5))
        }
        .padding(12)
    }

    private func workingCard(_ result: TryOnResult) -> some View {
        let queued = tryOn.waiting.contains(result.id)
        return ZStack {
            if let product = result.product { Picture(url: tryOn.url(product), side: heroHeight).opacity(0.18).blur(radius: 6) }
            Shimmer()
            VStack(spacing: 10) {
                Image(systemName: queued ? "hourglass" : "wand.and.stars").font(.system(size: 26, weight: .medium)).foregroundStyle(accent)
                Text(queued ? "Waiting for its turn" : "Codex is working").font(.system(size: 14, weight: .semibold)).foregroundStyle(IslandLamp.cream)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, context.date.timeIntervalSince(result.added))
                    VStack(spacing: 6) {
                        // Codex gives no real progress: the bar fills towards two minutes and waits near the end.
                        ProgressView(value: queued ? 0 : GenerationStatus.progress(elapsed: seconds))
                            .progressViewStyle(.linear).tint(accent).frame(width: 150)
                        Text("\(Int(seconds) / 60):\(String(format: "%02d", Int(seconds) % 60)) · about 2 min")
                            .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.55))
                    }
                }
            }
            VStack { Spacer(minLength: 0); HStack { productBadge(result); Spacer(minLength: 0) } }
        }
    }

    private func failedCard(_ result: TryOnResult, _ character: TryOnCharacter) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 26)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
            Text(result.error ?? "It did not work.").font(.system(size: 12)).multilineTextAlignment(.center).lineLimit(5)
                .foregroundStyle(IslandLamp.cream.opacity(0.75))
            if let product = result.product {
                NativeAppButton(icon: "arrow.clockwise", title: "Try again", tint: accent, help: "Run it again") {
                    try? submit(tryOn.url(product), for: character); tryOn.remove(result)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) { productBadge(result) }
    }

    /// Dots (or a count when there are many), and where you are.
    private func pager(_ list: [TryOnResult], index: Int) -> some View {
        HStack(spacing: 6) {
            if list.count <= 9 {
                ForEach(Array(list.enumerated()), id: \.element.id) { offset, result in
                    Circle().fill(offset == index ? accent : IslandLamp.cream.opacity(result.state == .running ? 0.45 : 0.2))
                        .frame(width: offset == index ? 7 : 5, height: offset == index ? 7 : 5)
                        .onTapGesture { go(to: offset, in: list, from: index) }
                }
            }
            Spacer(minLength: 0)
            Text("\(index + 1) / \(list.count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.55))
        }
        .animation(OrcMotion.snappy, value: index)
    }

    /// Small round buttons over the top corner of the picture.
    private func actions(_ shown: TryOnResult) -> some View {
        HStack(spacing: 5) {
            if shown.product != nil {
                overlayButton("tshirt", "See the product that was tried on") { view(shown, startingAtProduct: true) }
            }
            if shown.state == .done, let picture = shown.picture {
                let url = tryOn.url(picture)
                overlayButton("arrow.up.left.and.arrow.down.right", "See it large, zoom in") { view(shown, startingAtProduct: false) }
                overlayButton("doc.on.doc", "Copy the picture") { copy(url) }
                overlayButton("folder", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            overlayButton("trash", shown.state == .running ? "Cancel and remove" : "Delete this picture") { delete(shown) }
        }
    }

    private func overlayButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(Circle().fill(.black.opacity(0.55)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).focusable(false).help(help)
    }

    // MARK: Viewer

    /// A result opens in the viewer with the other pictures of this character around it; its product is the item
    /// before it, so one arrow goes between what was tried on and how it looks.
    private func view(_ result: TryOnResult, startingAtProduct: Bool) {
        let name = tryOn.character(result.characterID)?.name ?? ""
        var pictures: [TryOnViewerItem] = []
        var start = 0
        for item in items.reversed() {
            if item.id == result.id {
                if let product = item.product {
                    pictures.append(TryOnViewerItem(title: "Product", subtitle: "Tried on \(name)", url: tryOn.url(product)))
                    if startingAtProduct { start = pictures.count - 1 }
                }
                if let picture = item.picture {
                    pictures.append(TryOnViewerItem(title: name, subtitle: "Wearing it", url: tryOn.url(picture)))
                    if !startingAtProduct { start = pictures.count - 1 }
                }
            } else if let picture = item.picture {
                pictures.append(TryOnViewerItem(title: name, subtitle: "Wearing it", url: tryOn.url(picture)))
            }
        }
        TryOnViewer.shared.show(pictures, at: start)
    }

    private func viewCharacter(_ character: TryOnCharacter) {
        let all = tryOn.characters.map { TryOnViewerItem(title: $0.name, subtitle: "Character", url: tryOn.url($0.photo)) }
        TryOnViewer.shared.show(all, at: tryOn.characters.firstIndex(of: character) ?? 0)
    }

    // MARK: Flipping

    @State private var slide: Edge = .trailing

    /// `step` 1 goes to the next older picture, -1 to the newer one.
    private func move(_ step: Int, in list: [TryOnResult], from index: Int) {
        go(to: index + step, in: list, from: index)
    }

    private func go(to target: Int, in list: [TryOnResult], from index: Int) {
        guard list.indices.contains(target), target != index else { return }
        slide = target > index ? .trailing : .leading
        withAnimation(OrcMotion.snappy) { shownResultID = list[target].id }
    }

    private func delete(_ result: TryOnResult) {
        let list = items
        if let at = list.firstIndex(where: { $0.id == result.id }) {
            let neighbor = at + 1 < list.count ? list[at + 1] : (at > 0 ? list[at - 1] : nil)
            slide = at + 1 < list.count ? .trailing : .leading
            withAnimation(OrcMotion.snappy) {
                shownResultID = neighbor?.id
                tryOn.remove(result)
            }
        } else { tryOn.remove(result) }
    }

    /// Products dropped on the carousel or a character: each one starts its own picture.
    private func drop(_ providers: [NSItemProvider], on character: TryOnCharacter) {
        Task { @MainActor in
            let files = await TryOnImport.files(from: providers)
            guard !files.isEmpty else { problem = "That is not a picture."; return }
            submitAll(files, for: character)
        }
    }

    // MARK: Actions

    private func open(_ next: Composer) {
        description = ""
        problem = ""
        withAnimation(OrcMotion.snappy) { composer = next }
    }

    /// Words or a file: the same two ways for a character and for a product.
    private func form(_ composer: Composer) -> some View {
        let isCharacter = composer == .character
        return VStack(alignment: .leading, spacing: 8) {
            Text(isCharacter ? "New character" : "Something to try on")
                .font(IslandLamp.title(12)).foregroundStyle(IslandLamp.cream)
            TextField(isCharacter ? "Describe them: a woman in her 30s, short dark hair…" : "Describe it: a red hoodie with a white logo…",
                      text: $description)
                .textFieldStyle(.roundedBorder).font(.system(size: 12))
                .onSubmit { generate(composer) }
            HStack(spacing: 6) {
                NativeAppButton(icon: "wand.and.stars", title: "Generate", tint: accent,
                                help: "Codex makes the picture from your words") { generate(composer) }
                NativeAppButton(icon: "folder", title: "Choose a file", help: "Pick a picture on this Mac") { choose(composer) }
                Spacer(minLength: 0)
                NativeAppButton(icon: "xmark", help: "Close") { withAnimation(OrcMotion.snappy) { self.composer = nil } }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.12)))
        .transition(.opacity)
    }

    private func generate(_ composer: Composer) {
        let words = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { problem = "Write a few words first."; return }
        do {
            switch composer {
            case .character: try tryOn.generateCharacter(words)
            case .product(let id):
                let result = try tryOn.generateProduct(words, for: id)
                selectedID = id
                shownResultID = result.id
            }
            problem = ""
            withAnimation(OrcMotion.snappy) { self.composer = nil }
        } catch { problem = error.localizedDescription }
    }

    private func choose(_ composer: Composer) {
        switch composer {
        case .character:
            guard let file = pick(prompt: "Add", many: false).first else { return }
            add(file)
        case .product(let id):
            guard let character = tryOn.character(id) else { return }
            let files = pick(prompt: "Try on \(character.name)", many: true)
            if !files.isEmpty { submitAll(files, for: character) }
        }
        withAnimation(OrcMotion.snappy) { self.composer = nil }
    }

    /// A character being made: a spinner on a tile, or why it failed.
    private func generating(_ generation: TryOnGeneration) -> some View {
        ZStack {
            Circle().strokeBorder(IslandLamp.cream.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            if generation.error == nil { ProgressView().controlSize(.small) }
            else { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5)) }
        }
        .frame(width: 30, height: 30)
        .foregroundStyle(IslandLamp.cream.opacity(0.6))
        .help(generation.error ?? "Codex is making \(generation.prompt)")
        .contextMenu { Button(generation.error == nil ? "Cancel" : "Dismiss") { tryOn.dismiss(generation) } }
    }

    private func add(_ file: URL) {
        do {
            let character = try tryOn.addCharacter(photo: file)
            selectedID = character.id
            shownResultID = nil
            problem = ""
        } catch { problem = error.localizedDescription }
    }

    private func submit(_ file: URL, for character: TryOnCharacter) throws {
        do {
            let result = try tryOn.submit(product: file, for: character.id)
            selectedID = character.id
            shownResultID = result.id
            _ = result
        } catch {
            problem = error.localizedDescription
            throw error
        }
    }

    private func pick(prompt: String, many: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = many
        panel.prompt = prompt
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Every picture starts its own job; they queue behind each other in the store.
    private func submitAll(_ files: [URL], for character: TryOnCharacter) {
        var failure: String?
        for file in files.prefix(TryOnImport.maxProducts) {
            do { try submit(file, for: character) } catch { failure = error.localizedDescription }
        }
        problem = failure ?? ""
    }

    private func copy(_ url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

/// A picture file, drawn to fill or fit a square; blank while it loads.
private struct Picture: View {
    let url: URL
    let side: CGFloat
    var fill = true
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                IslandLamp.warm.opacity(0.1)
            }
        }
        .frame(width: fill ? side : nil, height: fill ? side : nil)
        .clipped()
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
        }
    }
}

/// A soft light sweeping across a card that is waiting for something.
private struct Shimmer: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.white.opacity(0.05)
                LinearGradient(colors: [.clear, Color.white.opacity(0.2), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.7)
                    .offset(x: phase * proxy.size.width)
            }
            .clipped()
        }
        .onAppear { withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) { phase = 1 } }
    }
}

/// Arrow keys and sideways swipes for the carousel, while it is on screen and nothing is being typed.
private struct CarouselKeys: NSViewRepresentable {
    let active: Bool
    let overHero: Bool
    let step: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.active = active
        coordinator.overHero = overHero
        coordinator.step = step
        coordinator.install()
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.remove() }

    final class Coordinator {
        var active = true
        var overHero = false
        var step: (Int) -> Void = { _ in }
        private var monitor: Any?
        private var travelled: CGFloat = 0
        private var fired = false

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
                guard let self, self.active else { return event }
                if event.type == .keyDown {
                    if NSApp.keyWindow?.firstResponder is NSText { return event }
                    switch event.keyCode {
                    case 123: self.step(-1); return nil   // left: newer
                    case 124: self.step(1); return nil    // right: older
                    default: return event
                    }
                }
                guard self.overHero, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return event }
                if event.phase == .began { self.travelled = 0; self.fired = false }
                self.travelled += event.scrollingDeltaX
                if !self.fired, abs(self.travelled) > 60 {
                    self.fired = true
                    // Dragging content right shows what is to the left: the newer picture.
                    self.step(self.travelled > 0 ? -1 : 1)
                }
                return event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        deinit { remove() }
    }
}

/// A product picture at a comfortable size, for the popover.
private struct ProductPreview: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } else { Color.clear }
        }
        .frame(width: 320, height: 320)
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
        }
    }
}
