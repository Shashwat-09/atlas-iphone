import SwiftUI
import Observation
import AtlasKit
import AtlasUI

/// Everything Home loads and does. The views only draw. Laptop calls time out after 20 seconds.
@MainActor @Observable
final class HomeController {
    var today: Today?
    var saveLine: String?
    var saveCount = 0
    var loading = false
    var refreshing = false
    var happy = false
    var loadFailed = false
    /// One short line after an action; the StatusLine clears it.
    var status: String?
    var undoAction: (() -> Void)?
    /// What the phone just asked for, shown at once until the laptop's own state catches up.
    var pendingDone: [Int: Bool] = [:]
    var hidden: Set<Int> = []
    /// To-dos just ticked: kept in their old place (as not done) for the whole Undo window, so rows below do not jump.
    var held: [Int: Todo] = [:]
    /// Bumped on every "Ticked off." so the status line restarts its timer and shows Undo each time.
    var statusSerial = 0
    /// Where each held to-do sat in the laptop's list when it was ticked, so it keeps that place.
    var heldIndex: [Int: Int] = [:]
    var answered: Set<String> = []
    var busy: Set<String> = []

    @ObservationIgnored private var seenNeeds: Set<String>?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var happyTask: Task<Void, Never>?
    @ObservationIgnored private var windowTasks: [Int: Task<Void, Never>] = [:]

    // MARK: Loading

    /// While the laptop is off: today as the laptop last sent it, so Calendar still shows.
    func restore(model: AtlasModel) {
        guard today == nil, let raw = model.cached("today"), let t = Today(json: raw) else { return }
        today = t
    }

    func reload(model: AtlasModel, pull: Bool = false) async {
        guard model.online, let link = try? model.requireLink() else { return }
        if loading { return }
        loading = true
        if pull { refreshing = true }
        do {
            let raw = try await withLaptopTimeout(20) { try await AtlasAPI.todayRaw(link) }
            guard let t = Today(json: raw) else { throw AtlasError.badReply }
            today = t
            model.remember("today", raw)
            loadFailed = false
        } catch {
            loadFailed = true
        }
        if let s = try? await withLaptopTimeout(20, { try await AtlasAPI.saveToday(link) }) {
            saveLine = s.suggestion?.text
            saveCount = s.library
        }
        loading = false
        refreshing = false
    }

    /// 800 ms after the last notes.state: reload today.
    func scheduleReload(model: AtlasModel) {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
            await self?.reload(model: model)
        }
    }

    func stopTasks() {
        reloadTask?.cancel()
        happyTask?.cancel()
    }

    /// Remember which asks are on screen. A new one that arrives later plays the warning haptic once.
    func noteNeeds(_ ids: Set<String>) {
        guard let seen = seenNeeds else {
            seenNeeds = ids
            return
        }
        if !ids.subtracting(seen).isEmpty { Haptics.warning() }
        seenNeeds = ids
    }

    private func happyBlink() {
        happyTask?.cancel()
        happy = true
        happyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            self?.happy = false
        }
    }

    private func forgetLater(_ work: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            work()
        }
    }

    /// Runs one laptop call. On failure sets the status line and returns false.
    private func run(_ model: AtlasModel, failure: String,
                     _ op: @escaping (PhoneLink) async throws -> Void) async -> Bool {
        do {
            let link = try model.requireLink()
            try await withLaptopTimeout(20) { try await op(link) }
            return true
        } catch {
            undoAction = nil
            status = laptopErrorLine(error, fallback: failure)
            return false
        }
    }

    // MARK: To-dos

    func setDone(_ t: Todo, done: Bool, model: AtlasModel) async {
        if done { Haptics.tick() }
        let id = t.id
        windowTasks[id]?.cancel()
        windowTasks[id] = nil
        if done && held[id] == nil {
            var original = t
            original.done = false
            original.doneAt = nil
            held[id] = original
            heldIndex[id] = model.state.todos.firstIndex(where: { $0.id == id }) ?? 0
        }
        pendingDone[id] = done
        let ok = await run(model, failure: "That didn't save. Try again.") { link in
            try await AtlasAPI.todoSet(link, id: id, done: done)
        }
        if ok {
            if done {
                happyBlink()
                undoAction = { [weak self] in
                    Task { await self?.setDone(t, done: false, model: model) }
                }
                status = "Ticked off."
                statusSerial += 1
            } else {
                undoAction = nil
                status = "Back on your list."
            }
            // The row stays put, struck through, while Undo is on screen (about 4 seconds); then it moves.
            scheduleRelease(id, nanos: done ? 4_500_000_000 : 2_500_000_000, model: model)
        } else {
            release(id)
        }
    }

    private func scheduleRelease(_ id: Int, nanos: UInt64, model: AtlasModel) {
        windowTasks[id]?.cancel()
        windowTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            if Task.isCancelled { return }
            self?.release(id)
            self?.scheduleReload(model: model)
        }
    }

    private func release(_ id: Int) {
        windowTasks[id] = nil
        withAnimation(Animation.easeInOut(duration: 0.25)) {
            held[id] = nil
            heldIndex[id] = nil
            pendingDone[id] = nil
        }
    }

    func snooze(_ t: Todo, model: AtlasModel) async {
        let id = t.id
        let ok = await run(model, failure: "That didn't snooze. Try again.") { link in
            _ = try await AtlasAPI.todoSnooze(link, id: id, minutes: 10)
        }
        if ok {
            undoAction = nil
            status = "Snoozed for 10 minutes."
        }
    }

    func tomorrow(_ t: Todo, now: Double, model: AtlasModel) async {
        let id = t.id
        let due = HomeLogic.tomorrowDue(t, now: now)
        let ok = await run(model, failure: "That didn't move. Try again.") { link in
            if let d = due {
                _ = try await AtlasAPI.todoRemind(link, id: id, dueAt: d)
            } else {
                _ = try await AtlasAPI.todoRemind(link, id: id, when: "tomorrow 9am")
            }
        }
        if ok {
            undoAction = nil
            status = "Moved to tomorrow."
        }
    }

    func edit(_ t: Todo, text: String, model: AtlasModel) async {
        let id = t.id
        let ok = await run(model, failure: "That didn't save. Try again.") { link in
            try await AtlasAPI.todoSet(link, id: id, text: text)
        }
        if ok {
            undoAction = { [weak self] in
                Task { await self?.edit(Todo(id: id, text: t.text, done: t.done, dueAt: t.dueAt), text: t.text, model: model) }
            }
            status = "Changed."
        }
    }

    func delete(_ t: Todo, model: AtlasModel) async {
        let id = t.id
        hidden.insert(id)
        let ok = await run(model, failure: "That didn't delete. Try again.") { link in
            try await AtlasAPI.todoDelete(link, id: id)
        }
        if ok {
            let text = t.text
            let due = t.dueAt
            undoAction = { [weak self] in
                Task { await self?.restore(text: text, dueAt: due, model: model) }
            }
            status = "Deleted."
        } else {
            hidden.remove(id)
        }
    }

    private func restore(text: String, dueAt: Double?, model: AtlasModel) async {
        let ok = await run(model, failure: "That didn't come back. Try again.") { link in
            _ = try await AtlasAPI.todoAdd(link, text: text, dueAt: dueAt)
        }
        if ok {
            undoAction = nil
            status = "Brought back."
        }
    }

    /// Adds a to-do. The laptop understands "tomorrow 5pm" inside the text. Returns true when it was added.
    func add(_ raw: String, model: AtlasModel) async -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return false }
        let ok = await run(model, failure: "That didn't save. Try again.") { link in
            _ = try await AtlasAPI.todoAdd(link, text: text)
        }
        if ok {
            undoAction = nil
            status = "Added."
        }
        return ok
    }

    // MARK: Needs you

    func answer(_ c: Confirm, choice: String, model: AtlasModel) async {
        busy.insert(c.id)
        let id = c.id
        let ok = await run(model, failure: "That didn't go through. Try again.") { link in
            try await AtlasAPI.confirmAnswer(link, id: id, choice: choice)
        }
        busy.remove(c.id)
        if ok {
            answered.insert(c.id)
            undoAction = nil
            status = HomeLogic.answered(choice)
        }
    }

    func answer(_ p: Permission, choice: String, model: AtlasModel) async {
        busy.insert(p.id)
        let id = p.id
        let ok = await run(model, failure: "That didn't go through. Try again.") { link in
            try await AtlasAPI.permissionAnswer(link, id: id, choice: choice)
        }
        busy.remove(p.id)
        if ok {
            answered.insert(p.id)
            undoAction = nil
            status = HomeLogic.answered(choice)
        }
    }

    // MARK: Timers

    func cancel(_ t: AtlasTimer, model: AtlasModel) async {
        let id = t.id
        let ok = await run(model, failure: "That didn't stop. Try again.") { link in
            try await AtlasAPI.timerCancel(link, id: id)
        }
        if ok {
            undoAction = nil
            status = "Timer stopped."
        }
    }
}
