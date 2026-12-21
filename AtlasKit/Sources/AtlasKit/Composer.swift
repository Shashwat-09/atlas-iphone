import Foundation

/// The two buttons of the chat composer: the microphone on the left, Send on the right (Stop while Atlas answers).
public struct Composer: Equatable {
    public enum Send: Equatable {
        case send
        /// Nothing to send (or nobody to send it to): there, but dim.
        case nothing
        case stop
    }

    public enum Mic: Equatable {
        case talk
        case stopListening
        /// Atlas is writing out the words, or answering.
        case busy
        /// Talking needs the laptop.
        case offline
    }

    public var send: Send
    public var mic: Mic

    /// `canSend`: the laptop is connected, or typed questions can be answered without it.
    public init(listening: Bool, transcribing: Bool, answering: Bool, text: String, online: Bool, canSend: Bool) {
        let typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if listening {
            // Send while talking: stop listening and send what was heard.
            send = .send
            mic = .stopListening
        } else if answering {
            send = .stop
            mic = .busy
        } else if transcribing {
            send = .nothing
            mic = .busy
        } else {
            send = typed && canSend ? .send : .nothing
            mic = online ? .talk : .offline
        }
    }
}
