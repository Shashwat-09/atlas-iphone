import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// A themed text field.
struct AtlasField: View {
    @Environment(\.look) private var look
    let title: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default

    var body: some View {
        TextField(title, text: $text)
            .font(look.body)
            .foregroundStyle(look.palette.ink)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .stroke(look.palette.line, lineWidth: 1)
            )
            .accessibilityLabel(title)
    }
}

/// Pair with the laptop for reminders: its address (scanned or pasted) and the 8-digit code it shows.
/// Used first-run in ConnectView and again from Settings ("Pair again").
struct PairStepView: View {
    @Environment(\.look) private var look
    /// Called with the laptop's address once the laptop accepted the pairing.
    let onPaired: (URL) -> Void
    var initialAddress: String = ""

    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var note: String?
    @State private var scanning = false
    @State private var scanError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle("Pair with your laptop")
            Text("On your laptop, open Atlas Settings, then Phone, and press Pair a phone app. Scan the code there, or paste the link, then type the 8 digits.")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                PillButton("Scan the code", style: .primary) { scanning = true }
                PillButton("Paste the link", style: .outline) { pasteLink() }
            }

            AtlasField(title: "Laptop address", text: $address, keyboard: .URL)
            AtlasField(title: "Pairing code", text: $code, keyboard: .numberPad)

            if let note = note {
                Text(note).font(look.caption).foregroundStyle(look.palette.ink2)
            }
            if let error = error {
                Text(error).font(look.caption).foregroundStyle(look.palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }

            PillButton(busy ? "Pairing" : "Pair", style: .primary) { pair() }
                .disabled(busy)
        }
        .onAppear {
            if address.isEmpty { address = initialAddress }
        }
        .fullScreenCover(isPresented: $scanning) { scannerCover }
    }

    private var scannerCover: some View {
        ZStack(alignment: .bottom) {
            QRScanner(
                onCode: { text in
                    if let base = PairInput.baseURL(from: text) {
                        address = base.absoluteString
                        error = nil
                        note = "Now type the 8 digits from the laptop."
                        scanError = nil
                        scanning = false
                        return true
                    }
                    scanError = "That code is not your laptop's Atlas link."
                    return false
                },
                onUnavailable: {
                    scanning = false
                    error = "Atlas needs the camera to scan the code. You can paste the link instead."
                }
            )
            .ignoresSafeArea()
            VStack(spacing: 12) {
                Text(scanError ?? "Point the camera at the code on your laptop.")
                    .font(look.body)
                    .foregroundStyle(look.palette.onAccent)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(look.palette.accent, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                PillButton("Cancel", style: .secondary) { scanning = false }
            }
            .padding(.bottom, 40)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func pasteLink() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            error = "Nothing copied yet. Copy the link on your laptop, or scan the code."
            return
        }
        if let base = PairInput.baseURL(from: text) {
            address = base.absoluteString
            error = nil
            note = "Now type the 8 digits from the laptop."
        } else {
            error = "That is not your laptop's Atlas link."
        }
    }

    private func pair() {
        guard let base = PairInput.baseURL(from: address) else {
            error = "Type your laptop's address, like your-laptop.your-tailnet.ts.net."
            return
        }
        guard let digits = PairInput.code(from: code) else {
            error = "The code is the 8 digits shown on your laptop."
            return
        }
        busy = true
        error = nil
        note = nil
        Task {
            do {
                let result = try await PairingAPI(base: base).pair(code: digits, model: UIDevice.current.model)
                SharedStore.savePairing(base: base, key: result.key)
                busy = false
                Haptics.success()
                onPaired(base)
            } catch {
                busy = false
                Haptics.error()
                if let e = error as? AtlasError, case .laptop(let message) = e {
                    self.error = message
                } else {
                    self.error = "Can't reach the laptop. Check that it is on, Atlas is running and its phone link is on."
                }
            }
        }
    }
}
