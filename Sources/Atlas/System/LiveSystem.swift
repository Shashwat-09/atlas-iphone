import Foundation
import UIKit
import ActivityKit
import WidgetKit
import AtlasKit
import AtlasUI

/// Live Activities (Dynamic Island, Lock Screen), widget data, controls.
/// On a free Apple ID there is no push, so everything is started and updated here, while the app runs.
@MainActor
enum LiveSystem {
    private struct ReminderItem {
        let id: Int
        let text: String
        let due: Date
    }

    private static var tasks: [Task<Void, Never>] = []
    private static var watching = false

    // Widgets
    private static var lastWrite = Date.distantPast
    private static var lastData: WidgetData?

    // Claude working
    private static var work: Activity<WorkActivityAttributes>?
    private static var workSession: String?
    private static var lastWork: WorkActivityAttributes.ContentState?
    private static var stages: [String: Int] = [:]

    // Reminder countdown
    private static var reminder: Activity<ReminderActivityAttributes>?
    private static var reminderKey: String?
    private static var reminderRing: Date?

    static func launch() {}

    static func becameActive(model: AtlasModel) {
        // "Talk to Atlas" (control, Action button, Siri) leaves a route; open it through the normal link handler.
        if let route = PendingRoute.take() {
            UIApplication.shared.open(AppRouter.url(route: route))
        }
        guard model.signedIn else { return }
        startWatching(model)
        refresh(model, force: true)
    }

    static func wentToBackground(model: AtlasModel) {
        guard model.signedIn else { return }
        refresh(model, force: true)
    }

    static func signedIn(model: AtlasModel) {
        startWatching(model)
        refresh(model, force: true)
    }

    static func signedOut() {
        for t in tasks { t.cancel() }
        tasks = []
        watching = false
        endAll(immediate: true)
        stages = [:]
        lastData = nil
        lastWrite = Date.distantPast
        WidgetData.clear()
        WidgetData.reloadWidgets()
    }

    // MARK: Watching

    private static func startWatching(_ model: AtlasModel) {
        if watching { return }
        watching = true
        // Activities left from an earlier run do not know their session any more: end them, they restart if needed.
        endAll(immediate: true)
        let eventTask = Task { @MainActor in
            for await _ in model.events() {
                if Task.isCancelled { break }
                refresh(model, force: false)
            }
        }
        let tickTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                refresh(model, force: false)
            }
        }
        tasks = [eventTask, tickTask]
    }

    private static func refresh(_ model: AtlasModel, force: Bool) {
        guard model.signedIn else { return }
        let now = Date()
        updateWidgets(model, now: now, force: force)
        if ActivityAuthorizationInfo().areActivitiesEnabled {
            updateWork(model)
            updateReminder(model, now: now)
        }
    }

    // MARK: Widgets (at most every 30 s)

    private static func updateWidgets(_ model: AtlasModel, now: Date, force: Bool) {
        // Until the laptop has answered once, the state is empty: keep what the widgets already have.
        guard model.lastSeen != nil else { return }
        if !force && now.timeIntervalSince(lastWrite) < 29 { return }
        let data = buildData(model, now: now)
        if !force, let last = lastData, last.sameContent(as: data) { return }
        data.save()
        lastData = data
        lastWrite = now
        WidgetData.reloadWidgets()
    }

    private static func buildData(_ model: AtlasModel, now: Date) -> WidgetData {
        let s = model.state
        let nowS = now.timeIntervalSince1970
        let dayStart = Calendar.current.startOfDay(for: now).timeIntervalSince1970

        let open = s.todos.filter { !$0.done }.sorted { a, b in
            switch (a.dueAt, b.dueAt) {
            case let (x?, y?): return x == y ? a.id < b.id : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.id < b.id
            }
        }
        let doneToday = s.todos.filter { $0.done && ($0.doneAt ?? 0) >= dayStart }.count
        let next = s.events.filter { $0.startAt > nowS }.min { $0.startAt < $1.startAt }
        let rem = reminders(model).filter { $0.due > now }.min { $0.due < $1.due }

        return WidgetData(
            updated: now,
            theme: s.lookTheme,
            mode: s.lookMode,
            nextEventTitle: next?.title,
            nextEventAt: next.map { Date(timeIntervalSince1970: $0.startAt) },
            todos: open.prefix(3).map { WidgetTodo(id: $0.id, text: $0.text) },
            todosLeft: open.count,
            todosDoneToday: doneToday,
            reminderText: rem?.text,
            reminderAt: rem?.due)
    }

    /// The reminders the reminders builder keeps in "reminders.cache" ([{id,text,due_at}], seconds), else open
    /// to-dos with a time.
    private static func reminders(_ model: AtlasModel) -> [ReminderItem] {
        let doneIds = Set(model.state.todos.filter { $0.done }.map { $0.id })
        if let d = SharedStore.data(for: "reminders.cache"),
           let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] {
            var list: [ReminderItem] = []
            for o in arr {
                guard let id = JSON.int(o["id"]), let text = JSON.string(o["text"]), let due = JSON.double(o["due_at"]) else { continue }
                if doneIds.contains(id) { continue }
                let secs = due > 100_000_000_000 ? due / 1000 : due
                list.append(ReminderItem(id: id, text: text, due: Date(timeIntervalSince1970: secs)))
            }
            if !list.isEmpty { return list }
        }
        var list: [ReminderItem] = []
        for t in model.state.todos where !t.done {
            guard let due = t.dueAt else { continue }
            list.append(ReminderItem(id: t.id, text: t.text, due: Date(timeIntervalSince1970: due)))
        }
        return list
    }

    // MARK: Claude working

    private static func updateWork(_ model: AtlasModel) {
        let running = model.state.agents.filter { $0.status == "working" || $0.status == "waiting" }
        let picked = running.first(where: { $0.status == "waiting" }) ?? running.first
        guard let a = picked else {
            endWork(immediate: false)
            return
        }
        let stage = WorkStages.stage(forTool: a.lastTool, previous: stages[a.id] ?? 0)
        stages[a.id] = stage

        var question: String?
        if a.status == "waiting" {
            let perm = model.state.permissions.first(where: { $0.sessionId == a.id }) ?? model.state.permissions.first
            var q = perm?.questions.first?.question ?? perm?.summary ?? ""
            if q.isEmpty { q = "Claude has a question." }
            question = q
        }
        var line = a.lastAction.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { line = WorkStages.verb(stage) }
        if line.count > 60 { line = String(line.prefix(60)) }
        let state = WorkActivityAttributes.ContentState(stage: stage, line: line, needsYou: question)

        if let act = work, workSession == a.id {
            if lastWork != state {
                lastWork = state
                Task { await act.update(ActivityContent(state: state, staleDate: nil)) }
            }
            return
        }
        endWork(immediate: true)
        let title = a.project.isEmpty ? "a task" : a.project
        do {
            let act = try Activity<WorkActivityAttributes>.request(
                attributes: WorkActivityAttributes(title: title),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil)
            work = act
            workSession = a.id
            lastWork = state
        } catch {
            // Too many activities, or switched off in Settings: Atlas just carries on without one.
        }
    }

    private static func endWork(immediate: Bool) {
        guard let act = work else { return }
        work = nil
        workSession = nil
        lastWork = nil
        let last = act.content
        let policy: ActivityUIDismissalPolicy = immediate ? .immediate : .after(Date().addingTimeInterval(8))
        Task { await act.end(last, dismissalPolicy: policy) }
    }

    // MARK: Reminder countdown

    private static func updateReminder(_ model: AtlasModel, now: Date) {
        let soon = reminders(model).filter { $0.due > now && $0.due.timeIntervalSince(now) <= 3600 }
        let candidate = soon.min { $0.due < $1.due }

        if let ring = reminderRing {
            let keys = soon.map { key($0) }
            let gone = !keys.contains(reminderKey ?? "") && now < ring
            if now > ring.addingTimeInterval(60) || gone { endReminder() }
        }
        guard reminder == nil, let c = candidate else { return }
        let state = ReminderActivityAttributes.ContentState(ring: c.due, snoozed: false)
        do {
            let act = try Activity<ReminderActivityAttributes>.request(
                attributes: ReminderActivityAttributes(text: c.text),
                content: ActivityContent(state: state, staleDate: c.due.addingTimeInterval(60)),
                pushType: nil)
            reminder = act
            reminderKey = key(c)
            reminderRing = c.due
        } catch {
            // Switched off or too many: the notification and the alarm still ring.
        }
    }

    private static func key(_ r: ReminderItem) -> String {
        return "\(r.id)|\(Int(r.due.timeIntervalSince1970))"
    }

    private static func endReminder() {
        guard let act = reminder else { return }
        reminder = nil
        reminderKey = nil
        reminderRing = nil
        let last = act.content
        Task { await act.end(last, dismissalPolicy: .immediate) }
    }

    private static func endAll(immediate: Bool) {
        endWork(immediate: immediate)
        endReminder()
        // Anything the system still lists from an earlier run.
        for a in Activity<WorkActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        for a in Activity<ReminderActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
