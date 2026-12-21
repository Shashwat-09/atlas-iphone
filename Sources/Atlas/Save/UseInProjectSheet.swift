import SwiftUI
import AtlasKit
import AtlasUI

/// "Use in a project": pick one of the laptop's projects, edit the words, and send it as a Ship from phone job. With
/// the laptop off it waits on the phone (ProjectOutbox) and is sent by itself later.
struct UseInProjectSheet: View {
    let saveId: Int
    let title: String
    let link: String
    let summary: String
    let onSent: (String) -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss

    @State private var projects: [LaptopProject] = []
    @State private var project: LaptopProject?
    @State private var prompt = ""
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SectionLabel("Project")
                    projectBlock
                    SectionLabel("What should Claude do?")
                    TextEditor(text: $prompt)
                        .font(look.body)
                        .foregroundStyle(look.palette.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .padding(8)
                        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    if let e = error {
                        Text(e)
                            .font(look.caption)
                            .foregroundStyle(look.needsYou)
                    }
                    if !model.online {
                        Text("Will be sent when your laptop is on.")
                            .font(look.caption)
                            .foregroundStyle(look.palette.ink2)
                    }
                    PillButton(sending ? "Sending…" : "Send") { send() }
                        .disabled(sending || project == nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(20)
            }
            .background(look.palette.page.ignoresSafeArea())
            .navigationTitle("Use in a project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .foregroundStyle(look.palette.ink)
        .onAppear {
            if prompt.isEmpty { prompt = UseInProject.defaultPrompt(title: title, link: link) }
        }
        .task(id: model.online) {
            await loadProjects()
        }
    }

    // MARK: Picking the project

    @ViewBuilder
    private var projectBlock: some View {
        if projects.isEmpty {
            if loading {
                SkeletonBlock(height: 18)
            } else {
                Text(model.online ? "No projects found on the laptop yet."
                     : "The list of projects isn't on this phone yet. It comes when your laptop is on.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if projects.count > UseInProject.searchAbove {
            NavigationLink {
                ProjectListPage(projects: projects, selection: $project)
            } label: {
                HStack(spacing: 12) {
                    if let p = project {
                        ProjectLabel(project: p)
                    } else {
                        Text("Choose a project")
                            .font(look.body)
                            .foregroundStyle(look.palette.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "chevron.right")
                        .foregroundStyle(look.palette.ink2)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            VStack(spacing: 0) {
                ForEach(projects) { p in
                    ProjectRow(project: p, chosen: p == project) { project = p }
                }
            }
        }
    }

    private func loadProjects() async {
        if projects.isEmpty, let saved = model.cached("projects") { show(UseInProject.projects(json: saved)) }
        guard model.online, let account = model.account else {
            loading = false
            return
        }
        loading = true
        do {
            let raw = try await UseInProject.projectsRaw(account: account)
            model.remember("projects", raw)
            show(UseInProject.projects(json: raw))
        } catch {
            if Task.isCancelled { return }
            if projects.isEmpty { self.error = SaveTabs.error(error) }
        }
        loading = false
    }

    /// A short list starts on its first project, as before. A long one asks, so nothing goes to the wrong project.
    private func show(_ list: [LaptopProject]) {
        projects = list
        if let p = project, !list.contains(p) { project = nil }
        if project == nil && list.count <= UseInProject.searchAbove { project = list.first }
    }

    // MARK: Sending

    private func send() {
        guard let chosen = project, !sending else { return }
        let request = ProjectRequest(
            saveId: saveId, title: title, project: chosen.name, hint: chosen.hint,
            text: UseInProject.jobText(prompt: prompt, title: title, link: link, summary: summary))
        sending = true
        error = nil
        Task {
            switch await ProjectOutbox.shared.send(request, model: model) {
            case .sent(let words):
                Haptics.tick()
                onSent(ProjectWords.sent(to: chosen.name, laptopSaid: words))
                dismiss()
            case .later:
                // The waiting line on the save says when it goes.
                Haptics.tick()
                dismiss()
            case .refused(let why):
                // Still here to be changed and sent again, so it does not stay on the list as well.
                ProjectOutbox.shared.remove(request.id)
                error = why
            }
            sending = false
        }
    }
}

/// The name, and the hint under it that tells two projects with the same name apart.
private struct ProjectLabel: View {
    let project: LaptopProject
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(project.name)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
            if !project.hint.isEmpty {
                Text(project.hint)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProjectRow: View {
    let project: LaptopProject
    let chosen: Bool
    let onPick: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 12) {
                ProjectLabel(project: project)
                Image(systemName: "checkmark")
                    .foregroundStyle(look.palette.accent)
                    .opacity(chosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

/// Every project, with a search box.
private struct ProjectListPage: View {
    let projects: [LaptopProject]
    @Binding var selection: LaptopProject?

    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var found: [LaptopProject] { return UseInProject.matching(projects, query) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(found) { p in
                    ProjectRow(project: p, chosen: p == selection) {
                        selection = p
                        dismiss()
                    }
                }
                if found.isEmpty {
                    Text("Nothing matches that.")
                        .font(look.body)
                        .foregroundStyle(look.palette.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
        }
        .background(look.palette.page.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Projects")
        .navigationBarTitleDisplayMode(.inline)
    }
}
