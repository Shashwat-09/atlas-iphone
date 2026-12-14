import XCTest
@testable import AtlasKit

final class StateTests: XCTestCase {
    func ev(_ type: String, _ payload: [String: Any]) -> AtlasEvent {
        return AtlasEvent(type: type, payload: payload, ts: 1)
    }

    let snapshot: [String: Any] = [
        "version": "1.2",
        "settings": ["sounds.enabled": 0, "look.theme": "halo", "look.mode": "dark"],
        "clipboard": [["id": "9", "kind": "text", "text": "line one\nline two", "source_app": "Chrome", "pinned": 1, "created_at": 1765, "file_path": NSNull()]],
        "notes": [["id": 3, "body_md": "# Trip", "created_at": 1765, "updated_at": 1766]],
        "todos": [
            ["id": 12, "text": "Call Sam", "done": 0, "due_at": 1765703600, "notified": 0, "created_at": 1765, "done_at": NSNull()],
            ["id": "13", "text": "Pay rent", "done": 1, "due_at": NSNull(), "done_at": 1770.5],
            ["text": "no id"],
        ],
        "timers": [["id": 4, "label": "Tea", "fires_at": 1765700300, "done": 0]],
        "events": [["id": 2, "title": "Standup", "start_at": 1765, "end_at": 1800, "notes": NSNull(), "sent": 1, "created_at": 1765]],
        "agents": [["id": "s1", "agent": "claude", "project": "atlas", "status": "working", "last_action": "x", "last_event_at": 1765, "turn_over": 0]],
        "permissions": [["id": "p1", "agent": "claude", "session_id": "s1", "kind": "question",
                         "questions": [["question": "Which?", "header": "H", "multiSelect": 0,
                                        "options": [["label": "A", "description": "a"], ["label": "B"]]]]]],
        "confirms": [["id": "c1", "kind": "reply_send", "title": "Send?", "detail": "d", "options": ["send", "cancel"], "timeout": 30,
                      "reply": ["to": "Sam", "text": "hi", "group": "", "app": "WhatsApp", "via": "ui"]]],
        "media": ["title": "Song", "artist": "Band", "app": "Spotify", "playing": 1],
        "shelf": [["id": 1, "name": "a.pdf", "size": 1234, "added_at": 1765, "path": ""]],
        "away": ["on": 0, "since": NSNull(), "by": "", "pin_set": 1, "fails": 0, "wait": 0, "phone_input": 0, "locked": 1, "covered": 0, "blocking": 0],
        "phone": ["device": "iPhone", "push": false],
    ]

    func testSnapshotReadsZeroOneBooleansAndStringIds() {
        let s = AtlasState.fromSnapshot(snapshot)
        XCTAssertEqual(s.version, "1.2")
        XCTAssertEqual(s.lookTheme, "halo")
        XCTAssertEqual(s.lookMode, "dark")
        XCTAssertFalse(s.soundsEnabled)
        XCTAssertEqual(s.todos.count, 2)
        XCTAssertEqual(s.todos[0], Todo(id: 12, text: "Call Sam", done: false, dueAt: 1765703600, doneAt: nil, createdAt: 1765, notified: false))
        XCTAssertEqual(s.todos[1].id, 13)
        XCTAssertTrue(s.todos[1].done)
        XCTAssertNil(s.todos[1].dueAt)
        XCTAssertEqual(s.todos[1].doneAt, 1770.5)
        XCTAssertEqual(s.clipboard.first?.id, 9)
        XCTAssertEqual(s.clipboard.first?.pinned, true)
        XCTAssertEqual(s.clipboard.first?.firstLine, "line one")
        XCTAssertEqual(s.timers.first?.label, "Tea")
        XCTAssertEqual(s.events.first?.sent, true)
        XCTAssertEqual(s.agents.first?.id, "s1")
        XCTAssertEqual(s.permissions.first?.questions.first?.options.count, 2)
        XCTAssertEqual(s.permissions.first?.kind, "question")
        XCTAssertEqual(s.confirms.first?.reply?.app, "WhatsApp")
        XCTAssertEqual(s.confirms.first?.yesChoice, "send")
        XCTAssertEqual(s.media?.playing, true)
        XCTAssertEqual(s.shelf.first?.name, "a.pdf")
        XCTAssertEqual(s.away?.locked, true)
        XCTAssertEqual(s.away?.pinSet, true)
        XCTAssertEqual(s.phoneDevice, "iPhone")
    }

    func testSnapshotWithNothingGivesDefaults() {
        let s = AtlasState.fromSnapshot([:])
        XCTAssertEqual(s.lookTheme, "notebook")
        XCTAssertEqual(s.lookMode, "system")
        XCTAssertTrue(s.soundsEnabled)
        XCTAssertTrue(s.todos.isEmpty)
        XCTAssertNil(s.media)
        XCTAssertNil(s.away)
    }

    func testUnknownThemeFallsBackToNotebook() {
        let s = AtlasState().reducing(ev("settings.changed", ["settings": ["look.theme": "clay", "look.mode": "purple"]]))
        XCTAssertEqual(s.lookTheme, "notebook")
        XCTAssertEqual(s.lookMode, "system")
    }

    func testHelloReplacesEverything() {
        var s = AtlasState()
        s.todos = [Todo(id: 1, text: "old")]
        let n = s.reducing(ev("hello", snapshot))
        XCTAssertEqual(n.todos.map { $0.id }, [12, 13])
    }

    func testNotesStateReplacesOnlyWhatItCarries() {
        let s = AtlasState.fromSnapshot(snapshot)
        let n = s.reducing(ev("notes.state", ["todos": [["id": 20, "text": "New", "done": false]], "notes": []]))
        XCTAssertEqual(n.todos.map { $0.id }, [20])
        XCTAssertTrue(n.notes.isEmpty)
        XCTAssertEqual(n.timers.count, 1)
        XCTAssertEqual(n.events.count, 1)
    }

    func testConfirmRequestAndClosed() {
        let s = AtlasState()
        let a = s.reducing(ev("confirm.request", ["id": "c9", "kind": "x", "title": "T", "options": ["allow", "deny"]]))
        XCTAssertEqual(a.confirms.map { $0.id }, ["c9"])
        XCTAssertEqual(a.confirms.first?.yesChoice, "allow")
        let b = a.reducing(ev("confirm.request", ["id": "c9", "kind": "x", "title": "T2"]))
        XCTAssertEqual(b.confirms.count, 1)
        XCTAssertEqual(b.confirms.first?.title, "T2")
        let c = b.reducing(ev("confirm.closed", ["id": "c9"]))
        XCTAssertTrue(c.confirms.isEmpty)
    }

    func testAgentPermissionAndClosed() {
        let a = AtlasState().reducing(ev("agent.permission", ["id": 5, "agent": "claude", "tool": "Bash", "can_always": 1]))
        XCTAssertEqual(a.permissions.first?.id, "5")
        XCTAssertEqual(a.permissions.first?.canAlways, true)
        let b = a.reducing(ev("agent.permission.closed", ["id": "5", "decision": "allow"]))
        XCTAssertTrue(b.permissions.isEmpty)
    }

    func testAgentSessionUpsertAndRemoved() {
        let a = AtlasState().reducing(ev("agent.session", ["id": "s1", "status": "working", "agent": "claude"]))
        let b = a.reducing(ev("agent.session", ["id": "s1", "status": "done", "agent": "claude", "turn_over": 1]))
        XCTAssertEqual(b.agents.count, 1)
        XCTAssertEqual(b.agents.first?.status, "done")
        XCTAssertEqual(b.agents.first?.turnOver, true)
        let c = b.reducing(ev("agent.session.removed", ["session_id": "s1"]))
        XCTAssertTrue(c.agents.isEmpty)
    }

    func testMediaShelfAwaySettingsClipboard() {
        var s = AtlasState()
        s = s.reducing(ev("media.state", ["media": ["title": "A", "artist": "B", "app": "Spotify", "playing": true]]))
        XCTAssertEqual(s.media?.title, "A")
        s = s.reducing(ev("media.state", ["media": NSNull()]))
        XCTAssertNil(s.media)
        s = s.reducing(ev("shelf.changed", ["items": [["id": 1, "name": "f", "size": 1]]]))
        XCTAssertEqual(s.shelf.count, 1)
        s = s.reducing(ev("away.state", ["on": true, "locked": 0, "pin_set": true]))
        XCTAssertEqual(s.away?.on, true)
        s = s.reducing(ev("settings.changed", ["settings": ["look.theme": "quiet", "sounds.enabled": false]]))
        XCTAssertEqual(s.lookTheme, "quiet")
        XCTAssertFalse(s.soundsEnabled)
        s = s.reducing(ev("clipboard.added", ["id": 1, "text": "one"]))
        s = s.reducing(ev("clipboard.added", ["id": 2, "text": "two"]))
        XCTAssertEqual(s.clipboard.map { $0.id }, [2, 1])
        s = s.reducing(ev("clipboard.changed", ["id": 1, "text": "one!", "pinned": 1]))
        XCTAssertEqual(s.clipboard.map { $0.id }, [2, 1])
        XCTAssertEqual(s.clipboard[1].text, "one!")
        XCTAssertTrue(s.clipboard[1].pinned)
    }

    func testUnknownEventLeavesStateAlone() {
        let s = AtlasState.fromSnapshot(snapshot)
        let n = s.reducing(ev("voice.state", ["state": "idle"]))
        XCTAssertEqual(n.todos, s.todos)
        XCTAssertEqual(n.lookTheme, s.lookTheme)
    }

    func testReducerDoesNotChangeTheOriginal() {
        let s = AtlasState()
        _ = s.reducing(ev("confirm.request", ["id": "c1"]))
        XCTAssertTrue(s.confirms.isEmpty)
    }

    // To-do groups: Asia/Kolkata (UTC+5:30), epochs computed with a Python script.

    var ist: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? TimeZone(secondsFromGMT: 19_800)!
        return cal
    }

    // 14 Dec 2026 00:00 IST = 1797186600, 12:00 = 1797229800, 23:59:59 = 1797272999, 15 Dec 00:00 = 1797273000

    func testTodoGroupsAtMidday() {
        let todos = [
            Todo(id: 1, text: "late", dueAt: 1797186599),          // 13 Dec 23:59:59: overdue
            Todo(id: 2, text: "early today", dueAt: 1797186600),     // 14 Dec 00:00:00, before now: overdue
            Todo(id: 3, text: "tonight", dueAt: 1797272999),         // 14 Dec 23:59:59: today
            Todo(id: 4, text: "tomorrow", dueAt: 1797273000),        // 15 Dec 00:00:00: later
            Todo(id: 5, text: "no time"),
            Todo(id: 6, text: "done today", done: true, dueAt: nil, doneAt: 1797186600),
            Todo(id: 7, text: "done yesterday", done: true, dueAt: nil, doneAt: 1797186599),
            Todo(id: 8, text: "done tonight", done: true, dueAt: nil, doneAt: 1797272999),
            Todo(id: 9, text: "done tomorrow", done: true, dueAt: nil, doneAt: 1797273000),
            Todo(id: 10, text: "done no time", done: true),
        ]
        let g = TodoGroups.make(todos: todos, now: 1797229800.0, calendar: ist)
        XCTAssertEqual(g.overdue.map { $0.id }, [1, 2])
        XCTAssertEqual(g.today.map { $0.id }, [3, 5])
        XCTAssertEqual(g.later.map { $0.id }, [4])
        XCTAssertEqual(g.doneToday.map { $0.id }, [8, 6])
    }

    func testTodoGroupsRightAtMidnight() {
        // now = 14 Dec 00:00:00 IST exactly: a to-do due at that second is not overdue yet
        let now = Date(timeIntervalSince1970: 1797186600)
        let todos = [Todo(id: 1, text: "at midnight", dueAt: 1797186600), Todo(id: 2, text: "a second ago", dueAt: 1797186599)]
        let g = TodoGroups.make(todos: todos, now: now, calendar: ist)
        XCTAssertEqual(g.overdue.map { $0.id }, [2])
        XCTAssertEqual(g.today.map { $0.id }, [1])
    }

    func testTodoGroupsOneSecondBeforeMidnight() {
        // now = 14 Dec 23:59:59 IST: a to-do due 1 s later is "later"
        let todos = [Todo(id: 1, text: "just after", dueAt: 1797273000)]
        let g = TodoGroups.make(todos: todos, now: Date(timeIntervalSince1970: 1797272999), calendar: ist)
        XCTAssertEqual(g.later.map { $0.id }, [1])
        XCTAssertTrue(g.today.isEmpty)
    }

    // Chat stream

    func testChatLiveFullTurn() {
        var live = ChatLive(conv: "c1", rid: 7)
        live = live.applying(ev("assistant.thinking", ["text": "", "source": "app", "rid": 7, "conv": "c1"]))
        XCTAssertTrue(live.thinking)
        live = live.applying(ev("assistant.tier", ["tier": "claude", "rid": 7, "conv": "c1"]))
        XCTAssertEqual(live.tierName, "Claude")
        live = live.applying(ev("assistant.step", ["tool": "web search", "detail": "q", "rid": 7, "conv": "c1"]))
        XCTAssertEqual(live.step, "Searching the web")
        live = live.applying(ev("assistant.partial", ["text": "Hello", "rid": 7, "conv": "c1"]))
        live = live.applying(ev("assistant.partial", ["text": "world", "rid": 7, "conv": "c1"]))
        XCTAssertEqual(live.text, "Hello\nworld")
        live = live.applying(ev("assistant.partial", ["text": " and more", "rid": 7, "conv": "c1"]))
        XCTAssertEqual(live.text, "Hello\nworld and more")
        live = live.applying(ev("assistant.reply", ["text": "Final answer", "tier": "chatgpt", "rid": 7, "conv": "c1",
                                                     "sources": [["n": 1, "title": "T", "url": "https://x.test", "site": "x.test"]]]))
        XCTAssertEqual(live.text, "Final answer")
        XCTAssertEqual(live.tierName, "ChatGPT")
        XCTAssertFalse(live.thinking)
        XCTAssertTrue(live.done)
        XCTAssertNil(live.step)
        XCTAssertEqual(live.sources.first?.n, 1)
    }

    func testChatLiveIgnoresOtherConvAndRid() {
        let live = ChatLive(conv: "c1", rid: 7)
        let a = live.applying(ev("assistant.partial", ["text": "x", "rid": 8, "conv": "c1"]))
        XCTAssertEqual(a.text, "")
        let b = live.applying(ev("assistant.partial", ["text": "x", "rid": 7, "conv": "c2"]))
        XCTAssertEqual(b.text, "")
        let c = live.applying(ev("hello", [:]))
        XCTAssertEqual(c.text, "")
    }

    func testChatLiveStoppedAndOtherTools() {
        var live = ChatLive()
        live = live.applying(ev("assistant.thinking", ["rid": 3, "conv": "cX"]))
        XCTAssertEqual(live.conv, "cX")
        XCTAssertEqual(live.rid, 3)
        live = live.applying(ev("assistant.step", ["tool": "calendar", "detail": "Reading your calendar"]))
        XCTAssertEqual(live.step, "Reading your calendar")
        live = live.applying(ev("assistant.stopped", ["request": "x", "source": "app"]))
        XCTAssertTrue(live.stopped)
        XCTAssertFalse(live.thinking)
    }

    func testChatLiveJoinRule() {
        XCTAssertEqual(ChatLive.join("a", "b"), "a\nb")
        XCTAssertEqual(ChatLive.join("a ", "b"), "a b")
        XCTAssertEqual(ChatLive.join("a", " b"), "a b")
        XCTAssertEqual(ChatLive.join("a\n", "b"), "a\nb")
        XCTAssertEqual(ChatLive.join("", "b"), "b")
    }

    func testTierLabels() {
        XCTAssertEqual(ChatLive.tierLabel("local"), "On this laptop")
        XCTAssertEqual(ChatLive.tierLabel("vision"), "On this laptop")
        XCTAssertEqual(ChatLive.tierLabel("rules"), "On this laptop")
        XCTAssertEqual(ChatLive.tierLabel("free"), "Free AI")
        XCTAssertEqual(ChatLive.tierLabel("antigravity"), "Antigravity")
        XCTAssertEqual(ChatLive.tierLabel("error"), "Error")
    }

    // Other models

    func testTodayAcceptsStringAndIntIds() {
        let t = Today(json: [
            "now": 1765700000.0,
            "calendar": [["id": 7, "title": "Standup", "start_at": 1765, "source": "atlas"],
                         ["id": "g:abc", "title": "Dentist", "start_at": 1770, "source": "google"]],
            "focus": NSNull(),
            "streak": ["days": 3, "today": 1],
            "weather": ["temp_c": 21, "desc": "Clear", "high_c": 24, "low_c": 15, "rain_pct": 10],
            "screen": "2 h 5 min",
        ])
        XCTAssertEqual(t?.calendar.map { $0.id }, ["7", "g:abc"])
        XCTAssertNil(t?.focus)
        XCTAssertEqual(t?.streak?.today, true)
        XCTAssertEqual(t?.weather?.tempC, 21)
    }

    func testUnlockStatusAndLaptopInfoAndNotice() {
        let u = UnlockStatus(json: ["ok": true, "unlock": ["installed": 1, "locked": true, "can_unlock": 1, "device_keys": ["abc", "def"]]])
        XCTAssertTrue(u.locked)
        XCTAssertTrue(u.canUnlock)
        XCTAssertEqual(u.deviceKeys, ["abc", "def"])
        let l = LaptopInfo(json: ["ok": true, "battery": ["percent": 78, "charging": 1], "locked": false])
        XCTAssertEqual(l.batteryPercent, 78)
        XCTAssertTrue(l.charging)
        XCTAssertNil(LaptopInfo(json: ["battery": NSNull()]).batteryPercent)
        let n = Notice(json: ["title": "T", "body": "B", "tab": "agents", "tag": "x", "session": "s1", "loud": 1, "event": "agent_done", "ref": ["session_id": "s1"]])
        XCTAssertEqual(n.tab, "agents")
        XCTAssertTrue(n.loud)
        XCTAssertEqual(n.ref["session_id"] as? String, "s1")
    }

    func testSaveModels() {
        let l = SaveList(json: ["items": [["id": 1, "title": "A", "kind": "reel", "cover": 1, "tags": ["x"]]],
                                "collections": [["name": "Trips", "count": 2]], "counts": ["reel": 1], "total": 1, "plan": 3, "places": []])
        XCTAssertEqual(l.items.first?.cover, true)
        XCTAssertEqual(l.items.first?.coverPath, "/api/save/cover/1")
        XCTAssertEqual(l.collections.first, SaveCollection(name: "Trips", count: 2))
        XCTAssertEqual(l.counts["reel"], 1)
        let t = SaveToday(json: ["suggestion": ["id": 4, "text": "Plan it", "action": "plan"], "library": 12, "places": [1, 2], "plan": 0])
        XCTAssertEqual(t.suggestion?.action, "plan")
        XCTAssertEqual(t.places, 2)
        let c = ChatSent(json: ["rid": 512, "conv": "c1765"])
        XCTAssertEqual(c.rid, 512)
        XCTAssertFalse(c.ignored)
    }
}
