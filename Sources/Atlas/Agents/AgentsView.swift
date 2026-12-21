import SwiftUI
import AtlasKit
import AtlasUI

/// The agent a screen is about: enough to show its name before the history loads.
struct AgentTarget: Equatable, Identifiable {
    var id: String
    var agent: String
    var project: String
    var pane: AgentPane
}

enum AgentPane: String, CaseIterable {
    case chat = "Chat"
    case history = "History"
}

private enum AgentsMode: String, CaseIterable {
    case needs = "Needs you"
    case everything = "Everything"
    case office = "Office"
}

/// Agents: what needs you, what is running now, and every past session. Tap one for its chat and history.
struct AgentsView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mode: AgentsMode = .needs
    @State private var open: AgentTarget?
    @State private var answering: Set<String> = []
    @State private var note: String?

    init() {}

    var body: some View {
        ZStack {
            listPage
            if let target = open {
                AgentDetailView(target: target, onClose: { open = nil })
                    .id(target.id)
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.25), value: open?.id)
        .background(look.palette.page.ignoresSafeArea())
    }

    private var listPage: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Agents") { router.back() }
            Picker("Show", selection: $mode) {
                ForEach(AgentsMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            switch mode {
            case .needs: needsPage
            case .everything:
                AgentsEverythingView(onOpen: { s in
                    open = AgentTarget(id: s.sessionId, agent: s.agent, project: s.project, pane: .history)
                })
            case .office:
                AgentsOfficeView(onOpen: { target in open = target })
            }
        }
    }

    // MARK: Needs you and running now

    private var needsPage: some View {
        AtlasPage {
            if !model.online {
                Text(model.notice == .connecting ? LinkWords.connecting : "Can't reach your laptop. What was last seen shows here.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            let asks = model.state.permissions
            if asks.isEmpty {
                Text("Nothing needs you right now.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
            ForEach(asks, id: \.id) { p in
                PermissionCardView(permission: p, enabled: model.online, busy: answering.contains(p.id),
                                   onChoose: { choice in answer(p, choice: choice) },
                                   onOffice: { openAgent(id: p.sessionId, agent: p.agent, project: p.project) })
            }
            if let note {
                Text(note).font(look.caption).foregroundStyle(look.palette.ink2)
            }
            SectionLabel("Running now")
            let agents = model.state.agents
            if agents.isEmpty {
                Text("No agent sessions right now.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
            ForEach(agents, id: \.id) { a in
                Button {
                    open = AgentTarget(id: a.id, agent: a.agent, project: a.project, pane: .chat)
                } label: {
                    AgentRunningRow(agent: a)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func openAgent(id: String, agent: String, project: String) {
        guard !id.isEmpty else { return }
        open = AgentTarget(id: id, agent: agent, project: project, pane: .chat)
    }

    private func answer(_ p: Permission, choice: String) {
        guard let link = try? model.requireLink() else {
            note = "Can't reach your laptop. Try again in a moment."
            return
        }
        answering.insert(p.id)
        note = nil
        Task {
            do {
                try await AtlasAPI.permissionAnswer(link, id: p.id, choice: choice)
            } catch {
                note = "That didn't go through. Try again."
            }
            answering.remove(p.id)
        }
    }
}

/// A status dot in the theme's colours.
struct AgentStatusDot: View {
    let status: String
    @Environment(\.look) private var look

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch status {
        case "working": return look.palette.good
        case "waiting": return look.needsYou
        default: return look.palette.ink2.opacity(0.5)
        }
    }
}

/// One running agent: project, last action, status.
struct AgentRunningRow: View {
    let agent: AgentSession
    @Environment(\.look) private var look

    var body: some View {
        let name = AgentsLogic.agentName(agent.agent)
        AtlasRow(agent.project.isEmpty ? name : agent.project,
                 detail: agent.lastAction.isEmpty ? name : agent.lastAction) {
            HStack(spacing: 8) {
                AgentStatusDot(status: agent.status)
                Text(AgentsLogic.statusLabel(agent.status)).font(look.caption)
                Image(systemName: "chevron.right").font(look.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every session with a history: search, by day, "Show more".
struct AgentsEverythingView: View {
    let onOpen: (PastSession) -> Void
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    @State private var search = ""
    @State private var rows: [PastSession]?
    @State private var more = false
    @State private var failed = false
    @State private var busy = false

    var body: some View {
        AtlasPage {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.palette.ink2).accessibilityHidden(true)
                TextField("Search all agent work", text: $search)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            content
        }
        .refreshable { await load(reset: true) }
        .task(id: "\(search)|\(model.online)") {
            if !search.isEmpty {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            await load(reset: true)
            // A session started, changed or ended: keep the list fresh while it is on screen.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled { return }
                await load(reset: true, quiet: true)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if failed && rows == nil {
            VStack(spacing: 12) {
                EmptyState(model.online ? "That didn't load." : "Can't reach your laptop, so there is nothing to show yet.", eyes: .off)
                PillButton("Try Again", style: .secondary) { Task { await load(reset: true) } }
            }
        } else if let list = rows {
            if list.isEmpty {
                EmptyState(search.isEmpty ? "No agent work yet. It shows here as agents run."
                                          : "Nothing matches that.")
            } else {
                ForEach(AgentsLogic.grouped(list), id: \.name) { group in
                    SectionLabel(group.name)
                    ForEach(group.rows, id: \.sessionId) { s in
                        Button { onOpen(s) } label: { pastRow(s) }
                            .buttonStyle(.plain)
                    }
                }
                if more {
                    PillButton(busy ? "Loading" : "Show more", style: .secondary) {
                        Task { await load(reset: false) }
                    }
                    .disabled(busy)
                }
            }
        } else {
            VStack(spacing: 10) {
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
            }
        }
    }

    private func pastRow(_ s: PastSession) -> some View {
        let who = AgentsLogic.agentName(s.agent) + (s.project.isEmpty ? "" : " in \(s.project)")
        return AtlasRow(who, detail: AgentsLogic.rowLine(s)) {
            HStack(spacing: 8) {
                AgentStatusDot(status: s.status)
                Text(AgentsLogic.shortWhen(s.lastAt)).font(look.caption)
                Image(systemName: "chevron.right").font(look.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func load(reset: Bool, quiet: Bool = false) async {
        guard let link = try? model.requireLink() else {
            if rows == nil { failed = true }
            return
        }
        if busy && !quiet { return }
        if !quiet { busy = true }
        defer { if !quiet { busy = false } }
        do {
            let before: Double? = reset ? nil : rows?.last?.lastAt
            let page = try await AtlasAPI.agentSessions(link, search: search.trimmingCharacters(in: .whitespaces), before: before)
            if reset {
                rows = page.sessions
            } else {
                rows = (rows ?? []) + page.sessions
            }
            more = page.more
            failed = false
        } catch {
            if rows == nil { failed = true }
        }
    }
}
