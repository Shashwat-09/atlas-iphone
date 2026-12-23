import SwiftUI
import AtlasKit
import AtlasUI

/// Every talk: the ones still on this phone first, then the laptop's, newest first.
struct TalksView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    @State private var talks: [Talk] = []
    @State private var loaded = false
    @State private var failed: String?
    @State private var deleting: LocalTalk?

    private var key: String? { return model.account?.laptopKey }

    private var onPhone: [LocalTalk] {
        return TalkList.onPhone(TalkKeeper.shared.talks.filter { $0.stage != .recording }, laptop: talks, key: key)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Talks") { router.back() }
            AtlasPage(bottomInset: 24) {
                TalkBigButton(title: TalkRecorder.shared.isOn ? "Recording. Tap to see it" : "Record a talk",
                              icon: TalkRecorder.shared.isOn ? "circle.fill" : "mic", filled: true) {
                    TalkEntry.record(router)
                }
                .padding(.top, 8)
                phoneSection
                laptopSection
            }
            .refreshable { await load() }
        }
        .background(look.palette.page.ignoresSafeArea())
        .task(id: "\(model.online)|\(TalkKeeper.shared.arrivals)") { await load() }
        .task {
            for await e in model.events() where e.type == "talks.changed" { await load() }
        }
        .confirmationDialog("Delete this talk? It was not sent to your laptop, so it is gone for good.",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = deleting { TalkKeeper.shared.delete(t.id) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
    }

    // MARK: On this phone

    @ViewBuilder
    private var phoneSection: some View {
        let mine = onPhone
        if !mine.isEmpty {
            SectionLabel("On this iPhone")
            VStack(spacing: 0) {
                ForEach(mine) { t in
                    AtlasRow(TalkTime.words(t.startedAt) + ", " + TalkWords.length(t.sound), detail: detail(t)) {
                        if t.stage != .sent { menu(t) }
                    }
                }
            }
        }
    }

    private func detail(_ t: LocalTalk) -> String {
        let line = TalkWords.detail(t, online: model.online, key: key)
        return t.cutShort && t.stage != .sent && t.isFor(key) ? line + ". Atlas was closed while it recorded; what came before is kept." : line
    }

    private func menu(_ t: LocalTalk) -> some View {
        Menu {
            if t.stage == .refused && t.isFor(key) {
                Button("Try again") { TalkKeeper.shared.again(t.id) }
            }
            Button("Delete", role: .destructive) { deleting = t }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(look.palette.ink2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More for this talk")
    }

    // MARK: On the laptop

    @ViewBuilder
    private var laptopSection: some View {
        if !talks.isEmpty {
            SectionLabel("Notes")
            VStack(spacing: 0) {
                ForEach(talks) { t in
                    Button {
                        router.openTalk(t.id)
                    } label: {
                        AtlasRow(t.title.isEmpty ? "Talk" : t.title,
                                 detail: TalkTime.words(t.at) + ". " + TalkWords.detail(t)) {
                            Image(systemName: "chevron.right").font(.system(size: 13)).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if let why = failed {
            EmptyState(why, eyes: .off)
        } else if !loaded {
            SkeletonBlock(height: 44)
            SkeletonBlock(height: 44)
        } else if onPhone.isEmpty {
            EmptyState("No talks yet. Put your iPhone on the table and record one.")
        }
        if !talks.isEmpty && !model.online {
            Text("Your laptop is off. This is the list from last time.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
    }

    private func load() async {
        guard let link = try? model.requireLink() else {
            if let raw = model.cached("talks") {
                talks = Talk.list(raw)
                loaded = true
            } else if !loaded {
                failed = "Your notes show here once your laptop is on."
            }
            return
        }
        do {
            let raw = try await AtlasAPI.talksRaw(link)
            talks = Talk.list(raw)
            model.remember("talks", raw)
            TalkKeeper.shared.forget(shownBy: talks, key: key)
            loaded = true
            failed = nil
        } catch {
            if !loaded { failed = TalkTime.error(error) }
        }
    }
}
