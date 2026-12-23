import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// Pair with the laptop and sign in through the laptop's own page (WKWebView).
/// Step 1 pairs (so reminders work), step 2 opens the laptop's sign-in page in a sheet.
struct ConnectView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    /// A line shown above the sign-in button, like "Signed out on the laptop. Sign in again."
    var note: String? = nil

    private enum Step { case pair, signIn }
    private enum Phase: Equatable {
        case idle
        case checking
        case waiting(String)   // the 6-digit code shown on this phone
        case unreachable
    }

    @State private var step: Step = .pair
    @State private var base: URL?
    @State private var phase: Phase = .idle
    @State private var showSheet = false
    @State private var lastToken: String?
    @State private var pendingToken: String?
    @State private var rejectedToken: String?
    @State private var localNote: String?
    @State private var started = false
    @State private var askDeleteTalks = false

    var body: some View {
        AtlasPage(eyes: eyesState, bottomInset: 24) {
            switch step {
            case .pair:
                PairStepView(onPaired: { url in
                    base = url
                    step = .signIn
                    showSheet = true
                }, initialAddress: base?.host ?? "")
            case .signIn:
                signInStep
            }
            keptTalks
        }
        .confirmationDialog("Delete the talks that were not sent? They are gone for good.", isPresented: $askDeleteTalks,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { TalkKeeper.shared.clear() }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            if started { return }
            started = true
            if let p = SharedStore.loadPairing() {
                base = p.base
                step = .signIn
                showSheet = true
            }
        }
        .sheet(isPresented: $showSheet) {
            if let base = base {
                SignInSheet(base: base, onToken: { handleToken($0) }, onClose: { showSheet = false })
            }
        }
        .task(id: pendingToken) {
            guard let token = pendingToken else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                await runCheck(token: token)
                if pendingToken == nil { return }
            }
        }
    }

    /// The laptop signed this phone out while talks were not sent: they wait for that same laptop.
    @ViewBuilder
    private var keptTalks: some View {
        let unsent = TalkKeeper.shared.unsent
        if unsent > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text(TalkWords.left(unsent: unsent))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Delete unsent talks") { askDeleteTalks = true }
                    .font(look.body)
                    .foregroundStyle(look.palette.bad)
                    .frame(minHeight: 44)
            }
            .padding(16)
            .talkCard(look)
        }
    }

    // MARK: Sign in step

    private var eyesState: EyesState {
        if step == .pair { return .resting }
        switch phase {
        case .idle: return .resting
        case .checking, .waiting: return .thinking
        case .unreachable: return .off
        }
    }

    private var signInStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle("Sign in to your laptop once")
            Text(statusLine)
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if case .waiting(let code) = phase, !code.isEmpty {
                Text(code)
                    .font(look.title)
                    .foregroundStyle(look.palette.ink)
                    .accessibilityLabel("Code " + code.map { String($0) }.joined(separator: " "))
                Text("Pick this code on your laptop.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            actions
            if phase == .idle || phase == .unreachable {
                Button("Pair with a different laptop") { step = .pair }
                    .font(look.caption)
                    .foregroundStyle(look.palette.accent)
                    .frame(minHeight: 44)
            }
        }
    }

    private var statusLine: String {
        switch phase {
        case .idle:
            return localNote ?? note ?? "Atlas opens your laptop's own sign-in page. After this, the app keeps you signed in."
        case .checking: return "Checking with your laptop."
        case .waiting: return "Waiting for OK on the laptop"
        case .unreachable: return "Can't reach the laptop"
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch phase {
        case .idle:
            PillButton("Sign in", style: .primary) { showSheet = true }
        case .checking:
            EmptyView()
        case .waiting:
            PillButton("Open the sign-in page", style: .outline) { showSheet = true }
        case .unreachable:
            VStack(alignment: .leading, spacing: 12) {
                PillButton("Try again", style: .primary) { tryAgain() }
                PillButton("Open Atlas Web", style: .outline) { openWeb() }
            }
        }
    }

    // MARK: Logic

    private func handleToken(_ token: String) {
        if token == rejectedToken || token == pendingToken { return }
        if phase == .checking { return }
        phase = .checking
        lastToken = token
        Task { await runCheck(token: token) }
    }

    private func tryAgain() {
        if let t = lastToken {
            phase = .checking
            Task { await runCheck(token: t) }
        } else {
            phase = .idle
            showSheet = true
        }
    }

    private func openWeb() {
        if let b = base { UIApplication.shared.open(b) }
    }

    @MainActor
    private func runCheck(token: String) async {
        guard let base = base else { return }
        let account = LaptopAccount(base: base, token: token)
        let result = await SessionAPI.check(account)
        switch result {
        case .approved:
            showSheet = false
            pendingToken = nil
            phase = .idle
            model.start(account: account)
            SystemHooks.signedIn(model: model)
            model.setVisible(true)
        case .pending(let code):
            showSheet = false
            phase = .waiting(code)
            pendingToken = token
        case .none:
            let wasWaiting = pendingToken != nil
            rejectedToken = token
            pendingToken = nil
            phase = .idle
            if wasWaiting { localNote = "That sign-in ran out. Sign in again." }
        case .unreachable:
            showSheet = false
            phase = .unreachable
            lastToken = token
        }
    }
}
