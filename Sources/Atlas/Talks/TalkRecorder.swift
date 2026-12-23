import Foundation
import UIKit
import AVFoundation
import Observation
import AtlasKit
import AtlasUI

/// Records a talk with the iPhone's own microphone, also with the screen locked and in other apps (the "audio"
/// background mode). Starts only by the person's tap. A call or another app taking the microphone pauses it; it goes
/// on by itself afterwards. The rules are AtlasKit's TalkFlow; the files are written by TalkTape.
@MainActor @Observable
final class TalkRecorder {
    static let shared = TalkRecorder()

    private(set) var flow = TalkFlow()
    /// Seconds of sound so far.
    private(set) var seconds: Double = 0
    private(set) var levels = TalkLevels()
    private(set) var marks = 0
    /// Something to say on the page: why it paused, stopped or didn't start.
    private(set) var note: String?
    private(set) var micRefused = false
    private(set) var starting = false
    /// The talk that was stopped last, until the page has shown it.
    private(set) var stopped: String?

    /// The recording page is on screen: only then the level line moves.
    @ObservationIgnored var watched = false

    @ObservationIgnored private var talk: String?
    @ObservationIgnored private var tape: TalkTape?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var engineToken: NSObjectProtocol?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var back: Task<Void, Never>?
    @ObservationIgnored private var hold: UIBackgroundTaskIdentifier = .invalid
    /// When the last sound came in, and the seconds of sound when it stopped.
    @ObservationIgnored private var lastSound: Double = 0
    @ObservationIgnored private var quietAt: Double = 0
    /// Starts in a row that gave no sound at all.
    @ObservationIgnored private var deaf = 0

    private static let ruleKey = "talk.rule.read"

    /// The person has seen "Tell people you're recording".
    static var ruleRead: Bool { return UserDefaults.standard.bool(forKey: ruleKey) }

    private init() {}

    var isOn: Bool { return flow.isOn }

    private var now: Double { return Date().timeIntervalSince1970 }

    // MARK: Buttons

    func start() async {
        guard !flow.isOn, !starting else { return }
        starting = true
        defer { starting = false }
        UserDefaults.standard.set(true, forKey: TalkRecorder.ruleKey)
        note = nil
        stopped = nil
        micRefused = false
        guard await VoiceListener.requestMic() else {
            micRefused = true
            return
        }
        let room = TalkSpace.free()
        if let r = room, r < TalkRules.noSpace {
            note = "This iPhone is full. Free some space first."
            return
        }
        let new = LocalTalk(startedAt: now, laptop: TalkKeeper.laptop())
        let keeper = TalkKeeper.shared
        guard let made = keeper.begin(new) else {
            note = "This iPhone couldn't make the file for it. Try again."
            return
        }
        talk = new.id
        tape = made
        seconds = 0
        marks = 0
        deaf = 0
        levels.clear()
        TalkMic.set(true)
        do {
            try openMic()
        } catch {
            closeMic()
            TalkMic.set(false)
            TalkMic.letGo()
            tape = nil
            talk = nil
            keeper.delete(new.id)
            note = "Atlas can't use the microphone right now. Another app may have it."
            return
        }
        flow.start()
        if let r = room, r < TalkRules.lowSpace { note = TalkRecorder.lowSpaceLine }
        listen()
        TalkIsland.start(flow: flow, seconds: 0)
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                self?.tick()
            }
        }
    }

    func pause() {
        let was = flow.phase
        flow.pause(now: now)
        guard flow.phase == .paused, was != .paused else { return }
        back?.cancel()
        letGoOfTime()
        if was == .recording { goQuiet() }
        note = nil
        TalkIsland.update(flow: flow, seconds: seconds)
    }

    /// "Go on", after Pause or when it didn't go on by itself.
    func goOn() {
        guard flow.phase == .paused || flow.phase == .cut else { return }
        deaf = 0
        if !tryOn() { note = "Another app still has the microphone. Try again in a moment." }
    }

    func mark() {
        guard flow.phase == .recording, let id = talk else { return }
        TalkKeeper.shared.change(id) { $0.mark(at: self.seconds) }
        marks = TalkKeeper.shared.talk(id)?.marks.count ?? marks
    }

    /// Ends the talk and keeps it on the phone to be sent. `why` is shown when it wasn't the person who stopped it.
    func stop(why: String? = nil) {
        guard flow.isOn, let id = talk else { return }
        ticker?.cancel()
        ticker = nil
        back?.cancel()
        back = nil
        for t in tokens { NotificationCenter.default.removeObserver(t) }
        tokens = []
        closeMic()
        tape?.seal(last: true)
        collect()
        flow.stop()
        tape = nil
        talk = nil
        levels.clear()
        TalkMic.set(false)
        TalkMic.letGo()
        TalkIsland.end()
        letGoOfTime()
        if TalkKeeper.shared.finish(id) {
            stopped = id
            note = why
        } else {
            note = why ?? "That was too short to keep."
        }
    }

    /// The page showed the stopped talk; the next visit starts fresh.
    func pageClosed() {
        guard !flow.isOn else { return }
        stopped = nil
        note = nil
        micRefused = false
    }

    // MARK: The app's own moments

    /// Atlas is on screen again: a talk that couldn't go on in the background tries once more.
    func cameToFront() {
        if flow.phase == .cut { comeBack() }
    }

    /// The app is being closed by the person: the open part is ended, so nothing is lost.
    func appIsClosing() {
        guard flow.isOn else { return }
        stop()
        TalkIsland.endAndWait()
    }

    // MARK: The microphone

    private func openMic() throws {
        closeMic()
        guard let tape else { throw VoiceError.noMicrophone }
        let session = AVAudioSession.sharedInstance()
        // Mixed with others: a voice message or a video in another app doesn't stop the recording, and after a call
        // it may go on while Atlas is in the background. No Bluetooth microphone: the phone lies on the table.
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true, options: [])
        let e = AVAudioEngine()
        let input = e.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.noMicrophone }
        // Kept before start() so closeMic removes the tap even when the engine fails to start.
        engine = e
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: tape.tap())
        e.prepare()
        try e.start()
        lastSound = now
        // Headphones went in or out: the engine stopped itself. It must not be freed inside this callback, so the
        // work is done a moment later.
        engineToken = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e,
                                                             queue: .main) { _ in
            Task { @MainActor in TalkRecorder.shared.inputChanged() }
        }
    }

    private func closeMic() {
        if let t = engineToken { NotificationCenter.default.removeObserver(t) }
        engineToken = nil
        if let e = engine {
            e.inputNode.removeTap(onBus: 0)
            e.stop()
        }
        engine = nil
    }

    /// No sound from here on: the open part is ended, and the microphone is given back.
    private func goQuiet() {
        closeMic()
        quietAt = tape?.seal() ?? seconds
        seconds = quietAt
        collect()
        levels.clear()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Records again. False when the microphone can't be had yet.
    private func tryOn() -> Bool {
        guard let id = talk, flow.phase == .paused || flow.phase == .cut else { return false }
        do {
            try openMic()
        } catch {
            closeMic()
            return false
        }
        let gap = flow.goOn(now: now)
        let at = quietAt
        TalkKeeper.shared.change(id) { $0.gap(at: at, length: gap) }
        note = nil
        letGoOfTime()
        TalkIsland.update(flow: flow, seconds: seconds)
        return true
    }

    // MARK: Calls, other apps, headphones

    private func listen() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        tokens = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { n in
                let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let began = raw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) } == .began
                Task { @MainActor in
                    if began { TalkRecorder.shared.micTaken() } else { TalkRecorder.shared.comeBack() }
                }
            },
            // iOS restarted its sound system: everything has to be made again.
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                               queue: .main) { _ in
                Task { @MainActor in
                    TalkRecorder.shared.micTaken()
                    TalkRecorder.shared.comeBack()
                }
            },
        ]
    }

    private func micTaken() {
        guard flow.phase == .recording else { return }
        flow.cut(now: now)
        goQuiet()
        TalkIsland.update(flow: flow, seconds: seconds)
    }

    private func inputChanged() {
        guard flow.phase == .recording, engine?.isRunning != true else { return }
        flow.cut(now: now)
        goQuiet()
        if !tryOn() {
            TalkIsland.update(flow: flow, seconds: seconds)
            comeBack()
        }
    }

    /// Tries to go on for about half a minute; if the microphone stays taken, it says so.
    private func comeBack() {
        guard flow.phase == .cut else { return }
        back?.cancel()
        askForTime()
        back = Task { [weak self] in
            for wait in [0.4, 1.5, 4.0, 8.0, 12.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled, let self, self.flow.phase == .cut else { return }
                if self.deaf < 3, self.tryOn() { return }
            }
            guard !Task.isCancelled, let self, self.flow.phase == .cut else { return }
            self.sayPaused()
            self.letGoOfTime()
        }
    }

    private func sayPaused() {
        note = "The microphone is still in use. Tap Go on when it is free."
        if UIApplication.shared.applicationState == .active { return }
        Task {
            await ReminderNotifications.postLaptop(title: "Recording is paused", body: "Open Atlas to go on.", tab: "",
                                                   tag: "talk.paused", conv: nil, loud: true, page: "talk.recording")
        }
    }

    /// Some seconds of life in the background while nothing is being recorded.
    private func askForTime() {
        guard hold == .invalid else { return }
        hold = UIApplication.shared.beginBackgroundTask(withName: "atlas.talk") {
            MainActor.assumeIsolated { TalkRecorder.shared.letGoOfTime() }
        }
    }

    private func letGoOfTime() {
        guard hold != .invalid else { return }
        let id = hold
        hold = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    // MARK: News from the tape

    /// The tape's callbacks, for TalkKeeper to build it with. They come on the tape's queue; the main queue keeps
    /// their order.
    nonisolated static func news() -> TalkTape.News {
        return TalkTape.News(
            part: { DispatchQueue.main.async { MainActor.assumeIsolated { TalkRecorder.shared.partClosed() } } },
            level: { level, seconds in
                DispatchQueue.main.async { MainActor.assumeIsolated { TalkRecorder.shared.heard(level, seconds) } }
            },
            broken: { DispatchQueue.main.async { MainActor.assumeIsolated { TalkRecorder.shared.broken() } } })
    }

    private func heard(_ level: Double, _ sound: Double) {
        guard flow.phase == .recording else { return }
        lastSound = now
        deaf = 0
        seconds = max(seconds, sound)
        if watched { levels.add(level) }
        if seconds >= TalkRules.maxSeconds { stop(why: "Stopped at 4 hours, the longest a talk can be. It is all saved.") }
    }

    private func partClosed() {
        collect()
        if flow.isOn { TalkIsland.update(flow: flow, seconds: seconds) }
    }

    private func collect() {
        guard let id = talk, let parts = tape?.collect(), !parts.isEmpty else { return }
        TalkKeeper.shared.change(id) { t in
            for p in parts { t.add(part: p.n, seconds: p.seconds) }
        }
    }

    private func broken() {
        stop(why: "Recording stopped: this iPhone couldn't save more. What was recorded is kept.")
    }

    private func tick() {
        guard flow.phase == .recording else { return }
        // The microphone can go silent without a word from iOS.
        if now - lastSound > TalkRules.silentMic {
            deaf += 1
            flow.cut(now: lastSound)
            goQuiet()
            TalkIsland.update(flow: flow, seconds: seconds)
            comeBack()
            return
        }
        guard Int(seconds) % 30 == 0, let room = TalkSpace.free() else { return }
        if room < TalkRules.noSpace {
            stop(why: "Recording stopped: this iPhone is full. What was recorded is kept.")
        } else if room < TalkRules.lowSpace {
            note = TalkRecorder.lowSpaceLine
        }
    }

    private static let lowSpaceLine = "Less than 200 MB free on this iPhone. A long talk may not fit."
}
