import SwiftUI
import AtlasKit
import AtlasUI

/// One talk: what it was about, the to-dos, what was decided, open questions, and who said what.
struct TalkView: View {
    /// The laptop's id.
    let id: String

    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    @State private var page: TalkPage?
    @State private var failed: String?
    @State private var message: String?
    @State private var busy = false
    @State private var adding: Set<Int> = []
    @State private var naming: TalkSpeaker?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var askDelete = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Talk") { router.back() }
            AtlasPage(bottomInset: 24) {
                if let p = page {
                    head(p)
                    state(p)
                    StatusLine(message: $message)
                    notes(p)
                    transcript(p)
                    foot(p)
                } else if let why = failed {
                    EmptyState(why, eyes: .off)
                } else {
                    SkeletonBlock(height: 28)
                    SkeletonBlock(height: 90)
                    SkeletonBlock(height: 44)
                }
            }
            .refreshable { await load() }
        }
        .background(look.palette.page.ignoresSafeArea())
        .task(id: model.online) {
            await load()
            // While the laptop works on it the page keeps up, also when an event got lost.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { return }
                if page?.talk.state.isWorking == true { await load() }
            }
        }
        .task {
            for await e in model.events() where e.type == "talks.changed" {
                let which = JSON.idString(e.payload["id"])
                if which == nil || which == id { await load() }
            }
        }
        .sheet(item: $naming) { s in
            TalkNameSheet(speaker: s) { name, remember in try await setName(s, name, remember) }
        }
        .alert("Name of this talk", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Save") { rename() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this talk with its notes? It is deleted on your laptop too.", isPresented: $askDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Head

    private func head(_ p: TalkPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                newTitle = p.talk.title
                renaming = true
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(p.talk.title.isEmpty ? "Talk" : p.talk.title)
                        .font(look.title)
                        .foregroundStyle(look.palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "pencil")
                        .font(.system(size: 15))
                        .foregroundStyle(look.palette.ink2)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.online)
            .accessibilityHint("Changes the name")
            Text(TalkTime.words(p.talk.at) + ", " + TalkWords.length(p.talk.seconds))
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
    }

    @ViewBuilder
    private func state(_ p: TalkPage) -> some View {
        switch p.talk.state {
        case .recording, .reading, .writing:
            VStack(alignment: .leading, spacing: 10) {
                Text(TalkWords.detail(p.talk))
                    .font(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                if p.talk.state == .reading {
                    ProgressView(value: p.talk.progress).tint(look.palette.ink).accessibilityHidden(true)
                }
            }
            .padding(16)
            .talkCard(look)
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                Text("The notes didn't work.")
                    .font(look.body)
                TalkBigButton(title: "Try again", icon: "arrow.clockwise", filled: true) { makeNotes() }
                    .disabled(busy || !model.online)
            }
            .padding(16)
            .talkCard(look)
        case .ready:
            if p.minutes == nil && !p.turns.isEmpty {
                TalkBigButton(title: "Make the notes", icon: "square.and.pencil", filled: true) { makeNotes() }
                    .disabled(busy || !model.online)
            }
        }
    }

    // MARK: Notes

    @ViewBuilder
    private func notes(_ p: TalkPage) -> some View {
        if let m = p.minutes {
            if !m.summary.isEmpty {
                SectionLabel("In short")
                Text(m.summary)
                    .font(look.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .talkCard(look)
            }
            if !m.actions.isEmpty {
                SectionLabel("To-dos")
                VStack(spacing: 0) {
                    ForEach(m.actions) { a in
                        AtlasRow(a.text, detail: a.detail) { todoButton(a) }
                    }
                }
            }
            list("Decided", m.decisions)
            list("Open questions", m.questions)
            if m.isEmpty && p.talk.state == .ready {
                Text("There was nothing to note.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
        }
    }

    @ViewBuilder
    private func todoButton(_ a: TalkAction) -> some View {
        if a.isTodo {
            Label("Added", systemImage: "checkmark")
                .font(look.caption)
                .foregroundStyle(look.palette.good)
                .frame(minHeight: 44)
        } else {
            Button {
                addTodo(a)
            } label: {
                Text("Add")
                    .font(look.body.weight(.semibold))
                    .foregroundStyle(look.palette.ink)
                    .frame(minWidth: 64, minHeight: 44)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(look.palette.line, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.online || adding.contains(a.id))
            .accessibilityLabel("Add to your to-dos: " + a.text)
        }
    }

    @ViewBuilder
    private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            SectionLabel(title)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    Text(pair.element)
                        .font(look.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .talkCard(look)
        }
    }

    // MARK: Who said what

    @ViewBuilder
    private func transcript(_ p: TalkPage) -> some View {
        if !p.turns.isEmpty {
            SectionLabel("Who said what")
            Text("Tap a name to say who it is.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(p.turns) { t in turn(t, p) }
            }
        }
    }

    private func turn(_ t: TalkTurn, _ p: TalkPage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Button {
                    naming = p.speaker(t.speaker)
                } label: {
                    Text(p.name(t.speaker))
                        .font(look.body.weight(.semibold))
                        .foregroundStyle(look.palette.ink)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!model.online || p.speaker(t.speaker) == nil)
                .accessibilityHint("Gives this voice a name")
                Text(TalkWords.clock(t.from))
                    .font(look.caption.monospacedDigit())
                    .foregroundStyle(look.palette.ink2)
                if t.marked {
                    Label("Marked", systemImage: "flag.fill")
                        .font(look.caption)
                        .foregroundStyle(look.needsYou)
                }
            }
            Text(t.text)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Foot

    @ViewBuilder
    private func foot(_ p: TalkPage) -> some View {
        if model.online && !p.talk.state.isWorking {
            VStack(spacing: 12) {
                if p.minutes != nil {
                    TalkBigButton(title: "Make the notes again", icon: "arrow.clockwise") { makeNotes() }
                        .disabled(busy)
                }
                TalkBigButton(title: "Delete this talk", icon: "trash") { askDelete = true }
                    .disabled(busy)
            }
            .padding(.top, 16)
        } else if !model.online {
            Text("Your laptop is off. Changes work when it is on.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
    }

    // MARK: Actions

    private func load() async {
        do {
            page = try await AtlasAPI.talk(try model.requireLink(), id: id)
            failed = nil
        } catch {
            guard page == nil else { return }
            failed = model.online ? TalkTime.error(error) : "This talk's notes are on your laptop. They show when it is on."
        }
    }

    private func makeNotes() {
        run("Your laptop is making the notes.") { link in try await AtlasAPI.talkNotes(link, id: id) }
    }

    private func rename() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty || title == page?.talk.title { return }
        run(nil) { link in
            let saved = try await AtlasAPI.talkRename(link, id: id, title: title)
            page?.talk.title = saved
        }
    }

    private func addTodo(_ a: TalkAction) {
        adding.insert(a.id)
        Task {
            defer { adding.remove(a.id) }
            do {
                try await AtlasAPI.talkTodo(try model.requireLink(), id: id, index: a.id)
                page?.setTodo(a.id)
                Haptics.tick()
            } catch {
                message = TalkTime.error(error)
            }
        }
    }

    private func setName(_ s: TalkSpeaker, _ name: String, _ remember: Bool) async throws {
        let speakers = try await AtlasAPI.talkName(try model.requireLink(), id: id, speaker: s.id, name: name,
                                                   remember: remember)
        if !speakers.isEmpty { page?.speakers = speakers }
        Haptics.success()
        // The notes name people too.
        await load()
    }

    private func delete() {
        Task {
            busy = true
            defer { busy = false }
            do {
                try await AtlasAPI.talkDelete(try model.requireLink(), id: id)
                router.back()
            } catch {
                message = TalkTime.error(error)
            }
        }
    }

    /// One request to the laptop, then the page again.
    private func run(_ said: String?, _ work: @escaping @MainActor (PhoneLink) async throws -> Void) {
        Task {
            busy = true
            defer { busy = false }
            do {
                try await work(try model.requireLink())
                if let s = said { message = s }
                await load()
            } catch {
                message = TalkTime.error(error)
            }
        }
    }
}

/// Who is this voice? Remembering it for later talks is off until the person turns it on.
struct TalkNameSheet: View {
    let speaker: TalkSpeaker
    let onSave: @MainActor (_ name: String, _ remember: Bool) async throws -> Void

    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var remember = false
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    private var clean: String { return name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Who is " + speaker.name + "?")
                    .font(look.title)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                TextField("Name", text: $name)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($typing)
                    .onSubmit { save() }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 52)
                    .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Toggle(isOn: $remember) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember this voice")
                            .font(look.body)
                            .foregroundStyle(look.palette.ink)
                        Text("Kept only on your laptop.")
                            .font(look.caption)
                            .foregroundStyle(look.palette.ink2)
                    }
                }
                .tint(look.palette.good)
                .frame(minHeight: 52)
                if let p = problem {
                    Text(p)
                        .font(look.body)
                        .foregroundStyle(look.needsYou)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TalkBigButton(title: saving ? "One moment" : "Save", icon: "checkmark", filled: true) { save() }
                    .disabled(clean.isEmpty || saving)
                TalkBigButton(title: "Cancel", icon: "xmark") { dismiss() }
            }
            .padding(20)
        }
        .background(look.palette.page.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .onAppear {
            name = speaker.givenName
            typing = true
        }
    }

    private func save() {
        if clean.isEmpty || saving { return }
        saving = true
        problem = nil
        Task {
            do {
                try await onSave(clean, remember)
                dismiss()
            } catch {
                problem = TalkTime.error(error)
            }
            saving = false
        }
    }
}
