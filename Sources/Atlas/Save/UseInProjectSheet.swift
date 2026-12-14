import SwiftUI
import AtlasKit
import AtlasUI

/// "Use in a project": pick one of the laptop's projects, edit the words, and send it as a Ship from phone job.
struct UseInProjectSheet: View {
    let title: String
    let link: String
    let summary: String
    let onSent: (String) -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss

    @State private var projects: [String] = []
    @State private var project = ""
    @State private var prompt = ""
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SectionLabel("Project")
                    if loading {
                        SkeletonBlock(height: 18)
                    } else if projects.isEmpty {
                        Text("No projects are set up yet. On the laptop, open Settings and turn on Ship from phone for a project.")
                            .font(look.body)
                            .foregroundStyle(look.palette.ink2)
                    } else {
                        Picker("Project", selection: $project) {
                            ForEach(projects, id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(look.palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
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
                    PillButton(sending ? "Sending…" : "Send") { send() }
                        .disabled(sending || loading || project.isEmpty || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.online)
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
        .task {
            if prompt.isEmpty { prompt = UseInProject.defaultPrompt(title: title, link: link) }
            await loadProjects()
        }
    }

    private func loadProjects() async {
        guard let account = model.account else {
            loading = false
            error = "Can't reach your laptop."
            return
        }
        do {
            projects = try await UseInProject.projects(account: account)
            if project.isEmpty { project = projects.first ?? "" }
        } catch {
            self.error = SaveTabs.error(error)
        }
        loading = false
    }

    private func send() {
        guard let account = model.account, !project.isEmpty else { return }
        let chosen = project
        let text = UseInProject.jobText(prompt: prompt, title: title, link: link, summary: summary)
        sending = true
        error = nil
        Task {
            do {
                try await UseInProject.send(account: account, project: chosen, text: text)
                Haptics.tick()
                onSent("Sent to \(chosen). You'll see it in Agents.")
                dismiss()
            } catch {
                self.error = SaveTabs.error(error)
            }
            sending = false
        }
    }
}
