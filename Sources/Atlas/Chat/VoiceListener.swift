import Foundation
import AVFoundation
import AudioToolbox
import Speech

/// How one listening round ended.
enum VoiceOutcome {
    /// The iPhone wrote out the words itself.
    case words(String)
    /// A recording to send to the laptop for transcription (when speech recognition is not allowed).
    case audio(Data)
    /// Nothing was said.
    case nothing
    case failed(String)
}

enum VoiceError: Error {
    case noMicrophone
}

/// Listens on the iPhone. With speech recognition allowed it uses SFSpeechRecognizer + AVAudioEngine (on the iPhone
/// itself when that is supported); otherwise it records with AVAudioRecorder for the laptop to transcribe.
/// It stops by itself after about 1.5 seconds of silence. Everything runs on the main thread except the audio tap.
/// Call `cancel()` to stop the microphone and release the recognizer at once.
final class VoiceListener {
    var onPartial: ((String) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onDone: ((VoiceOutcome) -> Void)?

    private(set) var running = false

    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var recorder: AVAudioRecorder?
    private var recorderURL: URL?
    private var ticker: Timer?
    private var finalWait: Timer?

    private var delivered = true
    private var heard = ""
    private var spoke = false
    private var startedAt = Date()
    private var lastVoice = Date()

    /// Seconds of silence after speech before it stops by itself.
    static let silenceSeconds: Double = 1.5

    // MARK: Permission

    /// True when the system will still ask for the microphone or for speech recognition.
    static func needsAsking() -> Bool {
        let mic = AVAudioSession.sharedInstance().recordPermission == .undetermined
        let speech = SFSpeechRecognizer.authorizationStatus() == .notDetermined
        return mic || speech
    }

    static func requestMic() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        default:
            return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                session.requestRecordPermission { granted in
                    c.resume(returning: granted)
                }
            }
        }
    }

    static func requestSpeech() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                SFSpeechRecognizer.requestAuthorization { status in
                    c.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    // MARK: Start and stop

    /// Starts listening. `useRecognizer` false (or no recognizer for this language) records for the laptop instead.
    func start(useRecognizer: Bool) throws {
        cancel()
        delivered = false
        heard = ""
        spoke = false
        startedAt = Date()
        lastVoice = Date()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
        try session.setActive(true, options: [])

        var rec: SFSpeechRecognizer?
        if useRecognizer {
            rec = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer()
        }
        do {
            if let r = rec, r.isAvailable {
                try startRecognizer(r)
            } else {
                try startRecorder()
            }
        } catch {
            teardown()
            delivered = true
            throw error
        }
        running = true
        // .common mode: the silence check keeps running while the page is being scrolled.
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    /// Stop early (the square) or because of silence: the words are delivered through onDone.
    func finish() {
        guard running else { return }
        running = false
        ticker?.invalidate()
        ticker = nil
        onLevel?(0)
        if recorder != nil {
            finishRecorder()
            return
        }
        stopEngine()
        request?.endAudio()
        // The final words normally arrive at once; do not wait more than 2 seconds for them.
        let t = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            self?.deliverHeard()
        }
        RunLoop.main.add(t, forMode: .common)
        finalWait = t
    }

    /// Stops the microphone and the recognizer and drops what was heard. No callbacks after this.
    func cancel() {
        delivered = true
        running = false
        teardown()
    }

    // MARK: Speech recognition path

    private func startRecognizer(_ rec: SFSpeechRecognizer) throws {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        recognizer = rec

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw VoiceError.noMicrophone }
        let tap = VoiceListener.makeTap(request: req) { [weak self] level in
            DispatchQueue.main.async { self?.heardLevel(level) }
        }
        // Kept before start() so teardown removes the tap even when the engine fails to start.
        audioEngine = engine
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap)
        engine.prepare()
        try engine.start()

        task = rec.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            DispatchQueue.main.async { self?.handle(text: text, isFinal: isFinal, failed: failed) }
        }
    }

    /// Made outside any actor: the audio thread calls it.
    private static func makeTap(request: SFSpeechAudioBufferRecognitionRequest,
                                level: @escaping (Double) -> Void) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            request.append(buffer)
            level(VoiceListener.level(of: buffer))
        }
    }

    /// 0...1 from the buffer's loudness (about -50 dB is 0, 0 dB is 1).
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        if n == 0 { return 0 }
        var sum: Float = 0
        for i in 0..<n {
            let v = channel[i]
            sum += v * v
        }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 0.000_001))
        return Double(min(max((db + 50) / 50, 0), 1))
    }

    private func handle(text: String?, isFinal: Bool, failed: Bool) {
        if delivered { return }
        if let t = text, !t.isEmpty {
            heard = t
            onPartial?(t)
            spoke = true
            lastVoice = Date()
        }
        if isFinal {
            deliverHeard()
        } else if failed {
            // The recognizer gave up (for example, it heard nothing).
            deliverHeard()
        }
    }

    private func deliverHeard() {
        if delivered { return }
        let words = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        deliver(words.isEmpty ? .nothing : .words(words))
    }

    // MARK: Recorder path

    private func startRecorder() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("atlas-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        r.isMeteringEnabled = true
        guard r.record() else { throw VoiceError.noMicrophone }
        recorder = r
        recorderURL = url
    }

    private func finishRecorder() {
        guard let r = recorder, let url = recorderURL else {
            deliver(.nothing)
            return
        }
        r.stop()
        let data = try? Data(contentsOf: url)
        if delivered { return }
        if spoke, let d = data, d.count > 2000 {
            deliver(.audio(d))
        } else {
            deliver(.nothing)
        }
    }

    // MARK: Timing

    private func heardLevel(_ level: Double) {
        if delivered || !running { return }
        onLevel?(level)
        if level > 0.3 {
            spoke = true
            lastVoice = Date()
        }
    }

    private func tick() {
        if !running { return }
        if let r = recorder {
            r.updateMeters()
            let db = Double(r.averagePower(forChannel: 0))
            heardLevel(min(max((db + 50) / 50, 0), 1))
        }
        let now = Date()
        let sinceStart = now.timeIntervalSince(startedAt)
        if spoke && now.timeIntervalSince(lastVoice) > VoiceListener.silenceSeconds {
            finish()
        } else if !spoke && sinceStart > 8 {
            finish()
        } else if sinceStart > 90 {
            finish()
        }
    }

    // MARK: Cleanup

    private func deliver(_ outcome: VoiceOutcome) {
        if delivered { return }
        delivered = true
        if running {
            running = false
            onLevel?(0)
        }
        teardown()
        onDone?(outcome)
    }

    private func stopEngine() {
        if let e = audioEngine {
            e.inputNode.removeTap(onBus: 0)
            e.stop()
        }
        audioEngine = nil
    }

    private func teardown() {
        ticker?.invalidate()
        ticker = nil
        finalWait?.invalidate()
        finalWait = nil
        stopEngine()
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        recognizer = nil
        if let r = recorder {
            r.stop()
            recorder = nil
        }
        if let url = recorderURL {
            try? FileManager.default.removeItem(at: url)
            recorderURL = nil
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
