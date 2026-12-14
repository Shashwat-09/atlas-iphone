import SwiftUI
import AtlasKit
import AtlasUI

/// One agent: Chat (what you asked, what it said, messages you send it) and History (every step it took).
struct AgentDetailView: View {
    let target: AgentTarget
    let onClose: () -> Void
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    @State private var pane: AgentPane
    @State private var info: HistorySession?

    init(target: AgentTarget, onClose: @escaping () -> Void) {
        self.target = target
        self.onClose = onClose
        _pane = State(initialValue: target.pane)
    }

    private var live: AgentSession? { model.state.agents.first { $0.id == target.id } }
    private var agentKey: String { live?.agent ?? info?.agent ?? target.agent }
    private var name: String { AgentsLogic.agentName(agentKey) }

    private var subtitle: String {
        let place = (live?.project).flatMap { $0.isEmpty ? nil : $0 } ?? (info?.project ?? target.project)
        let status = AgentsLogic.statusWords(live?.status ?? info?.status ?? "ended")
        return [place, status].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onClose) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Agents")
                }
                .font(look.body)
                .foregroundStyle(look.palette.accent)
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(look.title).foregroundStyle(look.palette.ink)
                Text(subtitle).font(look.caption).foregroundStyle(look.palette.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .accessibilityElement(children: .combine)
            Picker("Show", selection: $pane) {
                ForEach(AgentPane.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            switch pane {
            case .chat:
                AgentChatView(id: target.id, agent: agentKey, name: name)
            case .history:
                AgentHistoryView(id: target.id, status: live?.status, onSession: { info = $0 })
            }
        }
        .background(look.palette.page.ignoresSafeArea())
    }
}

/// A session's steps: newest page, older pages on request, refreshed while it is on screen.
@MainActor
@Observable
final class AgentStepsStore {
    var page: HistoryPage?
    var failed = false
    var busy = false

    func load(_ link: PhoneLink, id: String, filter: HistoryFilter) async {
        do {
            let p = try await AtlasAPI.agentHistory(link, id: id, filter: filter)
            if let old = page, let firstNew = p.steps.first?.at {
                // Keep older pages already loaded; the newest page replaces the rest.
                let keep = old.steps.filter { $0.at < firstNew }
                page = keep.isEmpty ? p : HistoryPage(merging: p, olderSteps: keep, more: old.more)
            } else {
                page = p
            }
            failed = false
        } catch {
            if page == nil { failed = true }
        }
    }

    func older(_ link: PhoneLink, id: String, filter: HistoryFilter) async {
        guard let first = page?.steps.first?.at, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let p = try await AtlasAPI.agentHistory(link, id: id, before: first, filter: filter)
            if let cur = page {
                page = HistoryPage(merging: cur, olderSteps: p.steps, more: p.more)
            }
        } catch {
            failed = true
        }
    }

    func reset() {
        page = nil
        failed = false
    }
}

extension HistoryPage {
    /// This page with older steps put in front.
    init(merging base: HistoryPage, olderSteps: [AgentStep], more: Bool) {
        self = base
        self.steps = AgentsLogic.merged(olderSteps, base.steps)
        self.more = more
    }
}

struct AgentHistoryView: View {
    let id: String
    let status: String?
    let onSession: (HistorySession) -> Void
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    @State private var store = AgentStepsStore()
    @State private var filter: HistoryFilter = .all
    @State private var openKey: String?

    var body: some View {
        AtlasPage {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 12) {
                    if let p = store.page, !p.steps.isEmpty {
                        Text(AgentsLogic.summary(p.steps)).font(look.caption).foregroundStyle(look.palette.ink2)
                    }
                    chips
                    body2
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: store.page?.steps.last?.id) { _, _ in
                    proxy.scrollTo("end")
                }
            }
        }
        .task(id: "\(filter.rawValue)|\(model.online)") {
            store.reset()
            await refresh()
            // New steps show as they happen: ask again every few seconds while this is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                await refresh()
            }
        }
    }

    private func refresh() async {
        guard let link = try? model.requireLink() else {
            if store.page == nil { store.failed = true }
            return
        }
        await store.load(link, id: id, filter: filter)
        if let s = store.page?.session { onSession(s) }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HistoryFilter.allCases, id: \.self) { f in
                    Button { filter = f } label: {
                        Text(f.label)
                            .font(look.caption)
                            .foregroundStyle(filter == f ? look.palette.onAccent : look.palette.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(filter == f ? look.palette.accent : look.palette.surface2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == f ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var body2: some View {
        if store.failed && store.page == nil {
            VStack(spacing: 12) {
                EmptyState(model.online ? "Couldn't load the history." : "Can't reach your laptop.", eyes: .off)
                PillButton("Try Again", style: .secondary) { Task { await refresh() } }
            }
        } else if let p = store.page {
            if p.steps.isEmpty {
                Text(filter == .all ? "No steps saved for this session yet. New steps show here as they happen."
                                    : "No steps of this kind yet.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
            if p.more {
                PillButton(store.busy ? "Loading" : "Earlier steps", style: .secondary) {
                    Task {
                        if let link = try? model.requireLink() { await store.older(link, id: id, filter: filter) }
                    }
                }
                .disabled(store.busy)
            }
            let list = AgentsLogic.rows(p.steps)
            ForEach(Array(list.enumerated()), id: \.element.key) { pair in
                stepRow(pair.element, alert: pair.element.kind == .ask && pair.offset == list.count - 1
                        && (status ?? p.session.status) == "waiting")
            }
            let asks = model.state.permissions.filter { $0.sessionId == id }
            if !asks.isEmpty {
                Text(asks.count == 1 ? "This agent is waiting for your answer. Answer it from Needs you."
                                     : "This agent is waiting for \(asks.count) answers. Answer them from Needs you.")
                    .font(look.caption)
                    .foregroundStyle(look.needsYou)
            }
        } else {
            VStack(spacing: 10) {
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
            }
        }
    }

    private func stepRow(_ r: AgentsLogic.Row, alert: Bool) -> some View {
        let expanded = openKey == r.key
        let canOpen = AgentsLogic.canOpen(r)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if canOpen { openKey = expanded ? nil : r.key }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Text(Self.clock(r.at))
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                        .frame(width: 44, alignment: .leading)
                    Image(systemName: Self.icon(r.kind))
                        .font(look.caption)
                        .foregroundStyle(alert ? look.needsYou : look.palette.ink2)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert ? "Needs you" : r.title)
                            .font(look.body)
                            .foregroundStyle(alert ? look.needsYou : look.palette.ink)
                            .multilineTextAlignment(.leading)
                        if !r.sub.isEmpty && !expanded {
                            Text(r.sub)
                                .font(r.mono ? .system(.footnote, design: .monospaced) : look.caption)
                                .foregroundStyle(look.palette.ink2)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            if expanded, let d = r.detail {
                Text(d)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(look.palette.ink)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(look.palette.line).frame(height: 1)
        }
    }

    static func clock(_ sec: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeStyle = .short
        f.dateStyle = .none
        return f.string(from: Date(timeIntervalSince1970: sec))
    }

    static func icon(_ k: StepKind) -> String {
        switch k {
        case .prompt: return "bubble.left"
        case .read: return "doc.text"
        case .edit: return "pencil"
        case .search: return "magnifyingglass"
        case .command: return "terminal"
        case .failed: return "exclamationmark.triangle"
        case .ask: return "bell"
        case .decision: return "checkmark.circle"
        case .sent: return "paperplane"
        case .done: return "checkmark"
        case .tool: return "wrench"
        }
    }
}

/// What you asked, what it said, and a box to message it (Claude Code only).
struct AgentChatView: View {
    let id: String
    let agent: String
    let name: String
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    @State private var store = AgentStepsStore()
    @State private var text = ""
    @State private var sending = false
    @State private var note: String?
    @State private var noteBad = false

    var body: some View {
        AtlasPage {
            if store.failed && store.page == nil {
                VStack(spacing: 12) {
                    EmptyState(model.online ? "Couldn't load the chat." : "Can't reach your laptop.", eyes: .off)
                    PillButton("Try Again", style: .secondary) { Task { await refresh() } }
                }
            } else if let p = store.page {
                let said = p.steps.filter { $0.kind != .decision }
                if said.isEmpty {
                    Text("No messages in this session yet.").font(look.body).foregroundStyle(look.palette.ink2)
                }
                ForEach(said, id: \.id) { s in bubble(s) }
            } else {
                SkeletonBlock(height: 44)
            }
            if agent == "claude" {
                HStack(spacing: 8) {
                    TextField("Message \(name)", text: $text, axis: .vertical)
                        .font(look.body)
                        .foregroundStyle(look.palette.ink)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit { send() }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                    Button { send() } label: {
                        Image(systemName: "arrow.up")
                            .font(look.body)
                            .foregroundStyle(look.palette.onAccent)
                            .frame(width: 44, height: 44)
                            .background(look.palette.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending || !model.online)
                    .accessibilityLabel("Send")
                }
            } else {
                Text("\(name) can't take messages from Atlas yet. Answer it in its own window.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            if let note {
                Text(note).font(look.caption).foregroundStyle(noteBad ? look.palette.bad : look.palette.ink2)
            }
        }
        .task(id: model.online) {
            store.reset()
            await refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                await refresh()
            }
        }
    }

    private func bubble(_ s: AgentStep) -> some View {
        let b = AgentsLogic.bubble(s)
        return VStack(alignment: b.mine ? .trailing : .leading, spacing: 2) {
            Text(b.text)
                .font(look.body)
                .foregroundStyle(b.mine ? look.palette.onAccent : look.palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(b.mine ? look.palette.accent : look.palette.surface2,
                            in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                .textSelection(.enabled)
            Text(AgentHistoryView.clock(s.at) + (s.kind == .sent ? ", from Atlas" : ""))
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        .frame(maxWidth: .infinity, alignment: b.mine ? .trailing : .leading)
    }

    private func refresh() async {
        guard let link = try? model.requireLink() else {
            if store.page == nil { store.failed = true }
            return
        }
        await store.load(link, id: id, filter: .messages)
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending, let link = try? model.requireLink() else { return }
        sending = true
        note = nil
        Task {
            do {
                note = try await AtlasAPI.agentMessage(link, id: id, text: t)
                noteBad = false
                text = ""
                await refresh()
            } catch AtlasError.laptop(let words) {
                note = words
                noteBad = true
            } catch {
                note = "Atlas isn't connected. Try again."
                noteBad = true
            }
            sending = false
        }
    }
}
