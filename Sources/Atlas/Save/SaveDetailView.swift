import SwiftUI
import AtlasKit
import AtlasUI

/// One save, opened from the wall: the big cover, the words, and Open / Done / Share.
struct SaveDetailView: View {
    let store: SaveStore
    let brief: SaveBrief
    let onClose: () -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.openURL) private var openURL

    @State private var full: SaveFull?
    @State private var message: String?
    @State private var shareItem: SaveShareItem?
    @State private var useOpen = false

    /// The newest copy of this save (the list may have changed it).
    private var current: SaveBrief {
        return store.brief(brief.id) ?? brief
    }

    private var done: Bool {
        return current.state == "done"
    }

    var body: some View {
        AtlasPage {
            backButton
            if current.kind != "note" {
                CoverView(brief: current, account: model.account)
                    .frame(maxWidth: SaveTabs.isTall(current.kind) ? 240 : .infinity)
                    .frame(maxWidth: .infinity)
            }
            Text(current.title.isEmpty ? current.source : current.title)
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !current.line.isEmpty {
                Text(current.line)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(facts)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            noteBlock
            summaryBlock
            if full == nil && !model.online {
                Text("The rest of this one isn't on this phone. It shows when your laptop is on.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            buttons
            ProjectQueueLines(saveId: brief.id)
            StatusLine(message: $message)
        }
        .background(look.palette.page.ignoresSafeArea())
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.startLocation.x < 40 && value.translation.width > 80 { onClose() }
                }
        )
        .task(id: "\(brief.id)|\(model.online)") {
            // The copy on the phone at once, then the laptop's newest.
            if full == nil { full = SaveKeeper.shared.full(brief.id) }
            if let newest = try? await store.full(model: model, id: brief.id) { full = newest }
        }
        .sheet(item: $shareItem) { item in
            SaveActivitySheet(items: item.items)
        }
        .sheet(isPresented: $useOpen) {
            UseInProjectSheet(saveId: brief.id,
                              title: current.title.isEmpty ? current.source : current.title,
                              link: full?.url ?? "",
                              summary: full?.summary ?? "") { sent in
                message = sent
            }
        }
    }

    private var backButton: some View {
        Button(action: onClose) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text("Save")
            }
            .font(look.body)
            .foregroundStyle(look.palette.accent)
            .frame(minHeight: 44, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Back to Save")
    }

    private var facts: String {
        var parts: [String] = []
        if !current.source.isEmpty { parts.append("from " + current.source) }
        if !current.topic.isEmpty { parts.append(current.topic) }
        if !current.collection.isEmpty { parts.append(current.collection) }
        if current.savedAt > 0 { parts.append(SaveTabs.ago(now: Date().timeIntervalSince1970, then: current.savedAt)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var noteBlock: some View {
        let text = (full?.note.isEmpty == false) ? (full?.note ?? "") : current.note
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Your note")
                Text(text)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(look.palette.warn.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .rotationEffect(.degrees(SaveTabs.tilt(current.id) / 2))
            }
        }
    }

    @ViewBuilder
    private var summaryBlock: some View {
        if let f = full, !f.summary.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("What it says")
                Text(f.summary)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
            PillButton("Open") { openIt() }
                .disabled(full == nil)
            PillButton(done ? "Not done" : "Done", style: .secondary) { toggleDone() }
                .disabled(!model.online)
            PillButton("Share", style: .secondary) { shareIt() }
                .disabled(full == nil)
            }
            PillButton("Use in a project", style: .outline) { useOpen = true }
                .disabled(full == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openIt() {
        guard let f = full else { return }
        if let url = SaveView.webURL(f.url) {
            openURL(url)
        } else {
            message = "This one has no link to open."
        }
    }

    private func shareIt() {
        guard let f = full else { return }
        if let url = SaveView.webURL(f.url) {
            shareItem = SaveShareItem(items: [url])
        } else {
            shareItem = SaveShareItem(items: [f.note.isEmpty ? current.title : f.note])
        }
    }

    private func toggleDone() {
        let target = !done
        Task {
            do {
                try await store.setDone(model: model, id: brief.id, done: target)
                if target { Haptics.tick() }
                message = target ? "Marked done." : "Marked not done."
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }
}
