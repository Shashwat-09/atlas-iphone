import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// The app's own settings.
struct SettingsView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    @State private var ringLike = SharedStore.defaults.bool(forKey: "reminders.ringLikeAlarm")
    @State private var status: String?
    @State private var showPair = false
    @State private var confirmSignOut = false

    private let themes: [(id: String, name: String)] = [
        ("notebook", "Notebook"), ("halo", "Halo"), ("native", "Native"), ("quiet", "Quiet"),
    ]
    private let modes: [(id: String, name: String)] = [
        ("light", "Light"), ("dark", "Dark"), ("system", "Same as iPhone"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Settings") { router.back() }
            AtlasPage(bottomInset: 24) {
                laptopSection
                themeSection
                if #available(iOS 26, *) { remindersSection }
                otherSection
                StatusLine(message: $status)
            }
        }
        .background(look.palette.page.ignoresSafeArea())
        .sheet(isPresented: $showPair) {
            ScrollView {
                PairStepView(onPaired: { _ in
                    showPair = false
                    status = "Paired again."
                    SystemHooks.becameActive(model: model)
                }, initialAddress: model.account?.host ?? "")
                .padding(20)
            }
            .background(look.palette.page.ignoresSafeArea())
        }
        .confirmationDialog("Sign out of Atlas on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { signOut() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var laptopSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel("Laptop")
            AtlasRow("Laptop", detail: model.account?.host ?? "Not signed in")
            Button { showPair = true } label: { AtlasRow("Pair again", detail: "For reminders that ring offline") }
                .buttonStyle(.plain)
            Button { confirmSignOut = true } label: {
                AtlasRow("Sign out") { Image(systemName: "rectangle.portrait.and.arrow.right") }
            }
            .buttonStyle(.plain)
        }
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel("Theme")
            ForEach(themes, id: \.id) { t in
                Button { setLook(theme: t.id, mode: nil) } label: {
                    AtlasRow(t.name) {
                        if model.state.lookTheme == t.id { Image(systemName: "checkmark") }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.state.lookTheme == t.id ? .isSelected : [])
            }
            SectionLabel("Light or dark").padding(.top, 12)
            ForEach(modes, id: \.id) { m in
                Button { setLook(theme: nil, mode: m.id) } label: {
                    AtlasRow(m.name) {
                        if model.state.lookMode == m.id { Image(systemName: "checkmark") }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.state.lookMode == m.id ? .isSelected : [])
            }
        }
    }

    @available(iOS 26, *)
    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel("Reminders")
            AtlasRow("Ring like an alarm", detail: "Rings through silent mode, like the Clock app (iOS 26).") {
                Toggle("Ring like an alarm", isOn: $ringLike)
                    .labelsHidden()
                    .onChange(of: ringLike) { _, value in
                        SharedStore.defaults.set(value, forKey: "reminders.ringLikeAlarm")
                    }
            }
        }
    }

    private var otherSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel("Atlas")
            Button { openURLString(UIApplication.openSettingsURLString) } label: {
                AtlasRow("Notifications", detail: "Open this app's page in iPhone Settings")
            }
            .buttonStyle(.plain)
            Button { if let b = model.account?.base { UIApplication.shared.open(b) } } label: {
                AtlasRow("Open Atlas Web", detail: "In Safari")
            }
            .buttonStyle(.plain)
            Text("On a free Apple ID, plug in the iPhone and refresh Atlas once a week.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
                .padding(.top, 8)
            Text("Version " + versionText)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
    }

    private var versionText: String {
        let v = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1"
        let b = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
        return b.isEmpty ? v : v + " (" + b + ")"
    }

    private func openURLString(_ s: String) {
        if let u = URL(string: s) { UIApplication.shared.open(u) }
    }

    private func setLook(theme: String?, mode: String?) {
        Haptics.tick()
        Task {
            let ok = await model.setLook(theme: theme, mode: mode)
            if !ok { status = "Can't reach the laptop, so the look did not change." }
        }
    }

    private func signOut() {
        let account = model.account
        router.path = []
        router.tab = "home"
        ShellFlags.signedOutByUser = true
        model.stop(signedOut: true)
        SystemHooks.signedOut()
        if let a = account {
            Task {
                _ = await SessionAPI.signOut(a)
                await SessionCookie.clear(host: a.host)
            }
        }
    }
}
