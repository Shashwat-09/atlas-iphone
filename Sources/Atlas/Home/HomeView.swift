import SwiftUI
import AtlasKit
import AtlasUI

/// One row of the to-do list with the small line under it.
private struct TodoRowItem: Identifiable {
    let todo: Todo
    let detail: String?
    var id: Int { return todo.id }
}

/// Home: today on one page.
struct HomeView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase
    @State private var ctl = HomeController()
    @State private var newTodo = ""

    // MARK: What the page is built from

    private var confirms: [Confirm] {
        return model.state.confirms.filter { !ctl.answered.contains($0.id) }
    }

    private var permissions: [Permission] {
        return model.state.permissions.filter { !ctl.answered.contains($0.id) }
    }

    private var needsCount: Int { return confirms.count + permissions.count }

    private var needsIDs: Set<String> {
        return Set(model.state.confirms.map { $0.id } + model.state.permissions.map { $0.id })
    }

    private var eyesState: EyesState {
        return HomeLogic.eyes(online: model.online, refreshing: ctl.refreshing,
                              needsYou: needsCount > 0, happy: ctl.happy)
    }

    private var groups: TodoGroups {
        let visible = visibleTodos
        return TodoGroups.make(todos: visible, now: Date(), calendar: Calendar.current)
    }

    /// The laptop's list without deleted rows. A just-ticked to-do stays not-done AND at the place it had, until the
    /// Undo window ends (the laptop's own list moves done items to the end).
    private var visibleTodos: [Todo] {
        var list = model.state.todos.filter { !ctl.hidden.contains($0.id) && ctl.held[$0.id] == nil }
        let heldIDs = ctl.held.keys.sorted { (ctl.heldIndex[$0] ?? 0) < (ctl.heldIndex[$1] ?? 0) }
        for id in heldIDs {
            guard let t = ctl.held[id], !ctl.hidden.contains(id),
                  model.state.todos.contains(where: { $0.id == id }) else { continue }
            let at = min(ctl.heldIndex[id] ?? list.count, list.count)
            list.insert(t, at: at)
        }
        return list
    }

    private func rows(_ g: TodoGroups) -> [TodoRowItem] {
        let now = Date().timeIntervalSince1970
        var out: [TodoRowItem] = []
        for t in g.overdue { out.append(TodoRowItem(todo: t, detail: HomeLogic.todoDetail(t, now: now, overdue: true))) }
        for t in g.today { out.append(TodoRowItem(todo: t, detail: HomeLogic.todoDetail(t, now: now, overdue: false))) }
        for t in g.later { out.append(TodoRowItem(todo: t, detail: HomeLogic.todoDetail(t, now: now, overdue: false))) }
        for t in g.doneToday { out.append(TodoRowItem(todo: t, detail: nil)) }
        return out
    }

    // MARK: Body

    var body: some View {
        AtlasPage(eyes: eyesState) {
            header
            if !model.online { offlineLine }
            needsSection
            todoSection
            calendarSection
            reminderSection
            timerSection
            factsRow
            alsoToday
        }
        .overlay(alignment: .bottom) { statusOverlay }
        .refreshable { await ctl.reload(model: model, pull: true) }
        .task(id: model.online && router.tab == "home") {
            // Load now, then again every 60 seconds while the laptop is reachable and Home is the tab on screen
            // (RootView keeps hidden tabs alive, so this task is not cancelled by a tab switch on its own).
            guard model.online, router.tab == "home" else { return }
            await ctl.reload(model: model)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                await ctl.reload(model: model)
            }
        }
        .task {
            // The laptop's lists changed: reload today a moment later.
            for await e in model.events() {
                if e.type == "notes.state" { ctl.scheduleReload(model: model) }
            }
        }
        .onChange(of: needsIDs) { _, ids in ctl.noteNeeds(ids) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await ctl.reload(model: model) } }
        }
        .onAppear { ctl.noteNeeds(needsIDs) }
        .onDisappear { ctl.stopTasks() }
    }

    // MARK: Header and calm lines

    private var header: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                PageTitle(HomeLogic.greeting(hour: hour))
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                Text(HomeLogic.summary(needs: needsCount, todosToday: groups.overdue.count + groups.today.count))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                router.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 20))
                    .foregroundStyle(look.palette.ink2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var offlineLine: some View {
        var line = "Your laptop is away. Showing what Atlas last knew."
        if let t = model.lastSeen {
            line += " Last seen \(t.formatted(date: .omitted, time: .shortened))."
        }
        return Text(line)
            .font(look.caption)
            .foregroundStyle(look.palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var statusOverlay: some View {
        Group {
            if ctl.status != nil {
                StatusLine(message: $ctl.status, onUndo: ctl.undoAction)
                    .id(ctl.statusSerial)
                    .padding(.horizontal, 14)
                    .background(look.palette.surface, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 92)
            }
        }
    }

    // MARK: Needs you

    @ViewBuilder
    private var needsSection: some View {
        if needsCount > 0 {
            SectionLabel("Needs you")
            ForEach(confirms, id: \.id) { c in
                ConfirmCardView(confirm: c, enabled: model.online, busy: ctl.busy.contains(c.id)) { choice in
                    Task { await ctl.answer(c, choice: choice, model: model) }
                }
            }
            ForEach(permissions, id: \.id) { p in
                PermissionCardView(permission: p, enabled: model.online, busy: ctl.busy.contains(p.id),
                                   onChoose: { choice in
                                       Task { await ctl.answer(p, choice: choice, model: model) }
                                   },
                                   onOffice: { router.openWeb("agents") })
            }
        }
    }

    // MARK: To-dos

    @ViewBuilder
    private var todoSection: some View {
        let g = groups
        let items = rows(g)
        let open = g.overdue.count + g.today.count + g.later.count
        SectionLabel("To-dos")
        if !items.isEmpty {
            Text("\(g.doneToday.count) of \(open + g.doneToday.count) done")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        VStack(spacing: 0) {
            ForEach(items) { item in
                TodoRowView(
                    todo: item.todo,
                    isDone: ctl.pendingDone[item.todo.id] ?? item.todo.done,
                    detail: item.detail,
                    enabled: model.online,
                    onSetDone: { done in Task { await ctl.setDone(item.todo, done: done, model: model) } },
                    onSnooze: { Task { await ctl.snooze(item.todo, model: model) } },
                    onTomorrow: { Task { await ctl.tomorrow(item.todo, now: Date().timeIntervalSince1970, model: model) } },
                    onEdit: { text in Task { await ctl.edit(item.todo, text: text, model: model) } },
                    onDelete: { Task { await ctl.delete(item.todo, model: model) } }
                )
            }
        }
        if items.isEmpty {
            Text("Nothing on your list.")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
        }
        addField
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .foregroundStyle(look.palette.ink2)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            TextField("Add a to-do", text: $newTodo)
                .font(look.body)
                .submitLabel(.done)
                .onSubmit { submitNew() }
                .disabled(!model.online)
        }
        .frame(minHeight: 48)
    }

    private func submitNew() {
        let text = newTodo
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        Task {
            if await ctl.add(text, model: model) { newTodo = "" }
        }
    }

    // MARK: Calendar, reminders, timers

    @ViewBuilder
    private var calendarSection: some View {
        let items = ctl.today?.calendar ?? []
        let now = Date().timeIntervalSince1970
        let next = HomeLogic.nextIndex(items, now: now)
        if !items.isEmpty {
            SectionLabel("Calendar")
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                    calendarRow(pair.element, isNext: pair.offset == next)
                }
            }
        } else if ctl.loading && ctl.today == nil && model.online {
            SectionLabel("Calendar")
            SkeletonBlock(height: 18)
            SkeletonBlock(width: 220, height: 18)
        }
    }

    private func calendarRow(_ item: CalendarItem, isNext: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(HomeLogic.clock(item.startAt))
                .font(look.body.monospacedDigit())
                .foregroundStyle(look.palette.ink2)
                .frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(isNext ? look.body.weight(.semibold) : look.body)
                    .foregroundStyle(look.palette.ink)
                if isNext || item.source == "google" {
                    Text(captionFor(item, isNext: isNext))
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, isNext ? 10 : 0)
        .frame(minHeight: 44)
        .background(isNext ? look.palette.accent.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: min(look.radius, 10), style: .continuous))
        .overlay(alignment: .bottom) {
            Rectangle().fill(look.palette.line).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func captionFor(_ item: CalendarItem, isNext: Bool) -> String {
        var parts: [String] = []
        if isNext { parts.append("Next") }
        if item.source == "google" { parts.append("Google Calendar") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var reminderSection: some View {
        let now = Date().timeIntervalSince1970
        let list = HomeLogic.reminders(visibleTodos, now: now)
        if !list.isEmpty {
            SectionLabel("Reminders")
            VStack(spacing: 0) {
                ForEach(Array(list.prefix(5)), id: \.id) { t in
                    AtlasRow(t.text, detail: HomeLogic.ringsAt(dueAt: t.dueAt ?? now, now: now))
                }
            }
        }
    }

    @ViewBuilder
    private var timerSection: some View {
        let now = Date().timeIntervalSince1970
        let list = HomeLogic.runningTimers(model.state.timers, now: now)
        if !list.isEmpty {
            SectionLabel("Timers")
            VStack(spacing: 0) {
                ForEach(list, id: \.id) { t in
                    TimerRowView(timer: t, enabled: model.online) {
                        Task { await ctl.cancel(t, model: model) }
                    }
                }
            }
        }
    }

    // MARK: Small facts and Also today

    @ViewBuilder
    private var factsRow: some View {
        let line = HomeLogic.facts(ctl.today)
        if !line.isEmpty {
            Text(line)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var alsoToday: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Also today")
            HStack(spacing: 12) {
                TileButton(title: "Office",
                           line: HomeLogic.officeLine(agents: model.state.agents, needs: model.state.permissions.count)) {
                    router.openWeb("agents")
                }
                TileButton(title: "Save", line: saveLine) {
                    router.openSave()
                }
            }
        }
    }

    private var saveLine: String {
        if let s = ctl.saveLine, !s.isEmpty { return s }
        if ctl.saveCount > 0 { return "\(ctl.saveCount) saved" }
        return "Nothing new"
    }
}
