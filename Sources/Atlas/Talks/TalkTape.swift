import Foundation
import AVFoundation
import AudioToolbox
import AtlasKit

/// Writes the microphone's sound as parts of 60 s, each a whole .m4a file (AAC, mono, 16 kHz, 32 kbit/s).
///
/// How parts join without losing sound: the microphone is never stopped between two parts. Its buffers are copied on
/// the audio thread and handled in order on one queue; one rate converter runs through all of them; and the cut is
/// made by counting samples (AtlasKit.TalkCutter), so a part starts with exactly the sample after the last one of the
/// part before. Closing a file and opening the next only makes the queue a little longer.
final class TalkTape: @unchecked Sendable {
    /// Called on the tape's own queue: a part was closed (ask `collect`), sound came in (loudness, seconds so far),
    /// or it can't be written any more.
    struct News: Sendable {
        let part: @Sendable () -> Void
        let level: @Sendable (Double, Double) -> Void
        let broken: @Sendable () -> Void
    }

    struct Closed: Sendable {
        let n: Int
        let seconds: Double
    }

    /// Hands a buffer over to the queue: nobody else keeps it.
    private struct Carried: @unchecked Sendable { let buffer: AVAudioPCMBuffer }

    /// Gives the converter its one buffer, once.
    private final class Feed: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        private let last: Bool

        init(_ buffer: AVAudioPCMBuffer?) {
            self.buffer = buffer
            last = buffer == nil
        }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            if let b = buffer {
                buffer = nil
                status.pointee = .haveData
                return b
            }
            status.pointee = last ? .endOfStream : .noDataNow
            return nil
        }
    }

    private let queue = DispatchQueue(label: "atlas.talk.tape", qos: .userInitiated)
    private let url: @Sendable (Int) -> URL
    private let news: News
    private let format: AVAudioFormat

    // Only on the queue.
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var cutter = TalkCutter()
    private var n = 0
    private var inPart = 0
    private var total = 0
    private var closed: [Closed] = []
    private var over = false

    init?(url: @escaping @Sendable (Int) -> URL, news: News) {
        guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TalkRules.sampleRate, channels: 1,
                                    interleaved: false) else { return nil }
        format = f
        self.url = url
        self.news = news
    }

    /// For AVAudioInputNode.installTap. Made here, outside any actor: an audio thread calls it.
    func tap() -> AVAudioNodeTapBlock {
        return { [weak self] buffer, _ in self?.take(buffer) }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let copy = TalkTape.copy(buffer) else { return }
        let carried = Carried(buffer: copy)
        queue.async { self.write(carried.buffer) }
    }

    /// Ends the open part now, with everything heard so far in it (Pause, a call, Stop). Waits for the queue, which
    /// takes some milliseconds. Gives the seconds of sound so far. After `last` nothing is written any more.
    @discardableResult
    func seal(last: Bool = false) -> Double {
        return queue.sync {
            if !over {
                flush()
                cutter.close()
                closePart()
                if last { over = true }
            }
            return Double(total) / format.sampleRate
        }
    }

    /// The parts closed since the last call, in order.
    func collect() -> [Closed] {
        return queue.sync {
            let c = closed
            closed = []
            return c
        }
    }

    // MARK: On the queue

    private func write(_ buffer: AVAudioPCMBuffer) {
        if over { return }
        if let c = converter, c.inputFormat != buffer.format { flush() }
        if converter == nil {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.downmix = true
        }
        guard let out = convert(buffer), out.frameLength > 0 else { return }
        store(out)
        if !over { news.level(TalkLevels.loudness(rms: TalkTape.rms(out)), Double(total) / format.sampleRate) }
    }

    /// The last few samples are still inside the rate converter: takes them out and puts it away.
    private func flush() {
        guard converter != nil else { return }
        if let rest = convert(nil), rest.frameLength > 0 { store(rest) }
        converter = nil
    }

    private func convert(_ buffer: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
        guard let c = converter else { return nil }
        let frames = Double(buffer?.frameLength ?? 4096)
        let room = AVAudioFrameCount(frames * format.sampleRate / c.inputFormat.sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return nil }
        let feed = Feed(buffer)
        var problem: NSError?
        let status = c.convert(to: out, error: &problem) { _, need in feed.next(need) }
        return status == .error ? nil : out
    }

    private func store(_ out: AVAudioPCMBuffer) {
        for slice in cutter.take(Int(out.frameLength)) {
            guard let piece = TalkTape.piece(of: out, slice) else { return fail() }
            do {
                let f = try file ?? openPart()
                try f.write(from: piece)
            } catch {
                return fail()
            }
            inPart += slice.count
            total += slice.count
            if slice.closes { closePart() }
        }
    }

    private func openPart() throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: TalkRules.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: TalkRules.bitRate,
        ]
        let f = try AVAudioFile(forWriting: url(n), settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        file = f
        return f
    }

    private func closePart() {
        guard let f = file else { return }
        file = nil
        // Writes the file's index: from here on it is a whole playable file.
        f.close()
        closed.append(Closed(n: n, seconds: Double(inPart) / format.sampleRate))
        inPart = 0
        n += 1
        news.part()
    }

    /// The iPhone is full, or the file can't be written: what is there is kept.
    private func fail() {
        if over { return }
        if inPart > 0 { closePart() }
        file = nil
        over = true
        news.broken()
    }

    // MARK: Buffers

    private static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        c.frameLength = b.frameLength
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: b.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(c.mutableAudioBufferList)
        for (a, z) in zip(from, to) {
            guard let src = a.mData, let dst = z.mData else { continue }
            memcpy(dst, src, Int(min(a.mDataByteSize, z.mDataByteSize)))
        }
        return c
    }

    private static func piece(of b: AVAudioPCMBuffer, _ s: TalkSlice) -> AVAudioPCMBuffer? {
        if s.offset == 0 && s.count == Int(b.frameLength) { return b }
        guard let p = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(s.count)),
              let from = b.floatChannelData?[0], let to = p.floatChannelData?[0] else { return nil }
        p.frameLength = AVAudioFrameCount(s.count)
        memcpy(to, from + s.offset, s.count * MemoryLayout<Float>.size)
        return p
    }

    private static func rms(_ b: AVAudioPCMBuffer) -> Double {
        guard let x = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += x[i] * x[i] }
        return Double((sum / Float(b.frameLength)).squareRoot())
    }

    /// A sound file's length in seconds, or nil when it can't be played (the part that was open when the app died).
    static func length(of url: URL) -> Double? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0, f.fileFormat.sampleRate > 0 else { return nil }
        return Double(f.length) / f.fileFormat.sampleRate
    }
}
