import SwiftUI

struct IslandNote: Identifiable, Codable, Equatable {
    var id = UUID()
    var text = ""
    var updatedAt = Date()

    /// The note's first line with something on it.
    var title: String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return line.map { String($0.prefix(60)) } ?? "New note"
    }
}

@MainActor
final class NotesStore: ObservableObject {
    static let shared = NotesStore()

    /// Newest first, by creation: a note does not move while it is typed in.
    @Published private(set) var notes: [IslandNote]
    @Published var currentID: UUID?
    /// The note removed last, until another change makes it final.
    @Published private(set) var removed: (note: IslandNote, index: Int)?

    private let file: NativeAppFile<[IslandNote]>
    private var pendingSave: Task<Void, Never>?

    init(file: NativeAppFile<[IslandNote]> = NativeAppFile("notes.json")) {
        self.file = file
        notes = file.load() ?? []
        currentID = notes.first?.id
    }

    var current: IslandNote? { notes.first { $0.id == currentID } }

    /// A new empty note, or the empty one that is already there.
    func add() {
        removed = nil
        if let empty = notes.first(where: { $0.text.isEmpty }) { currentID = empty.id; return }
        let note = IslandNote()
        notes.insert(note, at: 0)
        currentID = note.id
        save()
    }

    func write(_ text: String, to id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = String(text.prefix(100_000))
        notes[index].updatedAt = Date()
        removed = nil
        saveSoon()
    }

    func delete(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        removed = note.text.isEmpty ? nil : (note, index)
        if currentID == id { currentID = notes.indices.contains(index) ? notes[index].id : notes.last?.id }
        save()
    }

    func undoDelete() {
        guard let removed else { return }
        notes.insert(removed.note, at: min(removed.index, notes.count))
        currentID = removed.note.id
        self.removed = nil
        save()
    }

    /// Typing saves once it pauses.
    private func saveSoon() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        file.save(notes)
    }
}

/// The notepad: the notes on the left, the one being written on the right.
struct IslandNotesApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var notes = NotesStore.shared
    @FocusState private var writing: Bool

    private static let colors = [Color(red: 1.0, green: 0.90, blue: 0.50), Color(red: 0.97, green: 0.72, blue: 0.24)]

    var body: some View {
        Group {
            if notes.notes.isEmpty {
                VStack(spacing: 8) {
                    NativeAppNotice(icon: "note.text", colors: Self.colors, title: "No notes yet",
                                    detail: "Jot something down without leaving what you do.", action: "New note", perform: create)
                    if notes.removed != nil { undo }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    list.frame(width: 136)
                    editor
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: writing) { service.editing = $0 }
        .onDisappear {
            service.editing = false
            notes.save()
        }
    }

    private var list: some View {
        VStack(spacing: 6) {
            NativeAppButton(icon: "plus", title: "New", help: "New note", action: create)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(notes.notes) { note in
                        let selected = note.id == notes.currentID
                        Button { notes.currentID = note.id } label: {
                            Text(note.title)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(IslandLamp.cream.opacity(selected ? 1 : 0.6))
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? Self.colors[1].opacity(0.22) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                    }
                }
            }
        }
    }

    @ViewBuilder private var editor: some View {
        if let note = notes.current {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text(note.updatedAt, style: .date).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.4))
                    Spacer(minLength: 0)
                    if notes.removed != nil { undo }
                    NativeAppButton(icon: "doc.on.doc", help: "Copy the note") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(note.text, forType: .string)
                    }
                    NativeAppButton(icon: "trash", help: "Delete the note") {
                        withAnimation(OrcMotion.snappy) { notes.delete(note.id) }
                    }
                }
                TextEditor(text: Binding(get: { notes.notes.first { $0.id == note.id }?.text ?? "" },
                                         set: { notes.write($0, to: note.id) }))
                    .font(.system(size: 13))
                    .foregroundStyle(IslandLamp.cream)
                    .scrollContentBackground(.hidden)
                    .focused($writing)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(0.07)))
                    .id(note.id)
            }
        }
    }

    private var undo: some View {
        NativeAppButton(icon: "arrow.uturn.backward", title: "Undo", help: "Bring the deleted note back") {
            withAnimation(OrcMotion.snappy) { notes.undoDelete() }
        }
    }

    private func create() {
        withAnimation(OrcMotion.snappy) { notes.add() }
        // After the editor of the new note is there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { writing = true }
    }
}
