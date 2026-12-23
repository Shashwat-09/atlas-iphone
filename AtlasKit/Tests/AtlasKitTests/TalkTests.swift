import XCTest
@testable import AtlasKit

/// The laptop these talks are recorded for, and somebody else's.
private let home = "https://laptop.example"
private let other = "https://other.example"

/// A laptop that keeps parts the way the contract says, for the phone's side to talk to.
private final class FakeLaptop {
    var on = true
    var parts: [String: Set<Int>] = [:]
    var meetings: [String: Int] = [:]
    var puts: [Int] = []
    var finishes = 0
    /// The next answers get lost on the way back: the laptop did the work, the phone hears nothing.
    var loseAnswers = 0
    private var next = 7

    func answer(_ talk: LocalTalk, _ job: TalkJob) -> TalkAnswer {
        guard on else { return .later }
        var status = 200
        var body: [String: Any]
        switch job {
        case .part(let n):
            puts.append(n)
            parts[talk.id, default: []].insert(n)
            body = ["ok": true, "have": parts[talk.id, default: []].sorted()]
        case .finish:
            finishes += 1
            let count = talk.finishBody["parts"] as? Int ?? 0
            let missing = (0..<count).filter { !parts[talk.id, default: []].contains($0) }
            if meetings[talk.id] == nil && !missing.isEmpty {
                status = 409
                body = ["error": "Some parts are missing.", "missing": missing]
            } else {
                if meetings[talk.id] == nil {
                    meetings[talk.id] = next
                    next += 1
                }
                body = ["ok": true, "meeting": meetings[talk.id] ?? 0]
            }
        }
        if loseAnswers > 0 {
            loseAnswers -= 1
            return .later
        }
        return TalkAnswer.from(job, status: status, body: JSON.encode(body) ?? Data())
    }

    func standing(_ talk: LocalTalk) -> TalkStanding? {
        guard on else { return nil }
        let m: Any = meetings[talk.id].map { $0 as Any } ?? NSNull()
        let state = meetings[talk.id] == nil ? "receiving" : "reading"
        let body: [String: Any] = ["have": parts[talk.id, default: []].sorted(), "state": state, "meeting": m]
        return TalkStanding(status: 200, body: JSON.encode(body) ?? Data())
    }
}

final class TalkSendingTests: XCTestCase {
    private var root: URL!
    private var store: TalkStore!
    private var clock = 2_000.0

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("talks-" + UUID().uuidString)
        store = TalkStore(root: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// A stopped talk with `n` parts, on disk like the real one.
    private func recorded(_ n: Int, at: Double = 1_000) throws -> LocalTalk {
        var t = LocalTalk(startedAt: at, laptop: home)
        try store.save(t)
        for i in 0..<n {
            try Data("sound \(i)".utf8).write(to: store.partURL(t.id, i))
            t.add(part: i, seconds: 60)
        }
        XCTAssertTrue(t.stop())
        try store.save(t)
        return t
    }

    /// Sends until nothing is left or `limit` jobs went out.
    private func send(_ t: inout LocalTalk, _ laptop: FakeLaptop, limit: Int = 50) {
        var left = limit
        while left > 0, let job = t.jobs(for: home).first {
            clock += t.wait + 1
            t.settle(job, laptop.answer(t, job), now: clock)
            left -= 1
        }
    }

    func testPartsGoInOrderAndFinishComesLast() throws {
        var t = try recorded(3)
        XCTAssertEqual(t.jobs(for: home), [.part(0), .part(1), .part(2)])
        XCTAssertEqual(t.jobs(for: home, inFlight: [.part(0), .part(1), .part(2)]), [], "no finish while parts are on the way")
        let laptop = FakeLaptop()
        send(&t, laptop)
        XCTAssertEqual(laptop.puts, [0, 1, 2])
        XCTAssertEqual(laptop.finishes, 1)
        XCTAssertEqual(t.stage, .sent)
        XCTAssertEqual(t.meeting, "7")
        XCTAssertEqual(t.jobs(for: home), [])
    }

    func testAnswersThatOvertakeEachOtherTakeNothingBack() throws {
        var t = try recorded(3)
        t.settle(.part(1), .stored([0, 1]), now: 0)
        t.settle(.part(0), .stored([0]), now: 0)
        XCTAssertEqual(t.jobs(for: home), [.part(2)])
        t.settle(.part(2), .stored([0, 1, 2]), now: 0)
        XCTAssertEqual(t.jobs(for: home), [.finish])
        XCTAssertEqual(t.jobs(for: home, inFlight: [.finish]), [])
    }

    func testCutInTheMiddleGoesOnWhereItWas() throws {
        var t = try recorded(4)
        let laptop = FakeLaptop()
        send(&t, laptop, limit: 2)
        laptop.on = false
        send(&t, laptop, limit: 3)
        XCTAssertEqual(t.tries, 3)
        XCTAssertGreaterThan(t.wait, 0)
        laptop.on = true
        send(&t, laptop)
        XCTAssertEqual(laptop.puts, [0, 1, 2, 3], "each part was taken once")
        XCTAssertEqual(t.stage, .sent)
    }

    func testRestartInTheMiddleGoesOnWhereItWas() throws {
        var t = try recorded(3)
        let laptop = FakeLaptop()
        send(&t, laptop, limit: 1)
        try store.save(t)
        // The answer about part 1 is lost, then the app is closed.
        laptop.loseAnswers = 1
        send(&t, laptop, limit: 1)

        var again = try XCTUnwrap(TalkStore(root: root).load(laptop: home, seconds: { _ in 60 }).first)
        XCTAssertEqual(again.jobs(for: home), [.part(1), .part(2)])
        again.settle(try XCTUnwrap(laptop.standing(again)), now: 0)
        XCTAssertEqual(again.jobs(for: home), [.part(2)], "the laptop says it has part 1 already")
        send(&again, laptop)
        XCTAssertEqual(again.stage, .sent)
        XCTAssertEqual(laptop.puts, [0, 1, 2])
    }

    func testMissingPartsAreSentAgainAndThenItFinishes() throws {
        var t = try recorded(3)
        let laptop = FakeLaptop()
        send(&t, laptop, limit: 3)
        XCTAssertEqual(t.jobs(for: home), [.finish])
        // The laptop lost two of them (they are only kept 14 days).
        laptop.parts[t.id] = [1]
        t.settle(.finish, laptop.answer(t, .finish), now: 0)
        XCTAssertEqual(t.stage, .waiting)
        XCTAssertEqual(t.jobs(for: home), [.part(0), .part(2)])
        XCTAssertGreaterThan(t.wait, 0, "it doesn't go round and round without a pause")
        send(&t, laptop)
        XCTAssertEqual(t.stage, .sent)
        XCTAssertEqual(laptop.puts, [0, 1, 2, 0, 2])
    }

    func testFinishTwiceIsOneTalk() throws {
        var t = try recorded(1)
        let laptop = FakeLaptop()
        send(&t, laptop, limit: 1)
        laptop.loseAnswers = 1
        t.settle(.finish, laptop.answer(t, .finish), now: 0)
        XCTAssertEqual(t.stage, .waiting, "no answer: not sure, so nothing is given up")
        XCTAssertTrue(store.hasPart(t.id, 0))
        t.settle(.finish, laptop.answer(t, .finish), now: 5)
        XCTAssertEqual(laptop.finishes, 2)
        XCTAssertEqual(laptop.meetings.count, 1)
        XCTAssertEqual(t.meeting, "7")
        // A third answer that comes late changes nothing.
        t.settle(.finish, .missing([0]), now: 9)
        XCTAssertEqual(t.stage, .sent)
        XCTAssertEqual(t.sentAt, 5)
    }

    func testTheLaptopSaysItIsDoneWhenAsked() throws {
        var t = try recorded(2)
        let laptop = FakeLaptop()
        send(&t, laptop, limit: 2)
        laptop.loseAnswers = 1
        _ = laptop.answer(t, .finish)
        t.settle(try XCTUnwrap(laptop.standing(t)), now: 3)
        XCTAssertEqual(t.stage, .sent)
        XCTAssertEqual(t.meeting, "7")
    }

    func testLaptopOffForDays() throws {
        var t = try recorded(2)
        let laptop = FakeLaptop()
        laptop.on = false
        var waits: [Double] = []
        for _ in 0..<200 {
            clock += t.wait
            // Both parts go out together and fail together: one try, not two.
            for job in t.jobs(for: home) { t.settle(job, laptop.answer(t, job), now: clock) }
            waits.append(t.wait)
        }
        XCTAssertEqual(waits.prefix(6), [5, 20, 60, 300, 900, 3600])
        XCTAssertEqual(waits.max(), 3600)
        XCTAssertEqual(t.stage, .waiting)
        XCTAssertEqual(TalkWords.detail(t, online: false, key: home), "Will be sent when your laptop is on")
        store.deleteSound(t)
        XCTAssertTrue(store.hasPart(t.id, 0) && store.hasPart(t.id, 1), "nothing is deleted while it waits")
        laptop.on = true
        t.again()
        XCTAssertEqual(t.wait, 0)
        send(&t, laptop)
        XCTAssertEqual(t.stage, .sent)
    }

    func testSoundIsDeletedOnlyWhenTheLaptopHasEverything() throws {
        var t = try recorded(2)
        let laptop = FakeLaptop()
        while let job = t.jobs(for: home).first {
            store.deleteSound(t)
            XCTAssertTrue(store.hasPart(t.id, 0) && store.hasPart(t.id, 1), "still here before \(job)")
            t.settle(job, laptop.answer(t, job), now: 1)
        }
        try store.save(t)
        // Closed right between the answer and the deleting: the next start does it.
        XCTAssertTrue(store.hasPart(t.id, 0))
        let read = store.load(laptop: home, seconds: { _ in 60 })
        XCTAssertEqual(read.map { $0.stage }, [.sent])
        XCTAssertFalse(store.hasPart(t.id, 0) || store.hasPart(t.id, 1))
    }

    func testAnswersThatAreNotTheLaptops() {
        let page = Data("<html>Log in to the hotel wifi</html>".utf8)
        XCTAssertEqual(TalkAnswer.from(.finish, status: 200, body: page), .later)
        XCTAssertEqual(TalkAnswer.from(.part(0), status: 200, body: page), .later)
        XCTAssertEqual(TalkAnswer.from(.part(3), status: 200, body: Data(#"{"ok":true,"have":[0]}"#.utf8)), .later)
        XCTAssertEqual(TalkAnswer.from(.finish, status: 200, body: Data(#"{"ok":true,"meeting":null}"#.utf8)), .later)
        XCTAssertEqual(TalkAnswer.from(.finish, status: 409, body: Data()), .later)
        XCTAssertEqual(TalkAnswer.from(.part(0), status: 502, body: Data()), .later)
        XCTAssertEqual(TalkAnswer.from(.part(0), status: 413, body: Data(#"{"error":"Too big."}"#.utf8)), .refused("Too big."))
        guard case .notYet = TalkAnswer.from(.part(0), status: 404, body: Data()) else { return XCTFail("an older laptop") }
        guard case .notYet = TalkAnswer.from(.finish, status: 401, body: Data()) else { return XCTFail("signed out") }
        XCTAssertNil(TalkStanding(status: 200, body: page))
        XCTAssertNil(TalkStanding(status: 404, body: Data(#"{"error":"no"}"#.utf8)))
    }

    func testRefusedStaysUntilTriedAgain() throws {
        var t = try recorded(1)
        t.settle(.part(0), .refused("Your laptop's disk is full."), now: 0)
        XCTAssertEqual(t.jobs(for: home), [])
        XCTAssertTrue(t.isUnsent)
        XCTAssertEqual(TalkWords.detail(t, online: true, key: home), "Not sent. Your laptop's disk is full.")
        t.again()
        XCTAssertEqual(t.jobs(for: home), [.part(0)])
        XCTAssertNil(t.error)
    }

    func testATalkGoesOnlyToTheLaptopItWasRecordedFor() throws {
        var t = try recorded(2)
        XCTAssertEqual(t.jobs(for: other), [])
        XCTAssertEqual(t.jobs(for: nil), [], "signed out")
        XCTAssertEqual(TalkWords.detail(t, online: true, key: other), "Recorded for another laptop")
        XCTAssertEqual(TalkWords.detail(t, online: true, key: home), "Sending to your laptop")
        // Half sent, signed out by the laptop, the app closed, signed in to another one: it stays and waits.
        t.settle(.part(0), .stored([0]), now: 0)
        try store.save(t)
        var again = try XCTUnwrap(TalkStore(root: root).load(laptop: other, seconds: { _ in 60 }).first)
        XCTAssertEqual(again.laptop, home)
        XCTAssertEqual(again.jobs(for: other), [])
        again.again()
        XCTAssertEqual(again.jobs(for: other), [], "nor after Try again")
        XCTAssertTrue(again.isUnsent)
        XCTAssertEqual(TalkList.onPhone([again], laptop: [], key: other), [again], "still shown, to be deleted")
        XCTAssertEqual(TalkList.done([again], laptop: [], key: other, now: 1e12), [], "never forgotten by itself")
        // Its own laptop again: it goes on where it was.
        XCTAssertEqual(again.jobs(for: home), [.part(1)])
        // A refused one says the same thing there: Try again would not help.
        again.settle(.part(1), .refused("No."), now: 0)
        XCTAssertEqual(TalkWords.detail(again, online: true, key: other), "Recorded for another laptop")
    }

    func testATalkWithoutALaptopGoesNowhere() {
        var t = LocalTalk(startedAt: 0, laptop: nil)
        t.add(part: 0, seconds: 60)
        XCTAssertTrue(t.stop())
        XCTAssertEqual(t.jobs(for: home), [])
        XCTAssertEqual(t.jobs(for: nil), [])
    }

    func testLaptopsAreComparedByTheirAddress() throws {
        func key(_ s: String) throws -> String { return LaptopAccount.laptopKey(of: try XCTUnwrap(URL(string: s))) }
        XCTAssertEqual(try key("https://laptop.example"), home)
        XCTAssertEqual(try key("https://Laptop.example/"), home)
        XCTAssertNotEqual(try key("https://laptop.example:8443"), home)
        XCTAssertNotEqual(try key("https://laptop.example.test"), home)
        let signedIn = LaptopAccount(base: try XCTUnwrap(URL(string: "https://laptop.example/")), token: "t")
        XCTAssertEqual(signedIn.laptopKey, home)
    }

    func testAnotherLaptopsNumbersDoNotHideATalk() throws {
        var sent = try recorded(1)
        sent.settle(.part(0), .stored([0]), now: 0)
        sent.settle(.finish, .finished("7"), now: 0)
        let theirs = Talk.list(["items": [["id": 7, "title": "Theirs"]]])
        XCTAssertEqual(TalkList.onPhone([sent], laptop: theirs, key: other), [])
        XCTAssertEqual(TalkList.done([sent], laptop: [], key: other, now: 1), [sent.id])
        XCTAssertFalse(TalkWords.left(unsent: 2).contains("next"), "no promise to send them elsewhere")
    }

    func testTags() {
        for job in [TalkJob.part(0), .part(41), .finish] {
            let back = TalkJob.parse(job.tag("abc-1"))
            XCTAssertEqual(back?.talk, "abc-1")
            XCTAssertEqual(back?.job, job)
        }
        XCTAssertNil(TalkJob.parse(nil))
        XCTAssertNil(TalkJob.parse("part/x/abc"))
        XCTAssertNil(TalkJob.parse("other/1/abc"))
        XCTAssertNil(TalkJob.parse("part/1/"))
    }

    func testRequests() {
        let acc = LaptopAccount(base: URL(string: "https://laptop.example")!, token: "t")
        let put = TalkAPI.request(acc, talk: "abc", .part(2))
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(put.url?.absoluteString, "https://laptop.example/api/talk/abc/part/2")
        XCTAssertEqual(put.value(forHTTPHeaderField: "Origin"), "https://laptop.example")
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "audio/mp4")
        let fin = TalkAPI.request(acc, talk: "abc", .finish)
        XCTAssertEqual(fin.httpMethod, "POST")
        XCTAssertEqual(fin.url?.path, "/api/talk/abc/finish")
    }

    // MARK: Files

    func testAppKilledWhileRecordingKeepsEveryWholePart() throws {
        var t = LocalTalk(startedAt: 50, laptop: home)
        try store.save(t)
        for i in 0..<2 {
            try Data("ok".utf8).write(to: store.partURL(t.id, i))
            t.add(part: i, seconds: 60)
        }
        t.mark(at: 70)
        try store.save(t)
        // Part 2 was closed but not written down yet; part 3 was still open.
        try Data("ok".utf8).write(to: store.partURL(t.id, 2))
        try Data("half".utf8).write(to: store.partURL(t.id, 3))
        let read = store.load(laptop: home) { url in (try? Data(contentsOf: url)) == Data("ok".utf8) ? 60 : nil }
        let got = try XCTUnwrap(read.first)
        XCTAssertEqual(got.stage, .waiting)
        XCTAssertTrue(got.cutShort)
        XCTAssertEqual(got.parts.map { $0.n }, [0, 1, 2])
        XCTAssertEqual(got.marks, [70])
        XCTAssertFalse(store.hasPart(t.id, 3))
        XCTAssertEqual(got.jobs(for: home), [.part(0), .part(1), .part(2)])
    }

    func testALockedPhoneIsNotADamagedTalk() throws {
        let t = try recorded(2)
        let info = store.folder(t.id).appendingPathComponent("talk.json")
        let good = try Data(contentsOf: info)
        // Something is there but can't be read, as before the first unlock after a restart.
        try FileManager.default.removeItem(at: info)
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: false)
        XCTAssertEqual(store.load(laptop: home) { _ in nil }, [])
        XCTAssertTrue(store.unread)
        XCTAssertTrue(store.hasPart(t.id, 0) && store.hasPart(t.id, 1), "nothing is thrown away")
        try FileManager.default.removeItem(at: info)
        XCTAssertEqual(store.load(laptop: home) { _ in nil }, [])
        XCTAssertTrue(store.unread && store.hasPart(t.id, 0))
        try good.write(to: info)
        XCTAssertEqual(store.load(laptop: home) { _ in nil }, [t])
        XCTAssertFalse(store.unread)
    }

    func testBrokenDescriptionAndEmptyFolders() throws {
        let t = try recorded(2)
        try Data("not json".utf8).write(to: store.folder(t.id).appendingPathComponent("talk.json"))
        try store.save(LocalTalk(id: "empty", startedAt: 1, laptop: home))
        let read = store.load(laptop: home) { _ in 60 }
        XCTAssertEqual(read.map { $0.id }, [t.id])
        XCTAssertEqual(read.first?.parts.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder("empty").path))
    }

    func testUnpairLeavesNothing() throws {
        _ = try recorded(2)
        _ = try recorded(1, at: 2_000)
        XCTAssertEqual(store.load(laptop: home) { _ in 60 }.filter { $0.isUnsent }.count, 2)
        XCTAssertNotNil(TalkWords.signOut(unsent: 2, recording: false))
        XCTAssertNil(TalkWords.signOut(unsent: 0, recording: false))
        XCTAssertTrue(TalkWords.signOut(unsent: 0, recording: true)?.contains("recording") == true)
        store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(store.load(laptop: home) { _ in 60 }, [])
        // And the next talk can be kept again.
        _ = try recorded(1)
        XCTAssertEqual(store.load(laptop: home) { _ in 60 }.count, 1)
    }

    func testFinishFile() throws {
        let t = try recorded(2)
        let o = try XCTUnwrap(JSON.parse(try Data(contentsOf: try store.writeFinish(t))))
        XCTAssertEqual(JSON.int(o["parts"]), 2)
        XCTAssertEqual(JSON.double(o["duration_s"]), 120)
        XCTAssertEqual(JSON.double(o["started_at"]), 1_000)
        XCTAssertEqual((o["gaps"] as? [Any])?.count, 0)
    }

    func testTheListShowsEachTalkOnce() throws {
        var sent = try recorded(1)
        sent.settle(.part(0), .stored([0]), now: 0)
        sent.settle(.finish, .finished("7"), now: 100)
        let waiting = try recorded(1, at: 2_000)
        let there = Talk.list(["items": [["id": 7, "title": "Plan", "state": "reading"]]])
        XCTAssertEqual(TalkList.onPhone([sent, waiting], laptop: [], key: home).map { $0.id }, [waiting.id, sent.id])
        XCTAssertEqual(TalkList.onPhone([sent, waiting], laptop: there, key: home).map { $0.id }, [waiting.id])
        XCTAssertEqual(TalkList.done([sent, waiting], laptop: there, key: home, now: 100), [sent.id])
        XCTAssertEqual(TalkList.done([sent, waiting], laptop: [], key: home, now: 100), [])
        XCTAssertEqual(TalkList.done([sent, waiting], laptop: [], key: home, now: 100 + 8 * 86_400), [sent.id])
    }
}

final class TalkRecordingTests: XCTestCase {
    func testPartsJoinWithoutLosingASample() {
        var c = TalkCutter(framesPerPart: 1_000)
        var stream: [[Int]] = [[]]
        var next = 0
        for size in [1, 341, 658, 1_000, 2_500, 0, 77] {
            let buffer = Array(next..<(next + size))
            next += size
            for s in c.take(size) {
                stream[stream.count - 1] += buffer[s.offset..<(s.offset + s.count)]
                if s.closes { stream.append([]) }
            }
        }
        XCTAssertEqual(stream.map { $0.count }, [1_000, 1_000, 1_000, 1_000, 577])
        XCTAssertEqual(stream.flatMap { $0 }, Array(0..<next), "every sample once, in order")
        XCTAssertEqual(c.inPart, 577)
        c.close()
        XCTAssertEqual(c.take(1_000), [TalkSlice(offset: 0, count: 1_000, closes: true)])
        XCTAssertEqual(TalkCutter().framesPerPart, 960_000)
    }

    func testPauseAndGoOn() {
        var f = TalkFlow()
        f.start()
        f.pause(now: 100)
        XCTAssertEqual(f.phase, .paused)
        f.cut(now: 110)
        XCTAssertEqual(f.phase, .paused, "a call during a pause doesn't start it again afterwards")
        XCTAssertEqual(f.goOn(now: 130), 30)
        XCTAssertEqual(f.phase, .recording)
        XCTAssertEqual(f.goOn(now: 140), 0)
    }

    func testCallAndThenOn() {
        var f = TalkFlow()
        f.start()
        f.cut(now: 10)
        f.cut(now: 12)
        XCTAssertEqual(f.phase, .cut)
        XCTAssertEqual(f.goOn(now: 70), 60)
        // Pause pressed during a call: it waits for the person, and the gap counts from the call.
        f.cut(now: 100)
        f.pause(now: 120)
        XCTAssertEqual(f.phase, .paused)
        XCTAssertEqual(f.goOn(now: 150), 50)
        // A clock that was moved back is no negative gap.
        f.pause(now: 200)
        XCTAssertEqual(f.goOn(now: 100), 0)
        f.stop()
        f.pause(now: 1)
        XCTAssertFalse(f.isOn)
    }

    func testGapsAndMarksOnTheWatch() throws {
        var t = LocalTalk(startedAt: 1_000, laptop: home)
        t.add(part: 0, seconds: 60)
        t.add(part: 1, seconds: 20)
        t.mark(at: 30)
        t.mark(at: 30.4)
        t.gap(at: 80, length: 0.2)
        t.gap(at: 80, length: 100)
        t.add(part: 2, seconds: 60)
        t.mark(at: 90)
        t.gap(at: 140, length: 10)
        t.add(part: 3, seconds: 5)
        t.mark(at: 142)
        let b = t.finishBody
        XCTAssertEqual(b["gaps"] as? [[Double]], [[80, 180], [240, 250]])
        XCTAssertEqual(b["marks"] as? [Double], [30, 190, 252])
        XCTAssertEqual(b["duration_s"] as? Double, 255, "from the first second to the last, pauses too")
        t.gap(at: 145, length: 30)
        XCTAssertEqual((t.finishBody["gaps"] as? [[Double]])?.count, 2, "a pause nothing came after is no gap")
        XCTAssertEqual(b["parts"] as? Int, 4)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(b))
    }

    func testPartsKeepTheirOrderAndShortTalksGo() {
        var t = LocalTalk(startedAt: 0, laptop: home)
        t.add(part: 1, seconds: 60)
        XCTAssertTrue(t.parts.isEmpty, "part 1 can't come before part 0")
        t.add(part: 0, seconds: 0.4)
        XCTAssertFalse(t.stop())
        XCTAssertEqual(t.jobs(for: home), [], "nothing goes out while it records")
        t.add(part: 1, seconds: 3)
        XCTAssertTrue(t.stop())
        XCTAssertEqual(t.stage, .waiting)
    }

    func testLevels() {
        XCTAssertEqual(TalkLevels.loudness(rms: 0), 0)
        XCTAssertEqual(TalkLevels.loudness(rms: 1), 1)
        var l = TalkLevels(count: 3)
        l.add(1)
        l.add(0)
        XCTAssertEqual(l.values, [0, 1, 0.75])
        l.clear()
        XCTAssertEqual(l.values, [0, 0, 0])
    }
}

final class TalkPageTests: XCTestCase {
    private let page: [String: Any] = [
        "talk": ["id": 12, "title": "Harbor Notes", "at": 1_700_000_000, "duration_s": 754.2, "source": "phone",
                 "state": "ready", "progress": 1, "has_notes": true, "speakers": 2],
        "minutes": ["summary": " The plan is set. ", "decisions": ["Ship on Monday"],
                    "actions": [["text": "Send the draft", "who": "Sam", "due": "Friday", "todo": false],
                                "odd one", ["text": "Book the room", "who": "", "due": NSNull(), "todo": true]],
                    "questions": []],
        "lines": [["t": 0, "end": 2, "speaker": "S1", "text": "Hello."],
                  ["t": 2.5, "end": 4, "speaker": "S1", "text": "Shall we start?"],
                  ["t": 5, "end": 6, "speaker": "S2", "text": "Yes."],
                  ["t": 60, "end": 61, "speaker": "S2", "text": "One more thing."],
                  ["t": 62, "end": 62, "speaker": "S1", "text": "  "]],
        "speakers": [["id": "S1", "name": "You", "named": false, "known": true, "seconds": 3.5, "sample": [0, 2]],
                     ["id": "S2", "name": "Speaker 2", "named": false, "known": false, "seconds": 2, "sample": [5, 6]]],
        "marks": [5.5],
    ]

    func testReadsTheContract() throws {
        let data = try XCTUnwrap(JSON.encode(page))
        var p = try XCTUnwrap(TalkPage(json: try XCTUnwrap(JSON.parse(data))))
        XCTAssertEqual(p.talk.id, "12")
        XCTAssertEqual(TalkWords.detail(p.talk), "13 min, 2 people")
        XCTAssertEqual(p.minutes?.summary, "The plan is set.")
        XCTAssertEqual(p.minutes?.actions.map { $0.id }, [0, 2], "the laptop's own places")
        XCTAssertEqual(p.minutes?.actions.first?.detail, "Sam, Friday")
        XCTAssertNil(p.minutes?.actions.last?.detail)
        XCTAssertEqual(p.turns.map { $0.text }, ["Hello. Shall we start?", "Yes.", "One more thing."])
        XCTAssertEqual(p.turns.map { $0.marked }, [false, true, false])
        XCTAssertEqual(p.name("S2"), "Speaker 2")
        XCTAssertEqual(p.speaker("S2")?.givenName, "")
        XCTAssertEqual(p.name("S9"), "Speaker")
        p.setTodo(0)
        XCTAssertEqual(p.minutes?.actions.first?.isTodo, true)
        p.speakers = TalkSpeaker.list([["id": "S2", "name": "Sam", "named": true]])
        XCTAssertEqual(p.name("S2"), "Sam")
        XCTAssertEqual(p.speaker("S2")?.givenName, "Sam")
    }

    func testStrangeInput() {
        XCTAssertNil(TalkPage(json: [:]))
        XCTAssertNil(TalkPage(json: ["talk": ["title": "no id"]]))
        let bare = TalkPage(json: ["talk": ["id": "12"], "minutes": NSNull(), "lines": 4, "speakers": "x", "marks": ["a", 3]])
        XCTAssertNotNil(bare)
        XCTAssertNil(bare?.minutes)
        XCTAssertEqual(bare?.marks, [3])
        XCTAssertEqual(bare?.turns, [])
        XCTAssertEqual(bare?.talk.state, .reading, "a state this app doesn't know is still being worked on")
        XCTAssertEqual(Talk.list(["items": [["id": 1], "x", ["title": "none"]]]).count, 1)
    }

    func testIdsGoBackAsTheyCame() {
        XCTAssertEqual(Talk.wire("12") as? Int, 12)
        XCTAssertEqual(Talk.wire("m12") as? String, "m12")
        XCTAssertEqual(Talk.wire("012") as? String, "012")
    }

    func testWords() {
        XCTAssertEqual(TalkWords.clock(0), "0:00")
        XCTAssertEqual(TalkWords.clock(185.9), "3:05")
        XCTAssertEqual(TalkWords.clock(3_729), "1:02:09")
        XCTAssertEqual(TalkWords.clock(-4), "0:00")
        XCTAssertEqual(TalkWords.clock(.nan), "0:00")
        XCTAssertEqual(TalkWords.length(45), "45 s")
        XCTAssertEqual(TalkWords.length(3_600), "1 h")
        XCTAssertEqual(TalkWords.length(3_900), "1 h 5 min")
        let t = Talk(json: ["id": 1, "state": "reading", "progress": 0.4])
        XCTAssertEqual(t.map { TalkWords.detail($0) }, "Your laptop is writing out the words, 40%")
    }
}
