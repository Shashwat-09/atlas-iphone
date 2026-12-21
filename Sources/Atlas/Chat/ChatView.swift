import SwiftUI
import AtlasKit
import AtlasUI

/// Chat with Atlas: talk or type. Reads router.chatConv / router.chatListen and clears them once used.
/// A page, not bubbles: the question is a heading and the answer is written under it.
struct ChatView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ctl = ChatController.shared
    @FocusState private var inputFocused: Bool

    // MARK: What the eyes show

    private var eyes: EyesState {
        if !model.online { return .off }
        switch ctl.phase {
        case .listening: return .listening
        case .transcribing: return .thinking
        case .idle: break
        }
        if let l = ctl.live { return l.text.isEmpty ? .thinking : .answering }
        if ctl.speaking { return .answering }
        if ctl.happy { return .happy }
        return .resting
    }

    private var eyesWord: String {
        if !model.online { return model.notice == .connecting ? "Connecting" : "Laptop away" }
        switch ctl.phase {
        case .listening: return "Listening"
        case .transcribing: return "Writing out your words"
        case .idle: break
        }
        if let l = ctl.live { return l.text.isEmpty ? "Thinking" : "Answering" }
        if ctl.speaking { return "Speaking" }
        return "Today"
    }

    // MARK: Body

    var body: some View {
        ZStack {
            look.palette.page.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                pageScroll
            }
        }
        .foregroundStyle(look.palette.ink)
        .safeAreaInset(edge: .bottom, spacing: 0) { composerArea }
        .sheet(isPresented: $ctl.historyOpen) {
            ChatHistorySheet(ctl: ctl)
        }
        .onAppear {
            // RootView keeps visited tabs alive (hidden), so this also runs when a pushed page closes over another tab.
            if router.tab == "chat" { ctl.appear(model: model) }
            handleRouter()
        }
        .onDisappear {
            // Stop the microphone, the recognizer and the voice.
            ctl.leave()
        }
        .onChange(of: router.tab) { _, tab in
            // A hidden tab never disappears: switching tabs is when the microphone and the voice must stop.
            if tab == "chat" { ctl.appear(model: model) } else { ctl.leave() }
        }
        .onChange(of: router.chatConv) { _, _ in handleRouter() }
        .onChange(of: router.chatListen) { _, _ in handleRouter() }
        .onChange(of: model.online) { _, on in
            if !on { ctl.linkLost() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { ctl.pauseListening() }
        }
    }

    private func handleRouter() {
        if let c = router.chatConv {
            router.chatConv = nil
            Task { await ctl.openConversation(c) }
        }
        if router.chatListen {
            router.chatListen = false
            Task { await ctl.startListening() }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        VStack(spacing: 4) {
            ZStack {
                ChatEyes(state: eyes, level: ctl.level, label: eyesWord)
                HStack {
                    Button {
                        ctl.historyOpen = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 20))
                            .foregroundStyle(look.palette.ink)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Past chats")
                    Spacer(minLength: 0)
                    Button {
                        ctl.toggleSpeak()
                    } label: {
                        Image(systemName: ctl.speakOn ? "speaker.wave.2.fill" : "speaker.slash")
                            .font(.system(size: 20))
                            .foregroundStyle(look.palette.ink)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(ctl.speakOn ? "Answers out loud, on" : "Answers out loud, off")
                }
            }
            Text(eyesWord)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // MARK: The page

    private var pageScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if ctl.moreEarlier {
                        PillButton("Show earlier", style: .outline) {
                            Task { await ctl.loadEarlier() }
                        }
                        .disabled(ctl.loadingEarlier || !model.online)
                    }
                    if ctl.turns.isEmpty {
                        emptyPage
                    }
                    ForEach(ctl.turns) { turn in
                        ChatTurnView(turn: turn) { text in
                            ctl.speakNow(text)
                        }
                        .id(turn.key)
                    }
                    if ctl.loadingConv {
                        SkeletonBlock(height: 18)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: ctl.turns.count) { _, _ in
                scrollToLast(proxy)
            }
        }
    }

    private func scrollToLast(_ proxy: ScrollViewProxy) {
        guard let last = ctl.turns.last else { return }
        if reduceMotion {
            proxy.scrollTo(last.key, anchor: .top)
        } else {
            withAnimation(Animation.easeInOut(duration: 0.3)) {
                proxy.scrollTo(last.key, anchor: .top)
            }
        }
    }

    private var emptyPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageTitle("Ask Atlas")
            Text("Talk or type. Your question becomes the heading and the answer is written under it.")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
        }
        .padding(.top, 24)
    }

    // MARK: Composer

    private var composerArea: some View {
        VStack(spacing: 6) {
            if model.notice == .off && ctl.usesChatGPT {
                ChatGPTPlanLine()
            } else if model.notice == .off {
                Text(ctl.offlineHint)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ctl.status != nil {
                StatusLine(message: $ctl.status, undoTitle: "Manage usage", onUndo: usageAction)
            }
            HStack(spacing: 8) {
                MicButton(mode: ctl.composer.mic,
                          onPress: { pressed() },
                          onRelease: { held, modeAtPress in released(held: held, modeAtPress: modeAtPress) },
                          onTap: { ctl.micAction() })
                TextField(ctl.phase == .listening ? "Listening" : "Write to Atlas", text: $ctl.input)
                    .font(look.body)
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit { ctl.sendTyped() }
                    .disabled(ctl.phase != .idle)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: max(look.radius, 14), style: .continuous))
                SendButton(mode: ctl.composer.send) { ctl.sendAction() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        // Room for the glass tab bar, which is smaller while the keyboard is up.
        .padding(.bottom, inputFocused ? 68 : 82)
        .background(look.palette.page)
    }

    /// The status line's button, only while it says that the ChatGPT limit is reached.
    private var usageAction: (() -> Void)? {
        guard let s = ctl.status, s == ctl.limitStatus else { return nil }
        return { ChatGPTAccount.shared.openUsage() }
    }

    /// A finger went down on the microphone.
    private func pressed() {
        if ctl.composer.mic == .talk {
            inputFocused = false
            Task { await ctl.startListening() }
        }
    }

    /// The finger came up. Holding for a moment and letting go sends; a tap starts or stops.
    private func released(held: Double, modeAtPress: Composer.Mic) {
        switch modeAtPress {
        case .talk:
            if held >= 0.45 && ctl.phase == .listening { ctl.stopListening() }
        case .stopListening:
            ctl.stopListening()
        case .busy, .offline:
            break
        }
    }
}
