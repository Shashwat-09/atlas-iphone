import XCTest
@testable import AtlasKit

final class ReminderPlanTests: XCTestCase {
    let now = 1_000_000_000_000

    func r(_ id: Int, _ dueMs: Int, _ text: String = "t") -> Reminder {
        return Reminder(id: id, text: text, dueMs: dueMs)
    }

    func c(_ id: Int, _ action: String, until: Int = 0, at: Int? = nil, sent: Bool = false) -> ReminderChange {
        return ReminderChange(id: id, action: action, untilMs: until, atMs: at ?? now, sent: sent)
    }

    let done = ReminderChange.done
    let snooze = ReminderChange.snooze

    // parse

    func testParseReadsAValidAnswerWithRelay() {
        let f = ReminderPlan.parse("""
        {"ok":true,"now":1000.5,"reminders":[{"id":12,"text":"  Pay rent ","due_at":1700000000.25}],
         "relay":{"url":"https://r.example","key":"k","device_key":"d"}}
        """)
        XCTAssertNotNil(f)
        XCTAssertEqual(f?.nowMs, 1_000_500)
        XCTAssertEqual(f?.reminders, [Reminder(id: 12, text: "Pay rent", dueMs: 1_700_000_000_250)])
        XCTAssertEqual(f?.relay, RelayConfig(url: "https://r.example", key: "k", deviceKey: "d"))
    }

    func testParseGivesNilRelayWhenAFieldIsMissing() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[],\"relay\":{\"url\":\"https://r\",\"key\":\"k\"}}")
        XCTAssertNotNil(f)
        XCTAssertNil(f?.relay)
    }

    func testParseGivesNilRelayWhenAFieldIsBlankOrNotText() {
        let blank = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[],\"relay\":{\"url\":\"https://r\",\"key\":\"k\",\"device_key\":\"  \"}}")
        XCTAssertNotNil(blank)
        XCTAssertNil(blank?.relay)
        let notText = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[],\"relay\":{\"url\":\"https://r\",\"key\":1,\"device_key\":\"d\"}}")
        XCTAssertNotNil(notText)
        XCTAssertNil(notText?.relay)
    }

    func testParseIsNilWhenOkIsNotTheBooleanTrue() {
        XCTAssertNil(ReminderPlan.parse("{\"ok\":false,\"now\":1,\"reminders\":[]}"))
        XCTAssertNil(ReminderPlan.parse("{\"ok\":\"true\",\"now\":1,\"reminders\":[]}"))
        XCTAssertNil(ReminderPlan.parse("{\"ok\":1,\"now\":1,\"reminders\":[]}"))
        XCTAssertNil(ReminderPlan.parse("{\"now\":1,\"reminders\":[]}"))
    }

    func testParseIsNilForBadJson() {
        XCTAssertNil(ReminderPlan.parse("{not json"))
        XCTAssertNil(ReminderPlan.parse(""))
        XCTAssertNil(ReminderPlan.parse("[1,2,3]"))
    }

    func testParseSkipsItemsWithBadIds() {
        let f = ReminderPlan.parse("""
        {"ok":true,"now":1,"reminders":[
            {"id":12.5,"text":"a","due_at":100},
            {"id":"12","text":"b","due_at":100},
            {"id":true,"text":"c","due_at":100},
            {"id":0,"text":"d","due_at":100},
            {"id":-3,"text":"e","due_at":100},
            {"text":"f","due_at":100},
            {"id":12.0,"text":"ok","due_at":100}
        ]}
        """)
        XCTAssertEqual(f?.reminders, [Reminder(id: 12, text: "ok", dueMs: 100_000)])
    }

    func testParseSkipsItemsWithBadDueAt() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[{\"id\":5,\"text\":\"a\",\"due_at\":\"100\"},{\"id\":6,\"text\":\"b\"},{\"id\":7,\"text\":\"c\",\"due_at\":true}]}")
        XCTAssertNotNil(f)
        XCTAssertTrue(f?.reminders.isEmpty ?? false)
    }

    func testParseRoundsFractionalSeconds() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1700000000.2346,\"reminders\":[{\"id\":1,\"text\":\"x\",\"due_at\":1700000000.2346}]}")
        XCTAssertEqual(f?.nowMs, 1_700_000_000_235)
        XCTAssertEqual(f?.reminders.first?.dueMs, 1_700_000_000_235)
    }

    func testParseUsesReminderForBlankText() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[{\"id\":1,\"text\":\"   \",\"due_at\":1},{\"id\":2,\"due_at\":1}]}")
        XCTAssertEqual(f?.reminders.map { $0.text }, ["Reminder", "Reminder"])
    }

    func testParseCutsTextTo160Characters() {
        let long = String(repeating: "x", count: 200)
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[{\"id\":1,\"text\":\"\(long)\",\"due_at\":1}]}")
        XCTAssertEqual(f?.reminders.first?.text.count, 160)
        XCTAssertEqual(f?.reminders.first?.text, String(repeating: "x", count: 160))
    }

    func testParseUsesZeroNowWhenMissingAndEmptyListWhenRemindersMissing() {
        let f = ReminderPlan.parse("{\"ok\":true}")
        XCTAssertEqual(f?.nowMs, 0)
        XCTAssertEqual(f?.reminders.isEmpty, true)
        let notArray = ReminderPlan.parse("{\"ok\":true,\"now\":2,\"reminders\":\"x\"}")
        XCTAssertEqual(notArray?.reminders.isEmpty, true)
        XCTAssertEqual(notArray?.nowMs, 2000)
    }

    func testParseReadsEscapesAndUnicode() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1,\"reminders\":[{\"id\":1,\"text\":\"Caf\\u00e9 \\\"x\\\" \\ud83d\\ude00\",\"due_at\":5}]}")
        XCTAssertEqual(f?.reminders.first?.text, "Caf\u{e9} \"x\" \u{1F600}")
    }

    func testParseSkipsAbsurdTimesSoNothingOverflows() {
        let f = ReminderPlan.parse("{\"ok\":true,\"now\":1700000000,\"reminders\":[{\"id\":1,\"text\":\"a\",\"due_at\":-1e20},"
            + "{\"id\":2,\"text\":\"b\",\"due_at\":0},{\"id\":3,\"text\":\"c\",\"due_at\":1e12},{\"id\":4,\"text\":\"d\",\"due_at\":1700000600}]}")
        XCTAssertEqual(f?.reminders.map { $0.id }, [4])
        let rs = ReminderPlan.restore([Reminder(id: 5, text: "e", dueMs: Int.min + 1)], nowMs: 1_700_000_000_000, rang: [:])
        XCTAssertTrue(rs.ringNow.isEmpty)
    }

    // withChanges

    func testWithChangesLeavesOutDoneIds() {
        let out = ReminderPlan.withChanges([r(1, now + 100), r(2, now + 200)], [c(1, done)], nowMs: now)
        XCTAssertEqual(out, [r(2, now + 200)])
    }

    func testWithChangesMovesToAFutureSnooze() {
        let out = ReminderPlan.withChanges([r(1, now + 100)], [c(1, snooze, until: now + 5000)], nowMs: now)
        XCTAssertEqual(out, [r(1, now + 5000)])
    }

    func testWithChangesIgnoresAPastSnooze() {
        let out = ReminderPlan.withChanges([r(1, now + 100)], [c(1, snooze, until: now - 1)], nowMs: now)
        XCTAssertEqual(out, [r(1, now + 100)])
    }

    func testWithChangesKeepsOrderAndLeavesOutIdsTheListLacks() {
        let out = ReminderPlan.withChanges([r(3, now + 300), r(1, now + 100)],
                                           [c(9, snooze, until: now + 5000), c(8, done)], nowMs: now)
        XCTAssertEqual(out, [r(3, now + 300), r(1, now + 100)])
    }

    // keepChanges

    func testKeepChangesDropsAChangeOlderThanKeepAndKeepsOneExactlyAtTheLimit() {
        let atLimit = c(1, done, at: now - ReminderPlan.keepMs)
        let over = c(2, done, at: now - ReminderPlan.keepMs - 1)
        XCTAssertEqual(ReminderPlan.keepChanges([atLimit, over], [], nowMs: now), [atLimit])
    }

    func testKeepChangesDropsASnoozeThatIsAlreadyOver() {
        let over = c(1, snooze, until: now)
        let later = c(2, snooze, until: now + 1)
        let kept = ReminderPlan.keepChanges([over, later], [r(1, now + 1), r(2, now + 1)], nowMs: now)
        XCTAssertEqual(kept, [later])
    }

    func testKeepChangesDropsASentDoneOnceTheListNoLongerHasTheId() {
        let sent = c(1, done, sent: true)
        XCTAssertTrue(ReminderPlan.keepChanges([sent], [r(2, now + 5)], nowMs: now).isEmpty)
        XCTAssertEqual(ReminderPlan.keepChanges([sent], [r(1, now + 5)], nowMs: now), [sent])
    }

    func testKeepChangesDropsASentSnoozeWhenTheListShowsItMovedWithTheSlack() {
        let sent = c(1, snooze, until: now + 100_000, sent: true)
        XCTAssertTrue(ReminderPlan.keepChanges([sent], [r(1, now + 40_000)], nowMs: now).isEmpty)
        XCTAssertEqual(ReminderPlan.keepChanges([sent], [r(1, now + 39_999)], nowMs: now), [sent])
        XCTAssertTrue(ReminderPlan.keepChanges([sent], [], nowMs: now).isEmpty)
    }

    func testKeepChangesKeepsUnsentChangesInOrder() {
        let a = c(1, done, at: now)
        let b = c(2, snooze, until: now + 100, at: now)
        XCTAssertEqual(ReminderPlan.keepChanges([a, b], [], nowMs: now), [a, b])
    }

    // addChange

    func testAddChangeReplacesSameIdAndPutsNewestAtTheEnd() {
        let start = [c(1, done, at: 1), c(2, snooze, until: 5, at: 2)]
        let out = ReminderPlan.addChange(start, c(1, snooze, until: 9, at: 3))
        XCTAssertEqual(out, [c(2, snooze, until: 5, at: 2), c(1, snooze, until: 9, at: 3)])
        XCTAssertEqual(start.count, 2)
        XCTAssertEqual(start[0].action, done)
    }

    // toSend

    func testToSendIsUnsentNotExpiredSnoozesOldestFirst() {
        let unsentDone = c(1, done, at: 30)
        let sent = c(2, done, at: 5, sent: true)
        let expiredSnooze = c(3, snooze, until: now, at: 6)
        let snoozeOne = c(4, snooze, until: now + 1, at: 10)
        let unsentDone2 = c(5, done, at: 20)
        let out = ReminderPlan.toSend([unsentDone, sent, expiredSnooze, snoozeOne, unsentDone2], nowMs: now)
        XCTAssertEqual(out, [snoozeOne, unsentDone2, unsentDone])
    }

    // snoozeMinutes

    func testSnoozeMinutesIsExactMinutes() {
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 60_000), nowMs: now), 1)
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 120_000), nowMs: now), 2)
    }

    func testSnoozeMinutesRoundsUpAnyRemainder() {
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 60_001), nowMs: now), 2)
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 1), nowMs: now), 1)
    }

    func testSnoozeMinutesIsAtLeastOneForPastOrNow() {
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now), nowMs: now), 1)
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now - 90_000), nowMs: now), 1)
    }

    func testSnoozeMinutesIsAtMost1440() {
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 1440 * 60_000), nowMs: now), 1440)
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 1441 * 60_000), nowMs: now), 1440)
        XCTAssertEqual(ReminderPlan.snoozeMinutes(c(1, snooze, until: now + 3 * 24 * 3_600_000), nowMs: now), 1440)
    }

    // reconcile

    func testReconcileSchedulesNewItems() {
        let d = ReminderPlan.reconcile(scheduled: [], wanted: [r(1, now + 1000)], nowMs: now, rang: [:])
        XCTAssertEqual(d.schedule, [r(1, now + 1000)])
        XCTAssertEqual(d.cancel, [])
        XCTAssertEqual(d.next, [r(1, now + 1000)])
    }

    func testReconcileReschedulesAMovedItem() {
        let d = ReminderPlan.reconcile(scheduled: [r(1, now + 1000)], wanted: [r(1, now + 2000)], nowMs: now, rang: [:])
        XCTAssertEqual(d.schedule, [r(1, now + 2000)])
        XCTAssertEqual(d.cancel, [])
    }

    func testReconcileDoesNotResetAnUnchangedItem() {
        let d = ReminderPlan.reconcile(scheduled: [r(1, now + 1000)], wanted: [r(1, now + 1000)], nowMs: now, rang: [:])
        XCTAssertEqual(d.schedule, [])
        XCTAssertEqual(d.next, [r(1, now + 1000)])
    }

    func testReconcileCancelsAnItemTheListNoLongerHas() {
        let d = ReminderPlan.reconcile(scheduled: [r(1, now + 1000), r(2, now + 1000)], wanted: [r(2, now + 1000)], nowMs: now, rang: [:])
        XCTAssertEqual(d.cancel, [1])
        XCTAssertEqual(d.schedule, [])
    }

    func testReconcileExcludesPastAndBeyondHorizonButKeepsTheHorizonEdge() {
        let wanted = [r(1, now), r(2, now + 1), r(3, now + ReminderPlan.horizonMs), r(4, now + ReminderPlan.horizonMs + 1)]
        let d = ReminderPlan.reconcile(scheduled: [], wanted: wanted, nowMs: now, rang: [:])
        XCTAssertEqual(d.next.map { $0.id }, [2, 3])
    }

    func testReconcileLeavesOutAnAlreadyRungTimeButKeepsADifferentTime() {
        let rang = [1: Rang(dueMs: now + 1000, atMs: now - 10), 2: Rang(dueMs: now + 1000, atMs: now - 10)]
        let d = ReminderPlan.reconcile(scheduled: [], wanted: [r(1, now + 1000), r(2, now + 1005)], nowMs: now, rang: rang)
        XCTAssertEqual(d.next, [r(2, now + 1005)])
        XCTAssertEqual(d.schedule, [r(2, now + 1005)])
    }

    func testReconcileKeepsOneItemPerIdTheFirstAfterSorting() {
        let d = ReminderPlan.reconcile(scheduled: [], wanted: [r(1, now + 5000, "late"), r(1, now + 3000, "early")], nowMs: now, rang: [:])
        XCTAssertEqual(d.next, [r(1, now + 3000, "early")])
        XCTAssertEqual(d.schedule, [r(1, now + 3000, "early")])
    }

    func testReconcileCapsAtKeepAndSortsByDueThenId() {
        let wanted = (1...250).map { r($0, now + $0 * 1000) }
        let d = ReminderPlan.reconcile(scheduled: [], wanted: wanted.reversed(), nowMs: now, rang: [:])
        XCTAssertEqual(ReminderPlan.keep, 60)
        XCTAssertEqual(d.next.count, 60)
        XCTAssertEqual(d.next.map { $0.id }, Array(1...60))
        XCTAssertEqual(d.schedule.count, 60)
    }

    func testReconcileSortsByDueMsThenId() {
        let d = ReminderPlan.reconcile(scheduled: [], wanted: [r(3, now + 2000), r(1, now + 2000), r(2, now + 1000)], nowMs: now, rang: [:])
        XCTAssertEqual(d.next.map { $0.id }, [2, 1, 3])
    }

    // restore

    func testRestoreRingsAMissedItemWithinTwoHoursAndExactlyAtTheLimit() {
        let recent = r(1, now - 1000)
        let exact = r(2, now - ReminderPlan.missedMs)
        let older = r(3, now - ReminderPlan.missedMs - 1)
        let out = ReminderPlan.restore([recent, exact, older], nowMs: now, rang: [:])
        XCTAssertEqual(out.ringNow, [exact, recent])
        XCTAssertTrue(out.schedule.isEmpty)
        XCTAssertTrue(out.next.isEmpty)
    }

    func testRestoreLeavesOutAnAlreadyRungItem() {
        let rang = [1: Rang(dueMs: now - 1000, atMs: now - 900), 2: Rang(dueMs: now - 500, atMs: now - 400)]
        let out = ReminderPlan.restore([r(1, now - 1000), r(2, now - 1000)], nowMs: now, rang: rang)
        XCTAssertEqual(out.ringNow, [r(2, now - 1000)])
    }

    func testRestoreSchedulesFutureItemsAndRingsADueNowItem() {
        let out = ReminderPlan.restore([r(3, now + 100), r(4, now), r(5, now + ReminderPlan.horizonMs + 1)], nowMs: now, rang: [:])
        XCTAssertEqual(out.ringNow, [r(4, now)])
        XCTAssertEqual(out.schedule, [r(3, now + 100)])
        XCTAssertEqual(out.schedule, out.next)
    }

    // pushIsDuplicate

    func testPushIsDuplicateAtTheAlarmWindowEdges() {
        let w = ReminderPlan.dupWindowMs
        XCTAssertTrue(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: now + w, rang: nil))
        XCTAssertTrue(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: now - w, rang: nil))
        XCTAssertFalse(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: now + w + 1, rang: nil))
        XCTAssertFalse(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: now - w - 1, rang: nil))
    }

    func testPushIsDuplicateForARecentlyRungAlarm() {
        let w = ReminderPlan.dupWindowMs
        XCTAssertTrue(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: nil, rang: Rang(dueMs: now, atMs: now - w)))
        XCTAssertTrue(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: nil, rang: Rang(dueMs: now, atMs: now)))
        XCTAssertFalse(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: nil, rang: Rang(dueMs: now, atMs: now - w - 1)))
        XCTAssertFalse(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: nil, rang: Rang(dueMs: now, atMs: now + 1)))
    }

    func testPushIsDuplicateIsFalseWithNothingKnown() {
        XCTAssertFalse(ReminderPlan.pushIsDuplicate(id: 1, nowMs: now, scheduledDueMs: nil, rang: nil))
    }

    // todoIdFromTag

    func testTodoIdFromTagReadsTheId() {
        XCTAssertEqual(ReminderPlan.todoIdFromTag("todo-12"), 12)
        XCTAssertEqual(ReminderPlan.todoIdFromTag("p#https://h.example#0todo-12"), 12)
        XCTAssertEqual(ReminderPlan.todoIdFromTag("todo-3 todo-45"), 45)
    }

    func testTodoIdFromTagIsNilWhenNotAUsableId() {
        XCTAssertNil(ReminderPlan.todoIdFromTag("todo-"))
        XCTAssertNil(ReminderPlan.todoIdFromTag("todo-0"))
        XCTAssertNil(ReminderPlan.todoIdFromTag("todo-99999999999999999999"))
        XCTAssertNil(ReminderPlan.todoIdFromTag(nil))
        XCTAssertNil(ReminderPlan.todoIdFromTag("note-5"))
    }

    // pruneRang

    func testPruneRangDropsOnlyEntriesOlderThanKeep() {
        let rang = [1: Rang(dueMs: now, atMs: now - ReminderPlan.keepMs - 1),
                    2: Rang(dueMs: now, atMs: now - ReminderPlan.keepMs),
                    3: Rang(dueMs: now, atMs: now + 10)]
        XCTAssertEqual(Set(ReminderPlan.pruneRang(rang, nowMs: now).keys), Set([2, 3]))
    }
}
