import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

final class FakeTransport: SocketTransport {
    private let lock = NSLock()
    private var inbox: [SocketMessage] = []
    private var waiter: CheckedContinuation<SocketMessage, Error>?
    private var closedFlag = false
    private var sentTexts: [String] = []
    private var firstRequest: URLRequest?
    /// Whether a ping is answered (a socket that died while the app was asleep never answers).
    var answersPing = true

    func ping(_ alive: @escaping @Sendable () -> Void) {
        if answersPing { alive() }
    }

    func connect(request: URLRequest) {
        lock.lock()
        firstRequest = request
        lock.unlock()
    }

    func send(text: String) {
        lock.lock()
        sentTexts.append(text)
        lock.unlock()
    }

    func receive() async throws -> SocketMessage {
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SocketMessage, Error>) in
            lock.lock()
            if !inbox.isEmpty {
                let m = inbox.removeFirst()
                lock.unlock()
                cont.resume(returning: m)
                return
            }
            if closedFlag {
                lock.unlock()
                cont.resume(throwing: AtlasError.notConnected)
                return
            }
            waiter = cont
            lock.unlock()
        }
    }

    func close(code: Int) {
        closeFromServer()
    }

    func push(_ text: String) {
        lock.lock()
        if let w = waiter {
            waiter = nil
            lock.unlock()
            w.resume(returning: SocketMessage.text(text))
        } else {
            inbox.append(SocketMessage.text(text))
            lock.unlock()
        }
    }

    func closeFromServer() {
        lock.lock()
        closedFlag = true
        let w = waiter
        waiter = nil
        lock.unlock()
        w?.resume(throwing: AtlasError.notConnected)
    }

    var frames: [[String: Any]] {
        lock.lock()
        let texts = sentTexts
        lock.unlock()
        return texts.compactMap { JSON.parse($0) }
    }

    var request: URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        return firstRequest
    }

    func frame(type: String) -> [String: Any]? {
        return frames.first { ($0["type"] as? String) == type }
    }
}

final class TransportBox {
    private let lock = NSLock()
    private var list: [FakeTransport] = []

    func make() -> SocketTransport {
        let t = FakeTransport()
        lock.lock()
        list.append(t)
        lock.unlock()
        return t
    }

    var made: [FakeTransport] {
        lock.lock()
        defer { lock.unlock() }
        return list
    }
}

final class EventBox {
    private let lock = NSLock()
    private var types: [String] = []

    func add(_ t: String) {
        lock.lock()
        types.append(t)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return types
    }
}

final class PhoneLinkTests: XCTestCase {
    let account = LaptopAccount(base: URL(string: "https://atlas.example.test")!, token: "secret-token-value")

    func makeLink(_ box: TransportBox, check: @escaping (LaptopAccount) async -> SessionState = { _ in SessionState.approved }) -> PhoneLink {
        let link = PhoneLink(account: account, transportFactory: { box.make() }, sessionCheck: check)
        link.callbackQueue = DispatchQueue(label: "test.callbacks")
        link.setBackoffUnit(seconds: 0.01)
        return link
    }

    func waitUntil(_ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return cond()
    }

    let hello = "{\"type\":\"hello\",\"id\":\"abc123abc123\",\"ts\":1765700000.5,\"payload\":{\"version\":\"1\"}}"

    func online(_ link: PhoneLink, _ box: TransportBox) async -> FakeTransport? {
        link.start()
        let made = await waitUntil { box.made.count >= 1 }
        guard made, let t = box.made.last else { return nil }
        t.push(hello)
        let on = await waitUntil { link.linkState == .online }
        return on ? t : nil
    }

    func testConnectsWithCookieOriginAndNotices() async {
        let box = TransportBox()
        let link = makeLink(box)
        let t = await online(link, box)
        XCTAssertNotNil(t)
        let req = t?.request
        XCTAssertEqual(req?.url?.absoluteString, "wss://atlas.example.test/api/ws?visible=0&notices=1")
        XCTAssertEqual(req?.value(forHTTPHeaderField: "Origin"), "https://atlas.example.test")
        XCTAssertEqual(req?.value(forHTTPHeaderField: "Cookie"), "__Host-buddy=secret-token-value")
        XCTAssertEqual(req?.value(forHTTPHeaderField: "User-Agent"), "AtlasiOS/1")
        link.stop()
    }

    func testHelloGoesOnlineSendsVisibleAndDeliversEvents() async {
        let box = TransportBox()
        let link = makeLink(box)
        let events = EventBox()
        link.onEvent = { events.add($0.type) }
        let t = await online(link, box)
        XCTAssertNotNil(t)
        let gotEvent = await waitUntil { events.all.contains("hello") }
        XCTAssertTrue(gotEvent)
        let first = await waitUntil { t?.frame(type: "phone.visible") != nil }
        XCTAssertTrue(first)
        link.setVisible(true)
        let visible = await waitUntil {
            (t?.frames ?? []).contains { f in
                (f["type"] as? String) == "phone.visible" && ((f["payload"] as? [String: Any])?["visible"] as? Bool) == true
            }
        }
        XCTAssertTrue(visible)
        link.stop()
    }

    func testRequestMatchesRepliesOutOfOrder() async throws {
        let box = TransportBox()
        let link = makeLink(box)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        let a = Task { try await link.request("thing.a", ["n": 1]) }
        let b = Task { try await link.request("thing.b") }
        let sent = await waitUntil { t.frame(type: "thing.a") != nil && t.frame(type: "thing.b") != nil }
        XCTAssertTrue(sent)
        let idA = t.frame(type: "thing.a")?["id"] as? String ?? ""
        let idB = t.frame(type: "thing.b")?["id"] as? String ?? ""
        XCTAssertFalse(idA.isEmpty)
        XCTAssertNotEqual(idA, idB)
        XCTAssertEqual((t.frame(type: "thing.a")?["payload"] as? [String: Any])?["n"] as? Int, 1)
        t.push("{\"type\":\"reply\",\"id\":\"\(idB)\",\"payload\":{\"who\":\"b\"}}")
        t.push("{\"type\":\"reply\",\"id\":\"\(idA)\",\"payload\":{\"who\":\"a\"}}")
        let ra = try await a.value
        let rb = try await b.value
        XCTAssertEqual(ra["who"] as? String, "a")
        XCTAssertEqual(rb["who"] as? String, "b")
        link.stop()
    }

    func testErrorReplyThrowsTheLaptopsWords() async {
        let box = TransportBox()
        let link = makeLink(box)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        let task = Task { try await link.request("todo.set", ["id": 1]) }
        _ = await waitUntil { t.frame(type: "todo.set") != nil }
        let id = t.frame(type: "todo.set")?["id"] as? String ?? ""
        t.push("{\"type\":\"reply\",\"id\":\"\(id)\",\"payload\":{\"error\":\"That didn't work.\"}}")
        do {
            _ = try await task.value
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AtlasError, AtlasError.laptop("That didn't work."))
        }
        link.stop()
    }

    func testRequestWhenNotConnectedThrowsNotConnected() async {
        let box = TransportBox()
        let link = makeLink(box)
        do {
            _ = try await link.request("x")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AtlasError, AtlasError.notConnected)
        }
    }

    func testCloseFailsPendingRequestsThenReconnectsAndHelloResetsBackoff() async {
        let box = TransportBox()
        let link = makeLink(box)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        XCTAssertEqual(link.backoffStep, 0)
        let task = Task { try await link.request("slow.thing") }
        _ = await waitUntil { t.frame(type: "slow.thing") != nil }
        t.closeFromServer()
        do {
            _ = try await task.value
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AtlasError, AtlasError.notConnected)
        }
        let again = await waitUntil { box.made.count >= 2 }
        XCTAssertTrue(again)
        XCTAssertEqual(link.backoffStep, 1)
        box.made[1].push(hello)
        let back = await waitUntil { link.linkState == .online && link.backoffStep == 0 }
        XCTAssertTrue(back)
        link.stop()
    }

    func testBackoffGrowsUpToSixWhenNothingConnects() async {
        let box = TransportBox()
        let link = makeLink(box)
        link.start()
        for i in 1...3 {
            let ok = await waitUntil { box.made.count >= i }
            XCTAssertTrue(ok)
            box.made[i - 1].closeFromServer()
        }
        let grew = await waitUntil { link.backoffStep >= 3 }
        XCTAssertTrue(grew)
        link.stop()
    }

    func testSignedOutSessionStopsWithoutConnecting() async {
        let box = TransportBox()
        let link = makeLink(box, check: { _ in SessionState.none })
        link.start()
        let out = await waitUntil { link.linkState == .signedOut }
        XCTAssertTrue(out)
        XCTAssertEqual(box.made.count, 0)
        link.stop()
    }

    func testStopClosesTheSocketAndGoesOffline() async {
        let box = TransportBox()
        let link = makeLink(box)
        guard let _ = await online(link, box) else { return XCTFail("not online") }
        link.stop()
        let off = await waitUntil { link.linkState == .offline }
        XCTAssertTrue(off)
    }

    func testSendDoesNotAskForAReply() async {
        let box = TransportBox()
        let link = makeLink(box)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        link.send("todo.set", ["id": 3, "done": true])
        let sent = await waitUntil { t.frame(type: "todo.set") != nil }
        XCTAssertTrue(sent)
        XCTAssertNil(t.frame(type: "todo.set")?["id"])
        link.stop()
    }

    func testKickDropsASocketThatDiedAndConnectsAtOnce() async {
        let box = TransportBox()
        let link = makeLink(box)
        link.setWaits(hello: 5, pong: 0.05)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        link.kick()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(box.made.count, 1, "a living socket is kept")
        XCTAssertEqual(link.linkState, .online)
        t.answersPing = false
        link.kick()
        let again = await waitUntil { box.made.count == 2 }
        XCTAssertTrue(again)
        XCTAssertEqual(link.linkState, .connecting)
        box.made[1].push(hello)
        let back = await waitUntil { link.linkState == .online }
        XCTAssertTrue(back)
        link.stop()
    }

    func testKickEndsALongPause() async {
        let box = TransportBox()
        let link = makeLink(box)
        link.setBackoffUnit(seconds: 100)
        guard let t = await online(link, box) else { return XCTFail("not online") }
        t.closeFromServer()
        let off = await waitUntil { link.linkState == .offline }
        XCTAssertTrue(off)
        link.kick()
        let again = await waitUntil { box.made.count == 2 }
        XCTAssertTrue(again)
        XCTAssertEqual(link.backoffStep, 0)
        link.stop()
    }

    func testASocketWithoutHelloIsDropped() async {
        let box = TransportBox()
        let link = makeLink(box)
        link.setWaits(hello: 0.05, pong: 4)
        link.start()
        let again = await waitUntil { box.made.count >= 2 }
        XCTAssertTrue(again)
        link.stop()
    }
}
