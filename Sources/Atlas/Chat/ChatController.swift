import SwiftUI
import Observation
import AtlasKit
import AtlasUI

/// Everything the Chat screen shows and does, kept in one place so the views only draw. One shared copy lives for the
/// whole app, so the page is still there when you come back from another tab. It listens for the laptop's answer
/// itself, so an answer that arrives while you are on another tab is not lost.
@MainActor @Observable
final class ChatController {
    static let shared = ChatController()

    enum Phase { case idle, listening, transcribing }

    static let offlineLine = "Needs your laptop. Chat works when it is on."
    static let micWhy = "Atlas uses the microphone only while you talk, to turn your voice into words."
    static let micRefused = "Atlas can't hear you without the microphone. You can still type."
    static let speakKey = "chat.speak"

    var turns: [Turn] = []
    var convId: String?
    var live: ChatLive?
    var phase: Phase = .idle
    var level: Double = 0
    var status: String?
    /// The status line that gets a "Manage usage" button (the ChatGPT limit is reached and nobody else could answer).
    var limitStatus: String?
    var input = ""
    var moreEarlier = false
    var loadingEarlier = false
    var loadingConv = false
    /// True for a moment after an answer is finished, so the eyes keep smiling before they rest.
    var happy = false
    var speaking = false
    var speakOn = true

    // History sheet
    var historyOpen = false
    var historyQuery = ""
    var history: [Conversation] = []
    var historyMore = false
    var historyLoading = false
    var historyError: String?

    @ObservationIgnored private weak var model: AtlasModel?
    private let voice = VoiceListener()
    private let speaker = AnswerSpeaker()
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var happyTask: Task<Void, Never>?
    @ObservationIgnored private var oldestId: Double?
    @ObservationIgnored private var spokenQuestion = false
    /// Words that were typed before the microphone was used: put back afterwards, never lost.
    @ObservationIgnored private var draft = ""
    @ObservationIgnored private var usingRecognizer = true
    @ObservationIgnored private var historyGen = 0
    /// True while the Chat tab is on screen. Answers are only read out loud then.
    @ObservationIgnored private var visible = false
    /// The answer being written by ChatGPT or Claude while the laptop is off, its turn's key, and who writes it.
    @ObservationIgnored private var offlineTask: Task<Void, Never>?
    @ObservationIgnored private var offlineKey: String?
    @ObservationIgnored private var offlineBy: OfflineBy?

    private init() {
        if let saved = UserDefaults.standard.object(forKey: ChatController.speakKey) as? Bool {
            speakOn = saved
        }
        voice.onPartial = { [weak self] text in
            MainActor.assumeIsolated { self?.heardPartial(text) }
        }
        voice.onLevel = { [weak self] value in
            MainActor.assumeIsolated { self?.heardLevel(value) }
        }
        voice.onDone = { [weak self] outcome in
            MainActor.assumeIsolated { self?.voiceDone(outcome) }
        }
        speaker.onSpeaking = { [weak self] on in
            MainActor.assumeIsolated { self?.speaking = on }
        }
    }

    var online: Bool { return model?.online ?? false }

    /// The laptop can't be reached but typed questions can be answered with ChatGPT or the Claude API.
    var answersOffline: Bool { return model != nil && !online && OfflineAnswers.shared.canAnswer }

    /// The next question goes to the owner's ChatGPT plan.
    var usesChatGPT: Bool { return answersOffline && OfflineAnswers.shared.order.first == .chatgpt }

    /// The line over the composer while the laptop can't be reached.
    var offlineHint: String {
        guard answersOffline, let by = OfflineAnswers.shared.order.first else { return ChatController.offlineLine }
        return by.composerLine
    }

    /// What the microphone (left) and Send (right) do right now.
    var composer: Composer {
        return Composer(listening: phase == .listening, transcribing: phase == .transcribing, answering: live != nil,
                        text: input, online: online, canSend: online || answersOffline)
    }

    // MARK: Appearing and leaving

    /// Called when the Chat page appears.
    func appear(model m: AtlasModel) {
        model = m
        visible = true
        if listenTask == nil {
            listenTask = Task { [weak self] in
                for await e in m.events() {
                    self?.onEvent(e)
                }
            }
        }
        if live != nil && !m.online { linkLost() }
        Task { await ChatGPTAccount.shared.appear() }
    }

    /// Leaving the page or the app: stop the microphone, stop the voice, release the recognizer and the synthesizer.
    func leave() {
        visible = false
        voice.cancel()
        if phase != .idle {
            phase = .idle
            restoreDraft()
        }
        level = 0
        speaker.release()
        speaking = false
    }

    /// The app went to the background: stop the microphone (the voice may carry on, it is meant to).
    func pauseListening() {
        if phase == .listening {
            voice.cancel()
            phase = .idle
            level = 0
            restoreDraft()
        }
    }

    func toggleSpeak() {
        speakOn.toggle()
        UserDefaults.standard.set(speakOn, forKey: ChatController.speakKey)
        if !speakOn { stopSpeaking() }
    }

    func stopSpeaking() {
        speaker.stop()
    }

    func speakNow(_ markdown: String) {
        if TalkMic.busy { status = TalkMic.chatLine }
        speaker.speak(MiniMarkdown.plainText(markdown, includeCode: false))
    }

    // MARK: Listening

    func startListening() async {
        guard let model = model, model.online else {
            status = ChatController.offlineLine
            return
        }
        if phase != .idle || live != nil { return }
        if TalkMic.busy {
            status = TalkMic.chatLine
            return
        }
        stopSpeaking()
        if VoiceListener.needsAsking() { status = ChatController.micWhy }
        let mic = await VoiceListener.requestMic()
        if !mic {
            status = ChatController.micRefused
            return
        }
        let speech = await VoiceListener.requestSpeech()
        // The state may have changed while the system asked.
        if phase != .idle || live != nil || !visible { return }
        do {
            usingRecognizer = speech
            // The microphone takes the audio session; a voice ending late must not switch it off.
            speaker.handOver()
            try voice.start(useRecognizer: speech)
        } catch {
            status = "Atlas can't use the microphone right now. You can type instead."
            return
        }
        draft = input
        input = ""
        phase = .listening
        Haptics.listenStart()
    }

    private func restoreDraft() {
        if !draft.isEmpty { input = draft }
        draft = ""
    }

    func stopListening() {
        guard phase == .listening else { return }
        phase = .transcribing
        level = 0
        voice.finish()
    }

    private func heardPartial(_ text: String) {
        if phase == .listening { input = text }
    }

    private func heardLevel(_ value: Double) {
        level = level * 0.4 + value * 0.6
    }

    private func voiceDone(_ outcome: VoiceOutcome) {
        level = 0
        switch outcome {
        case .words(let text):
            phase = .idle
            send(text, spoken: true)
            restoreDraft()
        case .audio(let data):
            phase = .transcribing
            Task { await transcribe(data) }
        case .nothing:
            phase = .idle
            input = ""
            status = "Atlas didn't catch that. Try again."
            restoreDraft()
        case .failed(let line):
            phase = .idle
            status = line
            restoreDraft()
        }
    }

    /// Used when speech recognition is not allowed: the laptop turns the recording into words.
    private func transcribe(_ data: Data) async {
        guard let account = model?.account, model?.online == true else {
            phase = .idle
            status = ChatController.offlineLine
            restoreDraft()
            return
        }
        defer { restoreDraft() }
        do {
            let text = try await withLaptopTimeout(60) {
                try await AtlasAPI.transcribe(account: account, audio: data, mime: "audio/mp4")
            }
            phase = .idle
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = "Atlas didn't catch that. Try again."
            } else {
                send(text, spoken: true)
            }
        } catch {
            phase = .idle
            status = laptopErrorLine(error, fallback: "Atlas couldn't hear that.")
        }
    }

    // MARK: Buttons

    /// The microphone, when VoiceOver taps it.
    func micAction() {
        switch composer.mic {
        case .talk: Task { await startListening() }
        case .stopListening: stopListening()
        case .busy, .offline: break
        }
    }

    /// The button on the right. While you talk it stops listening, which sends what was heard.
    func sendAction() {
        switch composer.send {
        case .send:
            if phase == .listening { stopListening() } else { sendTyped() }
        case .stop: Task { await stopAnswer() }
        case .nothing: break
        }
    }

    func sendTyped() {
        send(input, spoken: false)
    }

    // MARK: Sending and the live answer

    func send(_ raw: String, spoken: Bool) {
        let q = ChatTurns.clean(raw)
        if q.isEmpty { return }
        guard let model = model else {
            status = ChatController.offlineLine
            return
        }
        if !model.online {
            if OfflineAnswers.shared.canAnswer {
                sendOffline(q, model: model)
            } else {
                status = ChatController.offlineLine
            }
            return
        }
        if live != nil { return }
        stopSpeaking()
        let cid = UUID().uuidString
        let key = "c" + cid
        turns.append(Turn(key: key, question: q, streaming: true, time: Date().timeIntervalSince1970))
        input = ""
        happy = false
        spokenQuestion = spoken
        live = ChatLive(conv: convId)
        let conv = convId
        Task {
            do {
                let link = try model.requireLink()
                let sent = try await withLaptopTimeout(20) {
                    try await AtlasAPI.chatSend(link, text: q, conv: conv, cid: cid)
                }
                if sent.ignored {
                    turns.removeAll { $0.key == key }
                    live = nil
                    status = "Atlas is already on that one."
                } else {
                    if !sent.conv.isEmpty { convId = sent.conv }
                    live?.rid = sent.rid
                    if !sent.conv.isEmpty { live?.conv = sent.conv }
                }
            } catch {
                failSend(key: key, question: q, line: laptopErrorLine(error, fallback: "Atlas couldn't send that."))
            }
        }
    }

    private func failSend(key: String, question: String, line: String) {
        turns.removeAll { $0.key == key }
        live = nil
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input = question }
        status = line
    }

    // MARK: Answering while the laptop is off

    private func sendOffline(_ q: String, model: AtlasModel) {
        if live != nil { return }
        let answers = OfflineAnswers.shared
        if answers.order == [.claude] && answers.capReached() {
            status = OfflineClaude.capLine
            return
        }
        stopSpeaking()
        let history = turns.map { (user: $0.question, atlas: $0.answer) }
        let key = "o" + UUID().uuidString
        turns.append(Turn(key: key, question: q, streaming: true, time: Date().timeIntervalSince1970))
        input = ""
        happy = false
        spokenQuestion = false
        live = ChatLive()
        offlineKey = key
        offlineBy = nil
        limitStatus = nil
        let cache = model.cache
        offlineTask = Task { [weak self] in
            // nil: stopped by the owner, the only thing that is thrown.
            let result = try? await answers.answer(question: q, history: history, cache: cache) { by, piece in
                self?.offlinePiece(piece, by: by, key: key)
            }
            self?.endOffline(key: key, result: result)
        }
    }

    private func offlinePiece(_ piece: String, by: OfflineBy, key: String) {
        guard offlineKey == key, let i = turns.firstIndex(where: { $0.key == key }) else { return }
        offlineBy = by
        turns[i].answer += piece
        live?.text += piece
    }

    /// The offline answer ended: answered (maybe cut off), nobody could answer, or stopped by the owner (nil).
    private func endOffline(key: String, result: OfflineResult?) {
        guard offlineKey == key else { return }
        offlineKey = nil
        offlineTask = nil
        guard let i = turns.firstIndex(where: { $0.key == key }) else {
            live = nil
            return
        }
        let text = turns[i].answer
        if let r = result, r.by == nil {
            let line = r.troubleLine ?? ChatController.offlineLine
            if r.manageUsage { limitStatus = line }
            failSend(key: key, question: turns[i].question, line: line)
            return
        }
        turns[i].streaming = false
        turns[i].step = nil
        turns[i].tier = nil
        if let r = result {
            turns[i].note = r.note
            turns[i].manageUsage = r.manageUsage
        } else {
            let stopped = ChatTurns.stoppedLine(hasText: !text.isEmpty)
            turns[i].note = offlineBy.map { stopped + " " + $0.footerLine } ?? stopped
        }
        live = nil
        if let r = result, !r.cutOff, !text.isEmpty {
            Haptics.success()
            happyBlink()
        }
    }

    private func onEvent(_ e: AtlasEvent) {
        guard offlineTask == nil, let l = live else { return }
        let n = l.applying(e)
        live = n
        if let i = turns.lastIndex(where: { $0.streaming }) {
            turns[i].answer = n.text
            turns[i].step = n.step
            turns[i].tier = n.tier
            turns[i].sources = n.sources
        }
        if n.done || n.stopped {
            finishTurn(n, stopped: n.stopped && !n.done, note: nil)
        }
    }

    private func finishTurn(_ l: ChatLive, stopped: Bool, note: String?) {
        if let i = turns.lastIndex(where: { $0.streaming }) {
            turns[i].answer = l.text
            turns[i].tier = l.tier
            turns[i].sources = l.sources
            turns[i].streaming = false
            turns[i].step = nil
            if let n = note {
                turns[i].note = n
            } else if stopped {
                turns[i].note = ChatTurns.stoppedLine(hasText: !l.text.isEmpty)
            }
        }
        live = nil
        let ready = !stopped && note == nil && !l.text.isEmpty
        if ready {
            Haptics.success()
            happyBlink()
            if spokenQuestion && speakOn && visible { speakNow(l.text) }
        }
        spokenQuestion = false
    }

    private func happyBlink() {
        happyTask?.cancel()
        happy = true
        happyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if Task.isCancelled { return }
            self?.happy = false
        }
    }

    /// The laptop went away while an answer was coming.
    func linkLost() {
        guard offlineTask == nil, let l = live else { return }
        finishTurn(l, stopped: true, note: "Your laptop went away before Atlas finished.")
    }

    func stopAnswer() async {
        stopSpeaking()
        if let t = offlineTask {
            t.cancel()
            return
        }
        guard let l0 = live else { return }
        do {
            let link = try model?.requireLink()
            if let link = link {
                try await withLaptopTimeout(20) { _ = try await AtlasAPI.stop(link) }
            }
        } catch {
            status = laptopErrorLine(error, fallback: "Atlas couldn't stop that.")
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if let l = live, l.rid == l0.rid, l.text == l0.text {
            finishTurn(l, stopped: true, note: nil)
        }
    }

    // MARK: Conversations

    func newChat() {
        stopSpeaking()
        if let t = offlineTask {
            t.cancel()
            offlineTask = nil
            offlineKey = nil
            live = nil
        }
        if live != nil {
            let link = try? model?.requireLink()
            if let l = link {
                Task { _ = try? await AtlasAPI.stop(l) }
            }
            live = nil
        }
        turns = []
        convId = nil
        moreEarlier = false
        oldestId = nil
        historyOpen = false
    }

    func openConversation(_ conv: String) async {
        guard let model = model else { return }
        loadingConv = true
        defer { loadingConv = false }
        do {
            let link = try model.requireLink()
            let page = try await withLaptopTimeout(20) { try await AtlasAPI.chatMessages(link, conv: conv) }
            stopSpeaking()
            turns = ChatTurns.pair(page.items)
            convId = conv
            moreEarlier = page.more
            oldestId = ChatTurns.oldestId(page.items)
            historyOpen = false
        } catch {
            status = laptopErrorLine(error, fallback: "Atlas couldn't open that chat.")
        }
    }

    func loadEarlier() async {
        guard let model = model, let c = convId, let before = oldestId else { return }
        if loadingEarlier { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        do {
            let link = try model.requireLink()
            let page = try await withLaptopTimeout(20) { try await AtlasAPI.chatMessages(link, conv: c, before: before) }
            turns.insert(contentsOf: ChatTurns.pair(page.items), at: 0)
            moreEarlier = page.more
            if let o = ChatTurns.oldestId(page.items) { oldestId = o }
        } catch {
            status = laptopErrorLine(error, fallback: "Atlas couldn't load earlier messages.")
        }
    }

    // MARK: History sheet

    /// Loads the first page of past conversations for `historyQuery`, or the next page when `more` is true.
    func loadHistory(more: Bool) async {
        guard let model = model else { return }
        if more && historyLoading { return }
        historyGen += 1
        let gen = historyGen
        historyLoading = true
        historyError = nil
        let trimmed = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let q: String? = trimmed.isEmpty ? nil : trimmed
        let before: Double? = more ? history.last?.updatedAt : nil
        do {
            let link = try model.requireLink()
            let page = try await withLaptopTimeout(20) { try await AtlasAPI.chatConversations(link, q: q, before: before) }
            if gen != historyGen { return }
            if !more { history = [] }
            history.append(contentsOf: page.items)
            historyMore = page.more
        } catch {
            if gen != historyGen { return }
            historyError = model.online ? laptopErrorLine(error, fallback: "Atlas couldn't load your past chats.") : ChatController.offlineLine
        }
        historyLoading = false
    }
}
