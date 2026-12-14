import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// The laptop's screen full screen; control = true starts in touch-control mode.
struct ScreenView: View {
    let control: Bool
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase

    @State private var stream: ScreenStream?
    @State private var controlOn = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var viewSize: CGSize = .zero
    @State private var showBars = true
    @State private var keyboard = false
    @State private var typed = ""
    @State private var message: String?
    @State private var scrollAcc: CGFloat = 0
    @State private var dragActive = false
    /// Closed because the app went to the background: open again when it comes back.
    @State private var paused = false
    @FocusState private var typingFocus: Bool

    private var phase: ScreenPhase { return stream?.phase ?? .connecting }

    /// Taps and keys reach the laptop only when the owner allowed it there and it is not locked.
    private var canInput: Bool {
        guard let s = stream else { return false }
        return controlOn && s.allowInput && !s.locked
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                ZStack {
                    if let img = stream?.frame {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(zoom)
                            .offset(pan)
                            .accessibilityLabel("Your laptop's screen")
                    }
                    ScreenTouchLayer(
                        onTap: { p in tapped(p) },
                        onDoubleTap: { p in doubleTapped(p) },
                        onLongPress: { p in longPressed(p) },
                        onDragStart: { p in dragStarted(p) },
                        onDragMove: { p in dragMoved(p) },
                        onDragEnd: { p in dragEnded(p) },
                        onOneFingerMove: { d in movePicture(d) },
                        onTwoFingerMove: { d, pinching in twoFingers(d, pinching) },
                        onPinch: { c, s in pinched(c, s) },
                        control: controlOn
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .onAppear { viewSize = geo.size }
                .onChange(of: geo.size) { _, new in
                    viewSize = new
                    pan = clampedPan(pan, zoom: zoom)
                }
            }
            .ignoresSafeArea()

            centreNote

            VStack(spacing: 0) {
                if showBars { topBar }
                Spacer(minLength: 0)
                if controlOn && keyboard { keyboardBar }
                StatusLine(message: $message)
                    .padding(.horizontal, 16)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onAppear {
            controlOn = control
            UIApplication.shared.isIdleTimerDisabled = true
            startStream()
        }
        .onDisappear {
            // The socket closes and the screen may sleep again as soon as this page goes away.
            stream?.close()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, now in
            if now == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                if paused {
                    paused = false
                    stream?.open()
                }
            } else if now == .background {
                paused = stream != nil
                stream?.close()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        .onChange(of: stream?.errorStamp) { _, _ in
            if let e = stream?.lastError { message = e }
        }
        .onChange(of: controlOn) { _, on in
            if !on { keyboard = false }
            if on { noteIfBlocked() }
        }
    }

    // MARK: Start and stop

    private func startStream() {
        guard let account = model.account else { return }
        let s = ScreenStream(account: account)
        stream = s
        s.open()
    }

    private func closeScreen() {
        stream?.close()
        UIApplication.shared.isIdleTimerDisabled = false
        router.back()
    }

    // MARK: What is in the middle

    @ViewBuilder
    private var centreNote: some View {
        if model.account == nil {
            note("Sign in to see your laptop.")
        } else if case .stopped(let reason) = phase {
            note(reason)
        } else if case .failed(let text) = phase {
            VStack(spacing: 12) {
                Text(text)
                    .font(look.body)
                    .foregroundStyle(Color.white)
                PillButton("Try Again", style: .secondary) {
                    stream?.open()
                }
            }
        } else if stream?.locked == true && stream?.frame == nil {
            note("Your laptop is locked.")
        } else if stream?.frame == nil {
            note("Connecting")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(look.body)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(24)
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                closeScreen()
            } label: {
                Image(systemName: "xmark")
                    .font(look.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Close")

            modeButton("Watch", on: !controlOn) { controlOn = false }
            modeButton("Control", on: controlOn) { controlOn = true }

            Spacer(minLength: 0)

            if let s = stream, s.monitors.count > 1 {
                Menu {
                    ForEach(s.monitors) { m in
                        Button(m.label.isEmpty ? "Screen \(m.index + 1)" : m.label) {
                            s.selectMonitor(m.index)
                            zoom = 1
                            pan = .zero
                        }
                    }
                } label: {
                    Image(systemName: "display.2")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Choose a screen")
            }
            if controlOn {
                Button {
                    keyboard.toggle()
                    typingFocus = keyboard
                } label: {
                    Image(systemName: "keyboard")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Keyboard")
            }
        }
        .foregroundStyle(look.palette.ink)
        .padding(.horizontal, 8)
        .background(look.palette.surface)
    }

    private func modeButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(look.body.weight(.semibold))
                .foregroundStyle(on ? look.palette.onAccent : look.palette.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(on ? look.palette.accent : look.palette.surface2))
        }
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private var keyboardBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(ScreenKeys.keys.enumerated()), id: \.offset) { pair in
                        Button(pair.element.label) {
                            sendKey(pair.element.name)
                        }
                        .font(look.caption.weight(.semibold))
                        .foregroundStyle(look.palette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(look.palette.surface2))
                    }
                }
                .padding(.horizontal, 8)
            }
            HStack(spacing: 8) {
                TextField("Type to send", text: $typed)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .focused($typingFocus)
                    .submitLabel(.send)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { sendTyped() }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
                PillButton("Send") { sendTyped() }
                    .disabled(typed.isEmpty)
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 8)
        .background(look.palette.surface)
    }

    private func sendTyped() {
        guard canInput, !typed.isEmpty else {
            noteIfBlocked()
            return
        }
        stream?.text(typed)
        typed = ""
    }

    private func sendKey(_ name: String) {
        guard canInput else {
            noteIfBlocked()
            return
        }
        stream?.key(name)
    }

    // MARK: Touch

    private func picturePoint(_ p: CGPoint, clamped: Bool) -> CGPoint? {
        let size = stream?.frameSize ?? CGSize.zero
        return ScreenFit.toPicture(p, view: viewSize, picture: size, zoom: zoom, pan: pan, clamped: clamped)
    }

    private func noteIfBlocked() {
        // Before the stream's hello, allowInput and locked are not known yet: say nothing.
        guard controlOn, let s = stream, s.phase == .live else { return }
        if s.locked {
            message = "Your laptop is locked."
        } else if !s.allowInput {
            message = "Touch control is off on the laptop."
        }
    }

    private func tapped(_ p: CGPoint) {
        if !controlOn {
            showBars.toggle()
            return
        }
        guard canInput else {
            noteIfBlocked()
            return
        }
        if let q = picturePoint(p, clamped: false) { stream?.tap(q) }
    }

    private func doubleTapped(_ p: CGPoint) {
        if !controlOn {
            zoom = 1
            pan = .zero
            return
        }
        guard canInput else {
            noteIfBlocked()
            return
        }
        if let q = picturePoint(p, clamped: false) { stream?.doubleTap(q) }
    }

    private func longPressed(_ p: CGPoint) {
        guard controlOn else { return }
        guard canInput else {
            noteIfBlocked()
            return
        }
        if let q = picturePoint(p, clamped: false) { stream?.longPress(q) }
    }

    private func dragStarted(_ p: CGPoint) {
        guard canInput, let q = picturePoint(p, clamped: false) else {
            dragActive = false
            noteIfBlocked()
            return
        }
        dragActive = true
        stream?.dragStart(q)
    }

    private func dragMoved(_ p: CGPoint) {
        guard dragActive, canInput, let q = picturePoint(p, clamped: true) else { return }
        stream?.dragMove(q)
    }

    private func dragEnded(_ p: CGPoint) {
        guard dragActive else { return }
        dragActive = false
        if let q = picturePoint(p, clamped: true) { stream?.dragEnd(q) }
    }

    private func movePicture(_ d: CGSize) {
        pan = clampedPan(CGSize(width: pan.width + d.width, height: pan.height + d.height), zoom: zoom)
    }

    private func twoFingers(_ d: CGSize, _ pinching: Bool) {
        if pinching || !controlOn {
            movePicture(d)
            return
        }
        guard canInput else {
            noteIfBlocked()
            return
        }
        // Fingers move the page, as on the web phone page: fingers down = wheel up (+), fingers up = wheel down (-).
        scrollAcc += d.height
        let notches = Int(scrollAcc / ScreenFit.pointsPerNotch)
        if notches != 0 {
            scrollAcc -= CGFloat(notches) * ScreenFit.pointsPerNotch
            stream?.scroll(dx: 0, dy: Double(notches))
        }
    }

    /// Zoom about the fingers, so the spot under them stays under them.
    private func pinched(_ centroid: CGPoint, _ scale: CGFloat) {
        let z0 = zoom
        let z1 = ScreenFit.clampZoom(z0 * scale)
        let cx = viewSize.width / 2
        let cy = viewSize.height / 2
        let qx = (centroid.x - cx - pan.width) / z0
        let qy = (centroid.y - cy - pan.height) / z0
        let next = CGSize(width: centroid.x - cx - qx * z1, height: centroid.y - cy - qy * z1)
        zoom = z1
        pan = clampedPan(next, zoom: z1)
    }

    private func clampedPan(_ p: CGSize, zoom z: CGFloat) -> CGSize {
        return CGSize(width: ScreenFit.clampPan(p.width, viewSize: viewSize.width, zoom: z),
                      height: ScreenFit.clampPan(p.height, viewSize: viewSize.height, zoom: z))
    }
}
