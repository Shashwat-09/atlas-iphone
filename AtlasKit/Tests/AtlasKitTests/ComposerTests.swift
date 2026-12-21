import XCTest
@testable import AtlasKit

final class ComposerTests: XCTestCase {
    func make(listening: Bool = false, transcribing: Bool = false, answering: Bool = false, text: String = "",
              online: Bool = true, canSend: Bool = true) -> Composer {
        return Composer(listening: listening, transcribing: transcribing, answering: answering, text: text,
                        online: online, canSend: canSend)
    }

    func testSendIsAlwaysThereAndDimWithoutWords() {
        XCTAssertEqual(make().send, .nothing)
        XCTAssertEqual(make(text: "  \n").send, .nothing)
        XCTAssertEqual(make(text: "hi").send, .send)
        XCTAssertEqual(make(answering: true, text: "hi").send, .stop)
        XCTAssertEqual(make(transcribing: true, text: "hi").send, .nothing)
    }

    func testTheMicrophoneKeepsItsPlaceWhileTyping() {
        XCTAssertEqual(make(text: "hi").mic, .talk)
        XCTAssertEqual(make(listening: true).mic, .stopListening)
        XCTAssertEqual(make(listening: true).send, .send)
        XCTAssertEqual(make(answering: true).mic, .busy)
    }

    func testLaptopOff() {
        let c = make(text: "hi", online: false, canSend: true)
        XCTAssertEqual(c.send, .send)
        XCTAssertEqual(c.mic, .offline)
        XCTAssertEqual(make(text: "hi", online: false, canSend: false).send, .nothing)
    }
}
