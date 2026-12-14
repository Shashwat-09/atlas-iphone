import Foundation
import AVFoundation

/// Reads answers out loud with the iPhone's own voice. The audio session is .playback with the .spokenAudio mode,
/// so it keeps speaking through AirPods with the screen locked (the app has the audio background mode).
/// Created lazily; `release()` stops it and gives the synthesizer back.
final class AnswerSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Called on the main thread when speech starts (true) or ends (false).
    var onSpeaking: ((Bool) -> Void)?
    private(set) var speaking = false
    private var synth: AVSpeechSynthesizer?
    /// True while the voice holds the audio session (other audio is ducked until it is given back).
    private var holdsSession = false

    func speak(_ text: String) {
        let t = String(text.prefix(3900)).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true, options: [])
        holdsSession = true
        let s = synth ?? AVSpeechSynthesizer()
        s.delegate = self
        synth = s
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        s.speak(u)
    }

    func stop() {
        if let s = synth, s.isSpeaking {
            s.stopSpeaking(at: .immediate)
        }
        setSpeaking(false)
    }

    /// The microphone is taking the audio session: a voice that ends after this must not switch the session off.
    func handOver() {
        holdsSession = false
    }

    /// Stops speaking and releases the synthesizer and the audio session.
    func release() {
        if let s = synth {
            s.stopSpeaking(at: .immediate)
            s.delegate = nil
        }
        synth = nil
        setSpeaking(false)
        holdsSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func setSpeaking(_ on: Bool) {
        if speaking == on { return }
        speaking = on
        onSpeaking?(on)
    }

    /// The voice finished or was stopped: give the audio session back so other audio returns to full volume.
    private func ended() {
        setSpeaking(false)
        guard holdsSession, synth?.isSpeaking != true else { return }
        holdsSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.setSpeaking(true) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.ended() }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.ended() }
    }
}
