import SwiftUI
import AtlasKit
import AtlasUI

/// Brain: what Atlas has learned, by group, with search.
struct BrainView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    @State private var groups: [BrainGroup] = []
    @State private var found: [BrainItem] = []
    @State private var query = ""
    @State private var loaded = false
    @State private var failed = false
    @State private var openGroup: BrainGroup?

    var body: some View {
        ZStack {
            page
            if let g = openGroup {
                BrainItemsPage(group: g, onClose: { openGroup = nil })
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
    }

    private var page: some View {
        AtlasPage(eyes: model.online ? .resting : .off) {
            PageTitle("Brain")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.palette.ink2).accessibilityHidden(true)
                TextField("Search what Atlas knows", text: $query)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            content
        }
        .refreshable { await load() }
        .task(id: "\(query)|\(model.online)") {
            if !query.isEmpty {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            await load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if !query.isEmpty {
            if found.isEmpty {
                EmptyState(loaded ? "Nothing matches that." : "Searching")
            } else {
                ForEach(Array(found.enumerated()), id: \.offset) { pair in
                    AtlasRow(pair.element.text, detail: pair.element.sub)
                }
            }
        } else if failed && !loaded {
            VStack(spacing: 12) {
                EmptyState(model.online ? "That didn't load." : "Can't reach your laptop, so there is nothing to show yet.", eyes: .off)
                PillButton("Try Again", style: .secondary) { Task { await load() } }
            }
        } else if !loaded {
            VStack(spacing: 10) {
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
            }
        } else if groups.isEmpty {
            EmptyState("Atlas hasn't learned anything yet.")
        } else {
            ForEach(groups, id: \.id) { g in
                Button {
                    openGroup = g
                } label: {
                    AtlasRow(g.name) {
                        HStack(spacing: 6) {
                            Text("\(g.count)")
                            Image(systemName: "chevron.right")
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            PillButton("See the map", style: .secondary) {
                router.openWeb("brain")
            }
            .disabled(!model.online)
        }
    }

    private func load() async {
        guard let link = try? model.requireLink() else {
            failed = true
            return
        }
        do {
            if query.isEmpty {
                groups = try await AtlasAPI.brain(link)
            } else {
                found = try await AtlasAPI.brainSearch(link, q: query)
            }
            loaded = true
            failed = false
        } catch {
            if !loaded { failed = true }
        }
    }
}

/// The things in one group.
struct BrainItemsPage: View {
    let group: BrainGroup
    let onClose: () -> Void
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @State private var items: [BrainItem] = []
    @State private var loaded = false
    @State private var failed = false

    var body: some View {
        AtlasPage {
            Button(action: onClose) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Brain")
                }
                .font(look.body)
                .foregroundStyle(look.palette.accent)
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PageTitle(group.name)
            if failed && !loaded {
                EmptyState("Can't reach your laptop.", eyes: .off)
            } else if !loaded {
                SkeletonBlock(height: 44)
            } else if items.isEmpty {
                EmptyState("Nothing here yet.")
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    AtlasRow(pair.element.text, detail: pair.element.sub)
                }
            }
        }
        .background(look.palette.page.ignoresSafeArea())
        .task(id: model.online) {
            guard let link = try? model.requireLink() else {
                failed = true
                return
            }
            do {
                items = try await AtlasAPI.brainItems(link, group: group.id)
                loaded = true
                failed = false
            } catch {
                if !loaded { failed = true }
            }
        }
    }
}
