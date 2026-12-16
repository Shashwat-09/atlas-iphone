import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

final class OfflineClaudeTests: XCTestCase {
    let cfg = OfflineClaudeConfig(model: "claude-haiku-5-5", capUsd: 1.0, spentTodayUsd: 0.12, day: "2026-12-16",
                                  priceInPerMTok: 1.0, priceOutPerMTok: 5.0, fetchedAt: 0)

    // MARK: Key reply

    func testKeyReplyOk() {
        let raw: [String: Any] = ["ok": true, "key": "sk-test", "model": "claude-haiku-5-5", "cap_usd": 1.0,
                                  "spent_today_usd": 0.12, "day": "2026-12-16",
                                  "price_in_per_mtok": 1.0, "price_out_per_mtok": 5.0]
        let now = Date(timeIntervalSince1970: 1000)
        guard case .key(let k, let c) = OfflineClaude.keyReply(raw, now: now) else { return XCTFail("no key") }
        XCTAssertEqual(k, "sk-test")
        XCTAssertEqual(c.model, "claude-haiku-5-5")
        XCTAssertEqual(c.capUsd, 1.0)
        XCTAssertEqual(c.spentTodayUsd, 0.12)
        XCTAssertEqual(c.day, "2026-12-16")
        XCTAssertEqual(c.priceOutPerMTok, 5.0)
        XCTAssertEqual(c.fetchedAt, 1000)
    }

    func testKeyReplyForgetAndUnknown() {
        XCTAssertEqual(OfflineClaude.keyReply(["ok": false, "forget": true, "why": "off"]), .forget)
        XCTAssertEqual(OfflineClaude.keyReply(["ok": false, "why": "no key"]), .unknown)
        XCTAssertEqual(OfflineClaude.keyReply(["error": "unknown type"]), .unknown)
        XCTAssertEqual(OfflineClaude.keyReply(["ok": true, "key": "", "model": "m", "cap_usd": 1,
                                               "price_in_per_mtok": 1, "price_out_per_mtok": 1]), .unknown)
    }

    func testRefreshRule() {
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertTrue(OfflineClaude.shouldRefreshKey(hasKey: false, lastFetch: now, now: now))
        XCTAssertTrue(OfflineClaude.shouldRefreshKey(hasKey: true, lastFetch: nil, now: now))
        XCTAssertFalse(OfflineClaude.shouldRefreshKey(hasKey: true, lastFetch: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(OfflineClaude.shouldRefreshKey(hasKey: true, lastFetch: now.addingTimeInterval(-6 * 3600), now: now))
        XCTAssertTrue(OfflineClaude.shouldRefreshKey(hasKey: true, lastFetch: now.addingTimeInterval(60), now: now))
    }

    // MARK: Request

    func testSystemPromptWithMemory() {
        let s = OfflineClaude.systemPrompt(memory: ["Likes oat milk", "Sister is called Mia"])
        XCTAssertTrue(s.hasPrefix("You are Atlas"))
        XCTAssertTrue(s.contains("laptop is off"))
        XCTAssertTrue(s.contains("will need the laptop"))
        XCTAssertTrue(s.contains("What you know about the user:\n- Likes oat milk\n- Sister is called Mia"))
        XCTAssertFalse(OfflineClaude.systemPrompt(memory: []).contains("What you know"))
        let many = (0..<50).map { "fact \($0)" }
        let p = OfflineClaude.systemPrompt(memory: many)
        XCTAssertTrue(p.contains("- fact 29"))
        XCTAssertFalse(p.contains("- fact 30"))
    }

    func testMemoryLinesFromCache() {
        var cache = OfflineCache()
        cache.set("brain.learned", ["items": [["text": "Likes oat milk", "kind": "fact"],
                                              ["text": "  ", "kind": "fact"],
                                              ["text": "Planned a trip", "kind": "summary"]]])
        cache.set("brain.items.people", ["items": [["text": "Mia", "sub": "sister"], ["text": "likes oat milk"]]])
        cache.set("brain.items.food", ["items": [["text": "Pizza"]]])
        cache.set("today", ["items": [["text": "not memory"]]])
        XCTAssertEqual(OfflineClaude.memoryLines(cache), ["Likes oat milk", "Planned a trip", "Pizza", "Mia"])
        var big = OfflineCache()
        big.set("brain.items.x", ["items": (0..<40).map { ["text": "item \($0)"] }])
        XCTAssertEqual(OfflineClaude.memoryLines(big).count, 30)
    }

    func testMessagesKeepLastTenFinishedTurns() {
        var hist: [(user: String, atlas: String)] = (0..<12).map { (user: "q\($0)", atlas: "a\($0)") }
        hist.append((user: "", atlas: "a note"))
        hist.append((user: "stopped", atlas: ""))
        let m = OfflineClaude.messages(history: hist, question: "now?")
        XCTAssertEqual(m.count, 21)
        XCTAssertEqual(m.first?["content"] as? String, "q2")
        XCTAssertEqual(m.first?["role"] as? String, "user")
        XCTAssertEqual(m[1]["role"] as? String, "assistant")
        XCTAssertEqual(m.last?["content"] as? String, "now?")
        XCTAssertEqual(m.last?["role"] as? String, "user")
    }

    func testRequest() throws {
        let body = OfflineClaude.body(model: "claude-haiku-5-5", system: "sys", history: [(user: "hi", atlas: "hello")],
                                      question: "what's up")
        let r = try XCTUnwrap(OfflineClaude.request(key: "sk-test", body: body))
        XCTAssertEqual(r.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(r.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertEqual(r.value(forHTTPHeaderField: "content-type"), "application/json")
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(obj["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(JSON.int(obj["max_tokens"]), 1024)
        XCTAssertEqual(JSON.bool(obj["stream"]), true)
        XCTAssertEqual(obj["system"] as? String, "sys")
        XCTAssertEqual(JSON.dicts(obj["messages"]).count, 3)
        // The key is only in the header.
        let text = String(decoding: try XCTUnwrap(r.httpBody), as: UTF8.self)
        XCTAssertFalse(text.contains("sk-test"))
    }

    func testFailureFromStatus() {
        XCTAssertNil(OfflineClaude.failure(status: 200))
        XCTAssertEqual(OfflineClaude.failure(status: 401), .badKey)
        XCTAssertEqual(OfflineClaude.failure(status: 500), .unreachable)
        XCTAssertEqual(OfflineClaude.failure(status: 529), .unreachable)
        XCTAssertEqual(OfflineClaude.line(.badKey), OfflineClaude.badKeyLine)
    }

    // MARK: Stream

    func testStreamParsing() {
        var s = OfflineClaudeStream()
        let lines = [
            "event: message_start",
            "data: {\"type\":\"message_start\",\"message\":{\"id\":\"m\",\"usage\":{\"input_tokens\":120,\"output_tokens\":1}}}",
            "",
            "event: content_block_start",
            "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
            "data: {\"type\":\"ping\"}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\" there\"}}\r",
            "data: {\"type\":\"content_block_stop\",\"index\":0}",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":15}}",
            "data: {\"type\":\"message_stop\"}",
        ]
        var pieces: [OfflineClaudeStream.Piece] = []
        for l in lines { if let p = s.feed(l) { pieces.append(p) } }
        XCTAssertEqual(pieces, [.text("Hello"), .text(" there"), .done])
        XCTAssertEqual(s.text, "Hello there")
        XCTAssertEqual(s.usage, OfflineClaudeUsage(inputTokens: 120, outputTokens: 15))
        XCTAssertTrue(s.finished)
    }

    func testStreamError() {
        var s = OfflineClaudeStream()
        let p = s.feed("data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}")
        XCTAssertEqual(p, .failed("Overloaded"))
        XCTAssertNil(s.feed("data: not json"))
        XCTAssertFalse(s.finished)
    }

    // MARK: Cost, limit and days

    func testCost() {
        let c = OfflineClaude.cost(OfflineClaudeUsage(inputTokens: 1_000_000, outputTokens: 200_000), cfg)
        XCTAssertEqual(c, 2.0, accuracy: 1e-9)
        let small = OfflineClaude.cost(OfflineClaudeUsage(inputTokens: 120, outputTokens: 15), cfg)
        XCTAssertEqual(small, 0.000195, accuracy: 1e-12)
    }

    func testCapCountsLaptopAndPhone() {
        var ledger = OfflineLedger()
        XCTAssertEqual(OfflineClaude.spentToday(cfg, ledger, today: "2026-12-16"), 0.12, accuracy: 1e-9)
        XCTAssertFalse(OfflineClaude.capReached(cfg, ledger, today: "2026-12-16"))
        ledger.add(usd: 0.87, day: "2026-12-16")
        XCTAssertFalse(OfflineClaude.capReached(cfg, ledger, today: "2026-12-16"))
        ledger.add(usd: 0.01, day: "2026-12-16")
        XCTAssertTrue(OfflineClaude.capReached(cfg, ledger, today: "2026-12-16"))
    }

    func testDayRollOver() {
        var full = cfg
        full.spentTodayUsd = 5
        var ledger = OfflineLedger()
        ledger.add(usd: 3, day: "2026-12-16")
        XCTAssertTrue(OfflineClaude.capReached(full, ledger, today: "2026-12-16"))
        // A new day: the laptop's figure and yesterday's phone spend no longer count.
        XCTAssertEqual(OfflineClaude.spentToday(full, ledger, today: "2026-12-17"), 0)
        XCTAssertFalse(OfflineClaude.capReached(full, ledger, today: "2026-12-17"))
    }

    func testDayString() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        // 2026-12-16 20:00 UTC is 17 Dec 01:30 in India.
        let d = Date(timeIntervalSince1970: 1_797_451_200)
        XCTAssertEqual(OfflineClaude.day(d, calendar: cal), "2026-12-17")
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(OfflineClaude.day(d, calendar: cal), "2026-12-16")
    }

    func testAbsorbReport() {
        XCTAssertEqual(cfg.absorbing(usd: 0.3, day: "2026-12-16").spentTodayUsd, 0.42, accuracy: 1e-9)
        let newer = cfg.absorbing(usd: 0.3, day: "2026-12-17")
        XCTAssertEqual(newer.day, "2026-12-17")
        XCTAssertEqual(newer.spentTodayUsd, 0.3, accuracy: 1e-9)
        XCTAssertEqual(cfg.absorbing(usd: 0.3, day: "2026-12-15"), cfg)
    }

    // MARK: Queue

    func testLedgerReportsAndRemove() {
        var l = OfflineLedger()
        l.add(usd: 0.01, day: "2026-12-16")
        l.add(usd: 0.02, day: "2026-12-15")
        l.add(OfflineChat(at: 10, day: "2026-12-15", user: "a", atlas: "b"))
        l.add(OfflineChat(at: 20, day: "2026-12-16", user: "c", atlas: "d"))
        l.add(OfflineChat(at: 30, day: "2026-12-16", user: "e", atlas: "f"))
        let rs = l.reports()
        XCTAssertEqual(rs.map { $0.day }, ["2026-12-15", "2026-12-16"])
        XCTAssertEqual(rs[1].chats.map { $0.user }, ["c", "e"])
        XCTAssertEqual(rs[1].usd, 0.01, accuracy: 1e-12)

        let payload = OfflineClaude.reportPayload(rs[1])
        XCTAssertEqual(payload["day"] as? String, "2026-12-16")
        let chats = JSON.dicts(payload["chats"])
        XCTAssertEqual(chats.count, 2)
        XCTAssertEqual(JSON.double(chats[0]["at"]), 20)
        XCTAssertEqual(chats[0]["user"] as? String, "c")
        XCTAssertEqual(chats[0]["atlas"] as? String, "d")
        XCTAssertNil(chats[0]["day"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))

        // A chat added while the report was out stays.
        l.add(OfflineChat(at: 40, day: "2026-12-16", user: "g", atlas: "h"))
        l.add(usd: 0.005, day: "2026-12-16")
        l.remove(rs[1])
        XCTAssertEqual(l.chats.map { $0.user }, ["a", "g"])
        XCTAssertEqual(l.spent("2026-12-16"), 0.005, accuracy: 1e-12)
        l.remove(rs[0])
        XCTAssertEqual(l.spent("2026-12-15"), 0)
        XCTAssertEqual(l.reports().map { $0.day }, ["2026-12-16"])
    }

    func testLedgerFileRoundTrip() throws {
        var l = OfflineLedger()
        l.add(usd: 0.25, day: "2026-12-16")
        l.add(OfflineChat(at: 1.5, day: "2026-12-16", user: "hi \u{2014} there", atlas: "hello"))
        let data = try XCTUnwrap(l.encoded())
        XCTAssertEqual(OfflineLedger.decode(data), l)
        XCTAssertNil(OfflineLedger.decode(Data("{\"v\":99,\"spend\":{},\"chats\":[]}".utf8)))
        XCTAssertNil(OfflineLedger.decode(Data("nope".utf8)))
        XCTAssertTrue(OfflineLedger().isEmpty)
    }

    func testConfigFileRoundTrip() throws {
        let data = try XCTUnwrap(cfg.encoded())
        XCTAssertEqual(OfflineClaudeConfig.decode(data), cfg)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("key"))
    }
}
