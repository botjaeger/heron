import Foundation
import Testing

@testable import HeronCore

/// The resets panel's plan: the 30-day strip, each limit's own refills and time out, the kinds
/// with what they give back, the reset "Use…" spends, and the one sentence.
@Suite struct AIResetPlanTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day = 86400.0
    let week = AIPeriod.week
    let soon = 7 * 86400.0
    let claude = AIAccount(id: "c", provider: .claude, label: "P", signIn: .oauth)

    func limit(_ key: String, _ title: String, used: Double, resetsIn: Double?, period: Double?) -> AIMetric {
        AIMetric(key: key, title: title, value: .limit(used: used, limit: 100, unit: .percent, resetsAt: resetsIn.map { now.addingTimeInterval($0) }, period: period))
    }
    func grant(_ id: String, _ kind: AIResetKind, in days: Double?, usable: Bool, count: Int = 1, refills: [String]? = nil) -> AIResetGrant {
        AIResetGrant(id: id, expiresAt: days.map { now.addingTimeInterval($0 * day) }, usableNow: usable, detail: "d-\(id)", kind: kind, count: count, refills: refills)
    }
    func plan(_ metrics: [AIMetric], _ grants: [AIResetGrant]) -> AIResetPlan {
        AIResetPlan.make(account: claude, reading: AIReading(metrics: metrics, grants: grants, fetchedAt: now), soon: soon, now: now)
    }

    @Test func eachLaneRefillsOnItsOwnWindowWithinThirtyDays() {
        let p = plan(
            [
                limit("session", "5 hours", used: 10, resetsIn: 3600, period: AIPeriod.session),
                limit("weekly", "Weekly", used: 10, resetsIn: 2.25 * day, period: week),
                limit("sonnet", "Sonnet", used: 10, resetsIn: 2.25 * day, period: week),  // no reset refills it: no lane
            ],
            [grant("f", .full, in: 15, usable: true)])
        #expect(p.lanes.map(\.key) == ["session", "weekly"])
        #expect(p.lanes[1].refills.map { $0.timeIntervalSince(now) / day } == [2.25, 9.25, 16.25, 23.25])
        let sessions = p.lanes[0].refills
        #expect(sessions.first == now.addingTimeInterval(3600) && sessions.allSatisfy { $0 > now && $0 <= now.addingTimeInterval(AIResetPlan.span) })
        #expect(sessions.count == Int((AIResetPlan.span - 3600) / AIPeriod.session) + 1)
    }

    @Test func aStaleResetTimeNeverDrawsARefillInThePast() {
        let p = plan([limit("weekly", "Weekly", used: 10, resetsIn: -3600, period: nil)], [grant("w", .weekly, in: 15, usable: true)])
        #expect(p.lanes.first?.refills.isEmpty == true)
        let q = plan([limit("weekly", "Weekly", used: 10, resetsIn: -3600, period: week)], [grant("w", .weekly, in: 15, usable: true)])
        #expect(q.lanes.first?.refills.first == now.addingTimeInterval(week - 3600))
    }

    @Test func aLaneIsOutFromNowWhenUsedUpAndFromItsRunwayWhenBurningFast() throws {
        let usedUp = plan([limit("weekly", "Weekly", used: 100, resetsIn: 3 * day, period: week)], [grant("w", .weekly, in: 15, usable: true)])
        #expect(usedUp.lanes[0].out == now...now.addingTimeInterval(3 * day))
        // 86% used with 2.25 of 7 days left: runs out in about 18 h, back in 2.25 days.
        let burning = plan([limit("weekly", "Weekly", used: 86, resetsIn: 2.25 * day, period: week)], [grant("w", .weekly, in: 15, usable: true)])
        let out = try #require(burning.lanes[0].out)
        #expect(abs(out.lowerBound.timeIntervalSince(now) / 3600 - 18.5) < 0.5)
        #expect(out.upperBound == now.addingTimeInterval(2.25 * day))
        let calm = plan([limit("weekly", "Weekly", used: 10, resetsIn: 2.25 * day, period: week)], [grant("w", .weekly, in: 15, usable: true)])
        #expect(calm.lanes[0].out == nil)
    }

    /// A search of the whole list for each entry took minutes on these.
    @Test func veryLongListsAreReadQuickly() {
        let clock = ContinuousClock()
        let limits = (0..<40_000).map { i -> [String: Any] in
            ["kind": "weekly_scoped", "percent": 1, "scope": ["model": ["display_name": "Model \(i)"]]]
        }
        var rows = 0
        #expect(clock.measure { rows = ClaudeAPI.map(usage: ["limits": limits], plan: nil).count } < .seconds(10))
        #expect(rows == 40_000)
        // 40,000 dates past the strip, and 40,000 more on one day of it.
        let late = (0..<40_000).map { grant("l\($0)", .full, in: 40 + Double($0) / day, usable: true) }
        let near = (0..<40_000).map { grant("n\($0)", .full, in: 10 + Double($0) / day / 2, usable: true) }
        let p = plan([], late + near)
        var beyond = 0
        #expect(clock.measure { beyond = p.beyond.count } < .seconds(10))
        #expect(beyond == 40_000)
        var items = 0
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(10 * day))
        #expect(clock.measure { items = p.day(at: midnight).items.count + p.day(at: midnight.addingTimeInterval(1.5 * day)).items.count } < .seconds(10))
        #expect(items == 40_000)
    }

    @Test func theStripHoldsThirtyDaysAndCountsTheRest() {
        let p = plan(
            [],
            [grant("w", .weekly, in: 15, usable: true), grant("f", .fable, in: 104, usable: false, count: 2), grant("n", .full, in: nil, usable: false)])
        #expect(p.expiries == [now.addingTimeInterval(15 * day)])
        #expect(p.later == [now.addingTimeInterval(104 * day), now.addingTimeInterval(104 * day)])
        #expect(p.beyond == [.init(kind: .fable, count: 2, date: now.addingTimeInterval(104 * day)), .init(kind: .full, count: 1, date: nil)])
        #expect(p.count == 4)  // the undated one still counts
        #expect(p.firstExpiry == now.addingTimeInterval(15 * day))
    }

    @Test func kindsAreGroupedWithTheirCountAndUseSpendsTheFirstUsableToExpire() {
        let p = plan(
            [limit("weekly", "Weekly", used: 86, resetsIn: 2.25 * day, period: week), limit("fable", "Fable", used: 0, resetsIn: 2.25 * day, period: week)],
            [
                grant("f", .fable, in: 104, usable: false, count: 2),
                grant("w2", .weekly, in: 20, usable: true),
                grant("w0", .weekly, in: 5, usable: false),
                grant("w1", .weekly, in: 10, usable: true),
            ])
        #expect(p.kinds.map(\.kind) == [.weekly, .fable])
        #expect(p.kinds.map(\.count) == [3, 2])
        #expect(p.kinds[0].usable?.id == "w1")  // w0 expires first but can't be used now
        #expect(p.kinds[1].usable == nil)
        #expect(p.kinds[0].gains.map(\.key) == ["weekly"] && abs(p.kinds[0].gains[0].left - 0.14) < 1e-9)
        #expect(p.kinds[1].gains.map(\.key) == ["fable"] && p.kinds[1].gains[0].left == 1)
        #expect(p.usableNow == 3)
    }

    // MARK: A reset spent outside Heron

    /// A limit that refills before its window ends means a reset was spent (in Claude Code, on the
    /// website): the next refresh reads the resets again instead of waiting for the hourly read.
    @MainActor @Test func aLimitRefilledBeforeItsWindowEndsRereadsTheResets() {
        let before = [limit("weekly", "Weekly", used: 86, resetsIn: 2 * day, period: week)]
        #expect(AIUsageService.refilledEarly(old: before, new: [limit("weekly", "Weekly", used: 1, resetsIn: week, period: week)], now: now))
        // Its own window ended: a natural refill, not a reset.
        let ended = [limit("weekly", "Weekly", used: 86, resetsIn: -60, period: week)]
        #expect(!AIUsageService.refilledEarly(old: ended, new: [limit("weekly", "Weekly", used: 0, resetsIn: week, period: week)], now: now))
        // Use only rising, or a small dip: nothing spent.
        #expect(!AIUsageService.refilledEarly(old: before, new: [limit("weekly", "Weekly", used: 90, resetsIn: 2 * day, period: week)], now: now))
        #expect(!AIUsageService.refilledEarly(old: before, new: [limit("weekly", "Weekly", used: 83, resetsIn: 2 * day, period: week)], now: now))
        // A first reading has nothing to compare.
        #expect(!AIUsageService.refilledEarly(old: [], new: before, now: now))
    }

    // MARK: A day under the pointer

    /// The hover readout's day: its distance in calendar days, and on it the resets running out,
    /// the time out (from, until or all day, with when it is back), each refill, and a 5-hour
    /// window as one "every 5 hours" line.
    @Test func aDayListsWhatHappensOnIt() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let p = plan(
            [
                limit("session", "5 hours", used: 10, resetsIn: 3600, period: AIPeriod.session),
                limit("weekly", "Weekly", used: 86, resetsIn: 2.25 * day, period: week),
            ],
            [grant("w", .weekly, in: 15.43, usable: true), grant("f", .full, in: 15.43, usable: false)])
        let out = try #require(p.lanes[1].out)
        let refill = now.addingTimeInterval(2.25 * day), expiry = now.addingTimeInterval(15.43 * day)

        let today = p.day(at: now, calendar: utc)
        #expect(today.daysAway == 0 && today.start == utc.startOfDay(for: now))

        let first = p.day(at: out.lowerBound, calendar: utc)  // the day it runs out
        #expect(first.daysAway == 1)
        #expect(first.items == [.refillsEvery("5 hours", AIPeriod.session), .out("Weekly", from: out.lowerBound, until: nil, back: refill)])

        let back = p.day(at: refill, calendar: utc)  // out since before midnight, back during the day
        #expect(back.items == [.refillsEvery("5 hours", AIPeriod.session), .out("Weekly", from: nil, until: refill, back: refill), .refills("Weekly", refill)])

        let lost = p.day(at: expiry, calendar: utc)  // two kinds run out: both, in the plan's kind order
        #expect(lost.items.prefix(2) == [.expires(.full, expiry), .expires(.weekly, expiry)])
        #expect(lost.daysAway == utc.dateComponents([.day], from: utc.startOfDay(for: now), to: utc.startOfDay(for: expiry)).day)
    }

    @Test func aWholeDayOutHasNeitherEnd() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let p = plan([limit("weekly", "Weekly", used: 100, resetsIn: 3 * day, period: week)], [grant("w", .weekly, in: 15, usable: true)])
        let middle = p.day(at: now.addingTimeInterval(1.5 * day), calendar: utc)
        #expect(middle.items == [.out("Weekly", from: nil, until: nil, back: now.addingTimeInterval(3 * day))])
        let quiet = p.day(at: now.addingTimeInterval(5 * day), calendar: utc)
        #expect(quiet.items.isEmpty)
    }

    // MARK: Advice, one branch each

    @Test func resetsAboutToBeLostWhileTheLimitsAreOutSayUseOneNow() {
        let p = plan(
            [limit("session", "5 hours", used: 100, resetsIn: 5 * 3600, period: AIPeriod.session), limit("weekly", "Weekly", used: 100, resetsIn: week, period: week)],
            [grant("a", .full, in: 5.33, usable: true), grant("b", .full, in: 6.43, usable: true), grant("c", .full, in: 17.43, usable: true)])
        #expect(p.advice == .init(text: "Two free resets expire within 7 days, and 5 hours and Weekly are out now. Using one refills them at once.", urgent: true))
    }

    /// A free reset expires soon and the week has some left: use the week up first, in the order the
    /// two dates come.
    @Test func aResetAboutToBeLostSaysUseTheWeekUpFirst() {
        func at(_ days: Double) -> String { AIDuration.reset(now.addingTimeInterval(days * day), absolute: true, now: now)! }
        let resetsFirst = plan([limit("weekly", "Weekly", used: 25, resetsIn: 2 * day, period: week)], [grant("a", .weekly, in: 3, usable: true)])
        #expect(
            resetsFirst.advice
                == .init(
                    text: "Use the 75% left of Weekly before it resets \(at(2)): it does not carry over. Then use the free weekly reset before it expires \(at(3)).", urgent: true))
        let expiresFirst = plan(
            [limit("session", "5 hours", used: 0, resetsIn: 3600, period: AIPeriod.session), limit("weekly", "Weekly", used: 0, resetsIn: 5 * day, period: week)],
            [grant("a", .full, in: 3, usable: true)])
        #expect(expiresFirst.advice == .init(text: "Use all of Weekly, then the free full reset before it expires \(at(3)): it fills Weekly back to 100%.", urgent: true))
    }

    /// Much of the week will be left when it resets: say so, and keep a free reset that lasts longer.
    @Test func aWeekThisPaceLeavesUnusedSaysUseItBeforeItResets() {
        func at(_ days: Double) -> String { AIDuration.reset(now.addingTimeInterval(days * day), absolute: true, now: now)! }
        // Half the week gone, 25% used: half of it is left at the reset.
        let weekly = limit("weekly", "Weekly", used: 25, resetsIn: 3.5 * day, period: week)
        let text = "At this pace about 50% of Weekly is unused when it resets \(at(3.5)). Use it before then: it does not carry over."
        #expect(plan([weekly], [grant("a", .weekly, in: 15, usable: false)]).advice == .init(text: text, urgent: false))
        #expect(
            plan([weekly], [grant("a", .weekly, in: 15, usable: true)]).advice
                == .init(text: text + " Keep the free weekly reset for after that; it expires \(at(15)).", urgent: false))
        // Only a Fable reset on hand: the weekly limit still has its line and its advice.
        let fable = plan([weekly], [grant("f", .fable, in: 104, usable: false)])
        #expect(fable.weekly?.refills.first == now.addingTimeInterval(3.5 * day) && fable.advice?.text == text)
        #expect(plan([weekly], []).lanes.isEmpty)
    }

    @Test func aResetAboutToBeLostWithNoLongLimitSaysUseItWhenLow() {
        let p = plan([limit("session", "5 hours", used: 40, resetsIn: 3600, period: AIPeriod.session)], [grant("a", .fiveHour, in: 3, usable: true)])
        #expect(p.advice == .init(text: "A free reset expires within 7 days. Use it when a limit runs low, or it is lost.", urgent: true))
        // Not usable now: nothing to act on, so nothing urgent.
        let q = plan([limit("weekly", "Weekly", used: 40, resetsIn: 3 * day, period: week)], [grant("a", .weekly, in: 3, usable: false)])
        #expect(q.advice?.urgent != true)
    }

    @Test func aLimitOutNowNamesTheResetThatRefillsIt() {
        let p = plan([limit("weekly", "Weekly", used: 100, resetsIn: 3 * day, period: week)], [grant("a", .weekly, in: 15, usable: true)])
        let at = AIDuration.reset(now.addingTimeInterval(3 * day), absolute: true, now: now)!
        #expect(p.advice == .init(text: "Weekly is out until \(at). A free weekly reset refills it now.", urgent: false))
    }

    @Test func aLimitThisPaceRunsOutSaysHowLongTheWaitIs() throws {
        let p = plan([limit("weekly", "Weekly", used: 86, resetsIn: 2.25 * day, period: week)], [grant("a", .weekly, in: 15, usable: true)])
        let out = try #require(p.lanes[0].out)
        let runs = AIDuration.text(from: now, to: out.lowerBound)!, wait = AIDuration.text(from: out.lowerBound, to: out.upperBound)!
        let at = AIDuration.reset(out.upperBound, absolute: true, now: now)!
        let text = "At this pace Weekly runs out in \(runs) and stays out \(wait), until \(at). Use the free weekly reset then to skip the wait."
        #expect(p.advice == .init(text: text, urgent: false))
    }

    @Test func fullLimitsSayThereIsNothingToRefill() {
        let p = plan([limit("fable", "Fable", used: 0, resetsIn: 2 * day, period: week)], [grant("f", .fable, in: 104, usable: true, count: 2)])
        #expect(p.advice == .init(text: "Every limit a reset refills is full: nothing to refill now.", urgent: false))
    }

    @Test func otherwiseItCountsTheRefillsBeforeTheFirstResetRunsOut() {
        let p = plan([limit("weekly", "Weekly", used: 64, resetsIn: 2.25 * day, period: week)], [grant("w", .weekly, in: 15, usable: false)])
        #expect(p.advice == .init(text: "Weekly refills itself two times before your first free weekly reset expires. Keep it for a week you run dry early.", urgent: false))
        // A reset whose limit this account does not show: no lane, no sentence.
        let q = plan([], [grant("w", .weekly, in: 15, usable: true)])
        #expect(q.advice == nil && q.lanes.isEmpty)
    }
}
