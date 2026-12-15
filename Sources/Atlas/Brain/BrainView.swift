import SwiftUI
import AtlasKit
import AtlasUI

/// Brain: what Atlas has learned, by group, with search.
struct BrainView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    @State private var groups: [BrainGroup] = []
    @State private var found: [BrainItem] = []
    @State private var query = ""
    @State private var loaded = false
    @State private var failed = false
    @State private var openGroup: BrainGroup?
    @State private var showImport = false
    @AppStorage("atlas.brain.view") private var mode = "list"

    var body: some View {
        ZStack {
            if mode == "map" && model.online { mapPage } else { page }
            if let g = openGroup {
                BrainItemsPage(group: g, onClose: { openGroup = nil })
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
            if showImport {
                BrainImportView(onClose: { showImport = false })
                    .transition(.move(edge: .trailing))
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showImport)
    }

    private var searchField: some View {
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
    }

    private var modeTabs: some View {
        IndexTabs(["List", "Map"], selection: Binding(
            get: { (mode == "map" && model.online) ? "Map" : "List" },
            set: { mode = ($0 == "Map") ? "map" : "list" }
        ))
    }

    /// The map fills the page, so it does not scroll.
    private var mapPage: some View {
        VStack(spacing: 12) {
            PageTitle("Brain")
            searchField
            modeTabs
            BrainMapView(query: query, onList: { mode = "list" }, onImport: { showImport = true })
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 96)
        .background(look.palette.page.ignoresSafeArea())
    }

    private var page: some View {
        AtlasPage(eyes: model.online ? .resting : .off) {
            PageTitle("Brain")
            searchField
            modeTabs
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
            if !model.online {
                EmptyState("Search needs your laptop.", eyes: .off)
            } else if found.isEmpty {
                EmptyState(loaded ? "Nothing matches that." : "Searching")
            } else {
                ForEach(Array(found.enumerated()), id: \.offset) { pair in
                    AtlasRow(pair.element.text, detail: pair.element.sub)
                }
            }
        } else if failed && !loaded {
            VStack(spacing: 12) {
                if model.online {
                    EmptyState("That didn't load.", eyes: .off)
                    PillButton("Try Again", style: .secondary) { Task { await load() } }
                } else {
                    EmptyState("Nothing saved on this phone yet. Brain shows here once the laptop has been on.", eyes: .off)
                }
            }
        } else if !loaded {
            VStack(spacing: 10) {
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
                SkeletonBlock(height: 44)
            }
        } else if groups.isEmpty {
            VStack(spacing: 12) {
                EmptyState("Atlas hasn't learned anything yet.")
                PillButton("Bring in your history", style: .secondary) { showImport = true }
                    .disabled(!model.online)
            }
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
            PillButton("Bring in your history", style: .secondary) {
                showImport = true
            }
            .disabled(!model.online)
        }
    }

    private func load() async {
        guard let link = try? model.requireLink() else {
            if query.isEmpty, let raw = model.cached("brain") {
                groups = JSON.dicts(raw["groups"]).compactMap { BrainGroup(json: $0) }
                loaded = true
                failed = false
            } else if !loaded {
                failed = true
            }
            return
        }
        do {
            if query.isEmpty {
                let raw = try await AtlasAPI.brainRaw(link)
                groups = JSON.dicts(raw["groups"]).compactMap { BrainGroup(json: $0) }
                model.remember("brain", raw)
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
                EmptyState("Nothing saved for this group yet. It shows here once the laptop has been on.", eyes: .off)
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
            let section = "brain.items.\(group.id)"
            guard let link = try? model.requireLink() else {
                if let raw = model.cached(section) {
                    items = JSON.dicts(raw["items"]).compactMap { BrainItem(json: $0) }
                    loaded = true
                    failed = false
                } else if !loaded {
                    failed = true
                }
                return
            }
            do {
                let raw = try await AtlasAPI.brainItemsRaw(link, group: group.id)
                items = JSON.dicts(raw["items"]).compactMap { BrainItem(json: $0) }
                model.remember(section, raw)
                loaded = true
                failed = false
            } catch {
                if !loaded { failed = true }
            }
        }
    }
}
