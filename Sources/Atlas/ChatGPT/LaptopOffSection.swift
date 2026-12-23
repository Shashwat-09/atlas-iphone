import SwiftUI
import SafariServices
import UIKit
import AtlasKit
import AtlasUI

/// Settings, "When the laptop is off": who answers typed questions, and the ChatGPT sign-in.
struct LaptopOffSection: View {
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase
    @State private var account = ChatGPTAccount.shared
    @State private var answers = OfflineAnswers.shared
    @State private var pickingModel = false
    @State private var wasInBackground = false

    private var standing: ChatGPTStanding { return account.standing }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel("When the laptop is off")
            if standing.canAnswer && !standing.welcomed { welcome }
            ForEach(OfflineChoice.allCases) { c in
                choiceRow(c)
            }
            chatGPT
            StatusLine(message: $account.status)
        }
        .sheet(item: $account.page, onDismiss: { account.pageClosed() }) { page in
            ChatGPTSignInPage(url: page.url) { account.cancelSignIn() }
                .ignoresSafeArea()
                // A slip of the finger must not throw the sign-in away; the page has its own Cancel.
                .interactiveDismissDisabled()
        }
        .task { await account.appear() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasInBackground = true }
            if phase == .active && wasInBackground {
                wasInBackground = false
                account.backInFront()
            }
        }
    }

    // MARK: Who answers

    private func choiceRow(_ c: OfflineChoice) -> some View {
        let on = answers.shownChoice == c
        return Button {
            Haptics.tick()
            answers.choose(c)
        } label: {
            AtlasRow(c.title, detail: detail(c)) {
                if on { Image(systemName: "checkmark") }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func detail(_ c: OfflineChoice) -> String {
        switch c {
        case .chatgpt:
            if standing.signInAgain { return "Sign in again to use it" }
            if !standing.signedIn { return "Not signed in" }
            if !standing.planAllowed { return "Your ChatGPT plan isn't allowed yet" }
            if let e = standing.email { return "Signed in as " + e }
            return "Signed in"
        case .claude:
            return answers.claudeReady ? "With the key from your laptop and its daily limit"
                : "No key on this phone. Your laptop sends it."
        case .saved:
            return "Questions wait for your laptop"
        }
    }

    // MARK: ChatGPT

    @ViewBuilder
    private var chatGPT: some View {
        if standing.canAnswer {
            modelPicker
            Button { account.openUsage() } label: {
                AtlasRow("Manage usage", detail: "In ChatGPT's settings") { Image(systemName: "arrow.up.right") }
            }
            .buttonStyle(.plain)
            signOutRow
        } else if standing.signedIn {
            VStack(alignment: .leading, spacing: 10) {
                blockTitle("Your ChatGPT plan isn't allowed yet")
                words("You are signed in, but ChatGPT didn't let Atlas use your plan. Allow it on ChatGPT's page.")
                bigButton("Try again") { account.signIn() }
            }
            .padding(.vertical, 12)
            signOutRow
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if standing.signInAgain {
                    blockTitle("Sign in again")
                    words("ChatGPT ended the sign-in on this phone.")
                } else {
                    words("Your ChatGPT plan can answer while the laptop is off. It counts toward your ChatGPT usage.")
                }
                bigButton("Continue with ChatGPT") { account.signIn() }
                if standing.knownBefore { anotherAccount }
            }
            .padding(.vertical, 12)
        }
    }

    private var anotherAccount: some View {
        Button { account.signIn(another: true) } label: {
            Text("Use another account")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(account.busy)
    }

    private func blockTitle(_ s: String) -> some View {
        Text(s)
            .font(look.heading)
            .foregroundStyle(look.palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func words(_ s: String) -> some View {
        Text(s)
            .font(look.caption)
            .foregroundStyle(look.palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bigButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(account.busy ? "One moment" : title)
                .font(look.body.weight(.semibold))
                .foregroundStyle(look.palette.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(look.palette.accent, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(account.busy)
        .opacity(account.busy ? 0.5 : 1)
    }

    private var signOutRow: some View {
        Button { account.signOut() } label: {
            AtlasRow(account.busy ? "One moment" : "Sign out of ChatGPT") {
                Image(systemName: "rectangle.portrait.and.arrow.right")
            }
        }
        .buttonStyle(.plain)
        .disabled(account.busy)
    }

    // MARK: The model

    @ViewBuilder
    private var modelPicker: some View {
        Button {
            Haptics.tick()
            pickingModel.toggle()
        } label: {
            AtlasRow("Model", detail: standing.model?.name ?? "Not loaded yet") {
                Image(systemName: pickingModel ? "chevron.up" : "chevron.down")
            }
        }
        .buttonStyle(.plain)
        .disabled(standing.models.isEmpty)
        .accessibilityHint(pickingModel ? "Closes the list" : "Shows the models")
        if pickingModel {
            ForEach(standing.models) { m in
                modelRow(m)
            }
        }
    }

    private func modelRow(_ m: ChatGPTModel) -> some View {
        let on = m.slug == standing.model?.slug
        return Button {
            Haptics.tick()
            account.choose(model: m.slug)
            pickingModel = false
        } label: {
            AtlasRow(m.name) {
                if on { Image(systemName: "checkmark") }
            }
            .padding(.leading, 16)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The first time

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            blockTitle("You're using your ChatGPT plan")
            words("The questions Atlas sends to ChatGPT while your laptop is off use your plan. "
                + "You can see and limit that in ChatGPT's settings, under Usage.")
            PillButton("Got it") { account.welcomeRead() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: max(look.radius, 14), style: .continuous))
        .padding(.vertical, 8)
    }
}

/// OpenAI's sign-in page in Safari's own view, inside the app: Safari itself would put Atlas to sleep, and the
/// listener with it. Atlas sees nothing of what is typed there.
struct ChatGPTSignInPage: UIViewControllerRepresentable {
    let url: URL
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        return Coordinator(onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        let page = SFSafariViewController(url: url, configuration: config)
        page.dismissButtonStyle = .cancel
        page.delegate = context.coordinator
        return page
    }

    func updateUIViewController(_ page: SFSafariViewController, context: Context) {
        context.coordinator.onCancel = onCancel
    }

    @MainActor
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        var onCancel: () -> Void

        init(onCancel: @escaping () -> Void) {
            self.onCancel = onCancel
        }

        // The protocol itself is not tied to the main actor; Safari's view calls it on the main thread.
        nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            MainActor.assumeIsolated { onCancel() }
        }
    }
}
