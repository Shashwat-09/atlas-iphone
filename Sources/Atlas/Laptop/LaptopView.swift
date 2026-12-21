import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// Laptop: status, live view, Face ID unlock, controls.
struct LaptopView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase

    @State private var info: LaptopInfo?
    @State private var unlock: UnlockStatus?
    @State private var message: String?
    @State private var busy = false
    @State private var setupCode: String?
    @State private var stream: ScreenStream?
    @State private var watching = false
    @State private var pressed: Int?
    @State private var awayOverride: Bool?
    /// This phone's device key id (base64url), read from the Keychain on refresh, not on every redraw.
    @State private var keyId: String?

    private var online: Bool { return model.online }

    private var locked: Bool {
        return info?.locked ?? model.state.away?.locked ?? false
    }

    /// A key on this phone that the laptop still lists (as Android: once unlock.status is known it must list it).
    private var haveKey: Bool {
        guard let id = keyId else { return false }
        guard let u = unlock else { return true }
        return u.deviceKeys.contains(id)
    }

    private func readKey() {
        keyId = PhoneDeviceKey.load().map { DeviceKeyMath.base64url($0.credentialId) }
    }

    var body: some View {
        AtlasPage(eyes: online ? .resting : .off) {
            PageTitle("Your laptop")
            statusBlock
            StatusLine(message: $message)
            if online && locked { unlockBlock }
            SectionLabel("Live view")
            liveCard
            modeButtons
            SectionLabel("Controls")
            quickButtons
            if let m = model.state.media { nowPlaying(m) }
            SectionLabel("Away mode")
            awayCard
            // Face ID unlock is set up while the laptop is unlocked (the owner presses OK there).
            if online && !locked && unlock != nil && !haveKey {
                SectionLabel("Unlock from this phone")
                unlockBlock
            }
            if !model.state.shelf.isEmpty {
                SectionLabel("On your laptop's shelf")
                ForEach(model.state.shelf, id: \.id) { item in
                    AtlasRow(item.name)
                }
            }
        }
        .refreshable { await refresh() }
        .task {
            // Refresh every 30 s while this page is visible; the task ends when it goes away.
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .task {
            for await e in model.events() {
                if e.type.hasPrefix("unlock.") || e.type == "away.state" { await refresh() }
            }
        }
        .onDisappear { stopWatching() }
        .onChange(of: scenePhase) { _, now in
            // The live picture only runs while the app is in front.
            if now == .background { stopWatching() }
        }
    }

    // MARK: Status

    @ViewBuilder
    private var statusBlock: some View {
        if online {
            VStack(alignment: .leading, spacing: 4) {
                Text(LaptopWords.status(locked: locked))
                    .font(look.heading)
                    .foregroundStyle(look.palette.ink)
                if let b = LaptopWords.battery(percent: info?.batteryPercent, charging: info?.charging ?? false) {
                    Text(b).font(look.body).foregroundStyle(look.palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.notice == .connecting ? LinkWords.connecting : LaptopWords.offline(model.lastSeen))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                PillButton("Try Again", style: .secondary) {
                    model.link?.kick()
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        await refresh()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func refresh() async {
        readKey()
        guard let link = try? model.requireLink() else { return }
        if let i = try? await AtlasAPI.laptop(link) { info = i }
        if let u = try? await AtlasAPI.unlockStatus(link) { unlock = u }
    }

    // MARK: Face ID

    private var unlockBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let code = setupCode {
                Text(code)
                    .font(look.title)
                    .foregroundStyle(look.palette.ink)
                    .accessibilityLabel("Code " + code.replacingOccurrences(of: " ", with: ", "))
                Text("Check that the laptop shows \(code), then press OK there.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
            if locked && !haveKey {
                // Set-up needs OK on the laptop, which can't be pressed at the lock screen.
                Text("Set up Face ID unlock while your laptop is unlocked. You press OK on the laptop once.")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            } else if setupCode == nil {
                PillButton(haveKey ? "Unlock with Face ID" : "Set up Face ID unlock") {
                    runUnlock()
                }
                .disabled(busy)
                if !locked {
                    Text("After this, you can unlock the laptop from this phone when it's locked.")
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func runUnlock() {
        guard let link = try? model.requireLink() else {
            message = "Can't reach your laptop."
            return
        }
        busy = true
        let setup = !haveKey
        Task {
            let out: UnlockOutcome
            if setup {
                out = await LaptopUnlockFlow.setUp(link: link, deviceName: UIDevice.current.name) { code in
                    setupCode = code
                }
            } else {
                out = await LaptopUnlockFlow.unlock(link: link)
            }
            busy = false
            setupCode = nil
            if out.ok {
                Haptics.success()
            } else if !out.quiet {
                Haptics.error()
            }
            message = out.text
            await refresh()
        }
    }

    // MARK: Live view

    private var liveCard: some View {
        Color.black
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay {
                if watching, let img = stream?.frame {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    Text(!online ? "Your laptop is away." : (watching ? "Connecting" : "Paused. Press Watch to see the screen."))
                        .font(look.caption)
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                        .padding(12)
                }
            }
            .overlay(alignment: .topLeading) {
                if watching && stream?.frame != nil {
                    HStack(spacing: 4) {
                        Circle().fill(look.palette.bad).frame(width: 8, height: 8)
                        Text("Live").font(look.caption).foregroundStyle(Color.white)
                    }
                    .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .accessibilityLabel(watching ? "Live view of your laptop" : "Live view, paused")
    }

    private var modeButtons: some View {
        let labels = ["Watch", "Control", "Full screen"]
        let scales = ButtonGroupScale.of(count: labels.count, pressed: pressed)
        return HStack(spacing: 4) {
            ForEach(0..<labels.count, id: \.self) { i in
                Button {
                    modeTapped(i)
                } label: {
                    Text(i == 0 && watching ? "Pause" : labels[i])
                        .font(look.body.weight(.semibold))
                        .foregroundStyle(look.palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                }
                .buttonStyle(.plain)
                .scaleEffect(scales[i])
                .animation(Animation.spring(response: 0.3, dampingFraction: 0.6), value: pressed)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if pressed != i { pressed = i } }
                        .onEnded { _ in pressed = nil }
                )
                .disabled(!online)
            }
        }
    }

    private func modeTapped(_ i: Int) {
        switch i {
        case 0:
            if watching { stopWatching() } else { startWatching() }
        case 1:
            stopWatching()
            router.openScreen(control: true)
        default:
            stopWatching()
            router.openScreen(control: false)
        }
    }

    private func startWatching() {
        guard let account = model.account else { return }
        let s = ScreenStream(account: account)
        stream = s
        watching = true
        s.open(width: 720)
    }

    private func stopWatching() {
        stream?.close()
        stream = nil
        watching = false
    }

    // MARK: Quick buttons, media, away

    private var quickButtons: some View {
        let items: [(String, String, String)] = [
            ("Lock", "lock the screen", "Asked your laptop to lock."),
            ("Mute", "mute", "Muted."),
            ("Quieter", "volume down", "Turned it down."),
            ("Louder", "volume up", "Turned it up."),
            ("Next song", "next song", "Skipped to the next song."),
        ]
        let columns = [GridItem(.adaptive(minimum: 140), spacing: 8, alignment: .leading)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(items, id: \.0) { item in
                PillButton(item.0, style: .secondary) {
                    run(done: item.2) { link in try await AtlasAPI.command(link, text: item.1) }
                }
                .disabled(!online)
            }
        }
    }

    private func nowPlaying(_ m: Media) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Now playing")
            Text(LaptopWords.nowPlaying(title: m.title, artist: m.artist))
                .font(look.body)
                .foregroundStyle(look.palette.ink)
            HStack(spacing: 8) {
                PillButton("Previous", style: .secondary) {
                    run(done: nil) { link in try await AtlasAPI.media(link, action: "previous") }
                }
                PillButton(m.playing ? "Pause" : "Play", style: .secondary) {
                    run(done: nil) { link in try await AtlasAPI.media(link, action: "play_pause") }
                }
                PillButton("Next", style: .secondary) {
                    run(done: nil) { link in try await AtlasAPI.media(link, action: "next") }
                }
            }
            .disabled(!online)
        }
    }

    private var awayCard: some View {
        let on = awayOverride ?? model.state.away?.on ?? false
        return VStack(alignment: .leading, spacing: 8) {
            Text(on ? "Away mode is on" : "Away mode is off")
                .font(look.body)
                .foregroundStyle(look.palette.ink)
            Text("Away mode covers your laptop's screen while you are out, so nobody can use it.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
            PillButton(on ? "Turn off" : "Turn on", style: on ? .outline : .secondary) {
                setAway(!on)
            }
            .disabled(!online)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setAway(_ turnOn: Bool) {
        guard let link = try? model.requireLink() else { return }
        Task {
            do {
                let r: [String: Any]
                if turnOn { r = try await AtlasAPI.awayOn(link) } else { r = try await AtlasAPI.awayOff(link) }
                if JSON.bool(r["ok"]) == false {
                    message = LaptopWords.reply(r, fallback: "Away mode needs a PIN set on the laptop first.")
                } else {
                    awayOverride = turnOn
                    message = turnOn ? "Away mode is on." : "Away mode is off."
                }
            } catch {
                message = LaptopWords.error(error)
            }
        }
    }

    private func run(done: String?, _ work: @escaping (PhoneLink) async throws -> Void) {
        guard let link = try? model.requireLink() else {
            message = "Can't reach your laptop."
            return
        }
        Task {
            do {
                try await work(link)
                if let d = done { message = d }
            } catch {
                message = LaptopWords.error(error)
            }
        }
    }
}
