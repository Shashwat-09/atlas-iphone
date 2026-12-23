import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// What the Share sheet is about to share.
struct SaveShareItem: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// The system Share sheet.
struct SaveActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Save: the picture grid of saved things.
struct SaveView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var store = SaveStore()
    @State private var tab = "All"
    @State private var query = ""
    @State private var message: String?
    @State private var detail: SaveBrief?
    @State private var shareItem: SaveShareItem?
    @State private var linkText = ""
    @State private var adding = false

    var body: some View {
        ZStack {
            listPage
            if let d = detail {
                SaveDetailView(store: store, brief: d, onClose: { detail = nil })
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.25), value: detail?.id)
        .sheet(item: $shareItem) { item in
            SaveActivitySheet(items: item.items)
        }
    }

    // MARK: The list page

    private var listPage: some View {
        AtlasPage {
            PageTitle("Save")
            Text(SaveTabs.summary(total: store.total, newToday: SaveTabs.newToday(store.items, startOfDay: SaveTabs.startOfToday())))
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            searchField
            addField
            TalkEntry()
            IndexTabs(SaveTabs.all, selection: $tab)
            StatusLine(message: $message)
            ProjectQueueLines(saveId: nil)
            content
        }
        .refreshable {
            await reload()
        }
        .task(id: "\(query)|\(model.online)") {
            if store.loaded && !query.isEmpty {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            await reload()
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(look.palette.ink2)
                .accessibilityHidden(true)
            TextField("Search or ask your saves", text: $query)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(look.palette.ink2)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
    }

    /// Save a link or some words: type it or paste what was copied.
    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "link")
                .foregroundStyle(look.palette.ink2)
                .accessibilityHidden(true)
            TextField(model.online ? "Paste a reel or link to save" : "Saving a link needs your laptop", text: $linkText)
                .disabled(!model.online)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { addLink() }
            if linkText.isEmpty {
                Button("Paste") {
                    linkText = (UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .font(look.body)
                .foregroundStyle(look.palette.accent)
                .frame(minHeight: 44)
            } else {
                Button("Save") { addLink() }
                    .font(look.body.weight(.semibold))
                    .foregroundStyle(look.palette.accent)
                    .frame(minHeight: 44)
                    .disabled(adding)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
    }

    private func addLink() {
        let text = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || adding { return }
        if !model.online {
            message = "Needs your laptop. Saving a link works when it is on."
            return
        }
        let lower = text.lowercased()
        let isLink = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
            && text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        adding = true
        Task {
            defer { adding = false }
            do {
                let link = try model.requireLink()
                let added = try await AtlasAPI.saveAdd(link, url: isLink ? text : nil, text: isLink ? nil : text)
                if !added.saved && !added.message.isEmpty {
                    message = added.message
                } else {
                    message = "Saved to Atlas."
                    linkText = ""
                    Haptics.success()
                    await reload()
                }
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }

    private var shown: [SaveBrief] {
        let items: [SaveBrief] = store.items.filter { SaveTabs.matches(tab, $0) }
        return items
    }

    @ViewBuilder
    private var content: some View {
        if !store.loaded && store.failed {
            VStack(spacing: 12) {
                EmptyState("Nothing saved on this phone yet. Your saves show here once the laptop has been on.", eyes: .off)
            }
        } else if !store.loaded {
            skeletons
        } else if shown.isEmpty {
            if !query.isEmpty {
                EmptyState("Nothing matches that.")
            } else if tab == "All" {
                EmptyState("Nothing saved yet. Share a reel or link to Atlas from any app.")
            } else {
                EmptyState("Nothing here yet.")
            }
        } else {
            wall
        }
    }

    private var skeletons: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 12) {
                SkeletonBlock(height: 220)
                SkeletonBlock(height: 120)
            }
            VStack(spacing: 12) {
                SkeletonBlock(height: 130)
                SkeletonBlock(height: 220)
            }
        }
        .accessibilityLabel("Loading your saves")
    }

    private var wall: some View {
        let cols = SaveTabs.split(shown)
        return HStack(alignment: .top, spacing: 12) {
            LazyVStack(spacing: 12) {
                ForEach(cols.left, id: \.id) { b in card(b) }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            LazyVStack(spacing: 12) {
                ForEach(cols.right, id: \.id) { b in card(b) }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func card(_ b: SaveBrief) -> some View {
        let done = store.isDone(b)
        return Button {
            detail = b
        } label: {
            SaveCard(brief: b, account: model.account, done: done)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                openLink(b)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            if !store.collections.isEmpty {
                Menu {
                    ForEach(store.collections, id: \.name) { c in
                        Button(c.name) { move(b, to: c.name) }
                    }
                } label: {
                    Label("Move", systemImage: "folder")
                }
            }
            Button {
                share(b)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Button {
                toggleDone(b, done: !done)
            } label: {
                Label(done ? "Not done" : "Done", systemImage: done ? "circle" : "checkmark.circle")
            }
        } preview: {
            SavePreview(brief: b, account: model.account)
        }
    }

    // MARK: Actions

    private func reload() async {
        let grew = await store.load(model: model, query: query)
        if grew {
            Haptics.success()
            message = "Saved to Atlas."
        }
    }

    private func openLink(_ b: SaveBrief) {
        Task {
            do {
                let full = try await store.full(model: model, id: b.id)
                if let url = SaveView.webURL(full.url) {
                    openURL(url)
                } else {
                    message = "This one has no link to open."
                }
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }

    private func share(_ b: SaveBrief) {
        Task {
            do {
                let full = try await store.full(model: model, id: b.id)
                if let url = SaveView.webURL(full.url) {
                    shareItem = SaveShareItem(items: [url])
                } else {
                    let text = full.note.isEmpty ? b.title : full.note
                    shareItem = SaveShareItem(items: [text])
                }
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }

    private func move(_ b: SaveBrief, to collection: String) {
        Task {
            do {
                try await store.move(model: model, id: b.id, to: collection)
                message = "Moved to \(collection)."
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }

    private func toggleDone(_ b: SaveBrief, done: Bool) {
        Task {
            do {
                try await store.setDone(model: model, id: b.id, done: done)
                if done { Haptics.tick() }
                message = done ? "Marked done." : "Marked not done."
            } catch {
                message = SaveTabs.error(error)
            }
        }
    }

    /// Only web addresses are opened from a save.
    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        return (scheme == "http" || scheme == "https") ? url : nil
    }
}

/// One picture on the wall.
struct SaveCard: View {
    let brief: SaveBrief
    let account: LaptopAccount?
    let done: Bool
    @Environment(\.look) private var look

    var body: some View {
        if brief.kind == "note" {
            sticky
        } else {
            VStack(alignment: .leading, spacing: 6) {
                CoverView(brief: brief, account: account)
                    .overlay(alignment: .topTrailing) {
                        if done {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(look.palette.good)
                                .padding(6)
                        }
                    }
                Text(brief.title.isEmpty ? brief.source : brief.title)
                    .font(look.body.weight(.semibold))
                    .foregroundStyle(look.palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(caption)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var caption: String {
        if brief.status == "saving" || brief.status == "reading" { return "Reading it now" }
        var parts: [String] = []
        if !brief.topic.isEmpty { parts.append(brief.topic) }
        if brief.savedAt > 0 { parts.append(SaveTabs.ago(now: Date().timeIntervalSince1970, then: brief.savedAt)) }
        if parts.isEmpty && !brief.source.isEmpty { parts.append(brief.source) }
        return parts.joined(separator: " · ")
    }

    private var sticky: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(brief.title.isEmpty ? "Note" : brief.title)
                .font(look.body.weight(.semibold))
                .foregroundStyle(look.palette.ink)
                .lineLimit(3)
            if !brief.note.isEmpty {
                Text(brief.note)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink)
                    .lineLimit(5)
            }
            Text(SaveTabs.ago(now: Date().timeIntervalSince1970, then: brief.savedAt))
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.warn.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(look.palette.line, lineWidth: 1))
        .rotationEffect(.degrees(SaveTabs.tilt(brief.id)))
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The peek when you touch and hold a picture.
struct SavePreview: View {
    let brief: SaveBrief
    let account: LaptopAccount?
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if brief.kind != "note" {
                CoverView(brief: brief, account: account)
            }
            Text(brief.title.isEmpty ? brief.source : brief.title)
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
            if !brief.line.isEmpty {
                Text(brief.line)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            } else if !brief.note.isEmpty {
                Text(brief.note)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(look.palette.page)
    }
}
