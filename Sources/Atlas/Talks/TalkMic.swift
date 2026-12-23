import Foundation
import AVFoundation

/// Who has the microphone. While a talk is recorded, the chat's microphone and the read-aloud voice must not touch
/// the audio session: switching it off would stop the recording.
enum TalkMic {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var taken = false

    static var busy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return taken
    }

    static func set(_ on: Bool) {
        lock.lock()
        taken = on
        lock.unlock()
    }

    /// Gives the sound back to other apps, unless a talk is being recorded.
    static func letGo() {
        if busy { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static let chatLine = "Atlas is recording a talk. Stop it first to use the voice here."
}

/// Room left on the iPhone, or nil when it can't be told.
enum TalkSpace {
    static func free() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }
}
