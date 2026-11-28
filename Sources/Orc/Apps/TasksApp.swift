import SwiftUI

struct IslandTask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var done = false
    /// Seconds counted by earlier runs.
    var spent: TimeInterval = 0
}

/// A short task list. One task at a time can run: the notch counts its time, running and closed.
@MainActor
final class TasksStore: ObservableObject {
    static let shared = TasksStore()
    static let activityKey = "task"

    struct Saved: Codable, Equatable {
        var tasks: [IslandTask] = []
        var runningID: UUID?
        var startedAt: Date?
    }

    @Published private(set) var saved: Saved
    private let file: NativeAppFile<Saved>
    /// Tells the notch what runs; nil when nothing does.
    var publish: (IslandContent?) -> Void = { content in
        let service = IslandService.shared
        guard let app = service.app(.tasks, in: .shared) else { return }
        if let content { service.update(app, key: TasksStore.activityKey, content: content) }
        else { service.end(appID: app.id, key: TasksStore.activityKey, announceStop: false) }
    }

    init(file: NativeAppFile<Saved> = NativeAppFile("tasks.json")) {
        self.file = file
        saved = file.load() ?? Saved()
    }

    /// Open tasks in the order they were added, then the done ones.
    var tasks: [IslandTask] { saved.tasks.filter { !$0.done } + saved.tasks.filter(\.done) }
    var running: IslandTask? { saved.tasks.first { $0.id == saved.runningID } }

    @discardableResult
    func add(_ title: String) -> Bool {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty else { return false }
        saved.tasks.append(IslandTask(title: String(title.prefix(200))))
        file.save(saved)
        return true
    }

    func total(_ task: IslandTask, now: Date = Date()) -> TimeInterval {
        guard task.id == saved.runningID, let start = saved.startedAt else { return task.spent }
        return task.spent + max(0, now.timeIntervalSince(start))
    }

    func start(_ id: UUID, now: Date = Date()) {
        guard saved.runningID != id, saved.tasks.contains(where: { $0.id == id && !$0.done }) else { return }
        bank(now: now)
        saved.runningID = id
        saved.startedAt = now
        file.save(saved)
        announce()
    }

    func stop(now: Date = Date()) {
        guard saved.runningID != nil else { return }
        bank(now: now)
        file.save(saved)
        publish(nil)
    }

    /// Adds the running task's time to it and leaves nothing running.
    private func bank(now: Date) {
        if let index = saved.tasks.firstIndex(where: { $0.id == saved.runningID }), let start = saved.startedAt {
            saved.tasks[index].spent += max(0, now.timeIntervalSince(start))
        }
        saved.runningID = nil
        saved.startedAt = nil
    }

    func setDone(_ id: UUID, _ done: Bool) {
        if done, saved.runningID == id { stop() }
        guard let index = saved.tasks.firstIndex(where: { $0.id == id }) else { return }
        saved.tasks[index].done = done
        file.save(saved)
    }

    func delete(_ id: UUID) {
        if saved.runningID == id { stop() }
        saved.tasks.removeAll { $0.id == id }
        file.save(saved)
    }

    func clearDone() {
        saved.tasks.removeAll(where: \.done)
        file.save(saved)
    }

    /// Shows the running task in the notch (at launch, and after a change).
    func announce() {
        guard let task = running, let start = saved.startedAt else { return }
        var content = IslandContent(icon: "checklist", title: task.title, subtitle: "Task", tint: "#4FD08A")
        // The clock counts the task's whole time, earlier runs included.
        content.startedAt = start.addingTimeInterval(-task.spent)
        content.actions = [.init(id: "stop", title: "Pause", icon: "pause.fill"), .init(id: "done", title: "Done", icon: "checkmark")]
        publish(content)
    }

    /// A button of the task's row in the notch.
    func perform(_ action: String) {
        guard let id = saved.runningID else { return }
        if action == "done" { setDone(id, true) } else if action == "stop" { stop() }
    }

    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        if whole >= 3600 { return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

struct IslandTasksApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var tasks = TasksStore.shared
    @State private var draft = ""
    @FocusState private var writing: Bool

    private static let tint = Color(red: 0.31, green: 0.82, blue: 0.54)

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Self.tint)
                    TextField("New task", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(IslandLamp.cream)
                        .focused($writing)
                        .onSubmit(add)
                    if tasks.saved.tasks.contains(where: \.done) {
                        NativeAppButton(title: "Clear done", help: "Remove the done tasks") {
                            withAnimation(OrcMotion.snappy) { tasks.clearDone() }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(writing ? 0.12 : 0.07)))
                if tasks.saved.tasks.isEmpty {
                    NativeAppNotice(icon: "checklist", colors: [Self.tint, Self.tint], title: "Nothing to do",
                                    detail: "Add a task, press play, and the notch counts its time.")
                } else {
                    ForEach(tasks.tasks) { task in
                        IslandTaskRow(task: task, tasks: tasks, tint: Self.tint)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            .modifier(IslandHeightReporter { height in
                if let app = service.app(.tasks, in: store) { service.resize(app, height: height) }
            })
        }
        .onChange(of: writing) { service.editing = $0 }
        .onDisappear { service.editing = false }
    }

    private func add() {
        withAnimation(OrcMotion.snappy) { if tasks.add(draft) { draft = "" } }
        writing = true
    }
}

private struct IslandTaskRow: View {
    let task: IslandTask
    @ObservedObject var tasks: TasksStore
    let tint: Color
    @State private var hovering = false

    var body: some View {
        let running = tasks.saved.runningID == task.id
        HStack(spacing: 10) {
            Button { withAnimation(OrcMotion.snappy) { tasks.setDone(task.id, !task.done) } } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(task.done ? tint : IslandLamp.cream.opacity(0.4))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityLabel(task.done ? "Mark not done" : "Mark done")
            Text(task.title)
                .font(.system(size: 12.5, weight: running ? .semibold : .regular))
                .strikethrough(task.done)
                .foregroundStyle(IslandLamp.cream.opacity(task.done ? 0.4 : 0.95))
                .lineLimit(2)
            Spacer(minLength: 6)
            if running {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TasksStore.clock(tasks.total(task, now: context.date)))
                        .font(IslandLamp.title(12).monospacedDigit()).foregroundStyle(tint)
                }
            } else if task.spent >= 1 {
                Text(TasksStore.clock(task.spent)).font(.system(size: 11).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.4))
            }
            if hovering {
                NativeAppButton(icon: "trash", help: "Delete the task") { withAnimation(OrcMotion.snappy) { tasks.delete(task.id) } }
            }
            if !task.done {
                NativeAppButton(icon: running ? "pause.fill" : "play.fill", tint: running ? tint : nil,
                                help: running ? "Pause the task" : "Start the task") {
                    withAnimation(OrcMotion.snappy) { running ? tasks.stop() : tasks.start(task.id) }
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(running ? tint.opacity(0.13) : IslandLamp.warm.opacity(hovering ? 0.07 : 0)))
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }
}
