import Foundation
import Testing
@testable import Dayline_App

@MainActor
private enum Fx {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    static let today = date(2026, 12, 2)
    static let now = date(2026, 12, 2, 15)

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: today)!
    }

    static func at(_ offset: Int, _ hour: Double) -> Date {
        day(offset).addingTimeInterval(hour * 3600)
    }

    static func key(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    static func night(endingOn day: Date, hours: Double, bedtime: Double = -30, awake: Double = 600, deep: Double = 3600) -> NightSummary {
        let bed = day.addingTimeInterval(bedtime * 60)
        return NightSummary(bedtime: bed, wake: bed.addingTimeInterval(hours * 3600), asleep: hours * 3600,
                            deep: deep, core: hours * 3600 - deep - 1800, rem: 1800, awake: awake)
    }

    /// An ordinary day with small day-to-day variation, so every usual range has some width.
    static func ordinary(_ offset: Int) -> DailySummary {
        let even = offset % 2 == 0
        return DailySummary(
            day: day(offset),
            restingHR: even ? 54 : 56,
            hrv: even ? 48 : 52,
            steps: even ? 7800 : 8200,
            night: night(endingOn: day(offset), hours: even ? 7 : 7 + 10.0 / 60, bedtime: even ? -40 : -20,
                         awake: even ? 600 : 900, deep: even ? 3600 : 4200)
        )
    }

    /// Oldest first, ending today.
    static func summaries(_ count: Int = 30, _ change: (Int, inout DailySummary) -> Void = { _, _ in }) -> [DailySummary] {
        (0..<count).reversed().map { offset in
            var s = ordinary(offset)
            change(offset, &s)
            return s
        }
    }

    static func ids(_ summaries: [DailySummary], days: [DayRecord] = []) -> [String] {
        InsightEngine.insights(for: EngineInput(now: now, calendar: calendar, summaries: summaries, recentDays: days)).map(\.id)
    }

    static func motion(_ offset: Int, walksAt hours: [Double]) -> [MotionSegment] {
        var segments: [MotionSegment] = []
        var cursor = day(offset)
        for h in hours.sorted() {
            let walk = DateInterval(start: at(offset, h), duration: 600)
            segments.append(MotionSegment(interval: DateInterval(start: cursor, end: walk.start), kind: .stationary))
            segments.append(MotionSegment(interval: walk, kind: .walking))
            cursor = walk.end
        }
        segments.append(MotionSegment(interval: DateInterval(start: cursor, end: day(offset).addingTimeInterval(86_400)), kind: .stationary))
        return segments
    }

    static func heartRate(_ offset: Int, from: Double, to: Double, every minutes: Double = 5, bpm: (Int) -> Double) -> [HRSample] {
        stride(from: from * 60, to: to * 60, by: minutes).enumerated().map { i, minute in
            HRSample(date: day(offset).addingTimeInterval(minute * 60), bpm: bpm(i))
        }
    }
}

// MARK: - Watch movement fallback

@MainActor
struct MotionFallbackTests {
    let day = Fx.day(0)
    let end = Fx.day(0).addingTimeInterval(86_400)

    private func steps(_ hour: Double, minutes: Double, count: Double) -> StepSample {
        StepSample(interval: DateInterval(start: Fx.at(0, hour), duration: minutes * 60), count: count)
    }

    @Test func cadenceSetsWalkingAndRunning() {
        let segments = InsightEngine.motionFromSteps(
            [steps(10, minutes: 10, count: 1000), steps(10 + 10.0 / 60, minutes: 10, count: 1500), steps(12, minutes: 10, count: 100)],
            workouts: [], day: day, end: end)
        #expect(segments.contains { $0.kind == .walking && $0.interval.start == Fx.at(0, 10) })
        #expect(segments.contains { $0.kind == .running && abs($0.interval.duration - 600) < 1 })
        #expect(segments.first { $0.interval.contains(Fx.at(0, 12.05)) }?.kind == .stationary)
        let covered = segments.reduce(0) { $0 + $1.interval.duration }
        #expect(abs(covered - 86_400) < 1)
    }

    @Test func workoutsReplaceStepGuesses() {
        let ride = Workout(interval: DateInterval(start: Fx.at(0, 15), duration: 3600), name: "Ride")
        let segments = InsightEngine.motionFromSteps([steps(15.5, minutes: 5, count: 600)], workouts: [ride], day: day, end: end)
        #expect(segments.first { $0.interval.contains(Fx.at(0, 15.6)) }?.kind == .cycling)
    }

    @Test func noWatchStepsMeansNoGuess() {
        #expect(InsightEngine.motionFromSteps([], workouts: [], day: day, end: end).isEmpty)
    }

    @Test func phoneLeftOnADeskIsReplacedButDrivesAreKept() {
        let watch = InsightEngine.motionFromSteps([steps(9, minutes: 30, count: 3000)], workouts: [], day: day, end: end)
        let drive = MotionSegment(interval: DateInterval(start: Fx.at(0, 17), duration: 1800), kind: .automotive)
        let phone = [
            MotionSegment(interval: DateInterval(start: day, end: drive.interval.start), kind: .stationary),
            drive,
            MotionSegment(interval: DateInterval(start: drive.interval.end, end: end), kind: .stationary)
        ]
        let result = InsightEngine.reconcileMotion(phone: phone, watch: watch)
        #expect(result.fromWatch)
        #expect(result.segments.contains { $0.kind == .walking })
        #expect(result.segments.contains { $0.kind == .automotive })
    }

    @Test func phoneThatSawTheWalkingIsKept() {
        let watch = InsightEngine.motionFromSteps([steps(9, minutes: 30, count: 3000)], workouts: [], day: day, end: end)
        let phone = [MotionSegment(interval: DateInterval(start: Fx.at(0, 9), duration: 1800), kind: .walking)]
        let result = InsightEngine.reconcileMotion(phone: phone, watch: watch)
        #expect(!result.fromWatch)
        #expect(result.segments == phone)
    }
}

// MARK: - Daily rules

@MainActor
struct DailyRuleTests {
    @Test func ordinaryDaysStayQuiet() {
        let ids = Fx.ids(Fx.summaries())
        let daily = ["sleep-usual-", "sleep-timing-", "restless-", "deep-sleep-", "rhr-day-", "hrv-day-", "active-day-", "sleep-streak", "steps-streak"]
        #expect(!ids.contains { id in daily.contains { id.hasPrefix($0) } })
    }

    @Test func shortNightIsReportedForItsOwnDay() throws {
        let summaries = Fx.summaries { offset, s in
            if offset == 3 { s.night = Fx.night(endingOn: Fx.day(3), hours: 5.5) }
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: []))
        let insight = try #require(insights.first { $0.id == "sleep-usual-\(Fx.key(Fx.day(3)))" })
        #expect(insight.title == "Shorter night than usual")
        #expect(insight.group == .thisWeek)
        let onThatDay = InsightEngine.observations(on: Fx.day(3), in: insights, now: Fx.now, calendar: Fx.calendar)
        #expect(onThatDay.contains { $0.id == insight.id })
    }

    @Test func olderDaysGoUnderEarlier() throws {
        let summaries = Fx.summaries { offset, s in
            if offset == 10 { s.night = Fx.night(endingOn: Fx.day(10), hours: 5) }
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: []))
        let insight = try #require(insights.first { $0.id == "sleep-usual-\(Fx.key(Fx.day(10)))" })
        #expect(insight.group == .earlier)
        #expect(InsightEngine.group(for: Fx.day(0), now: Fx.now, calendar: Fx.calendar) == .today)
        #expect(InsightEngine.group(for: Fx.day(6), now: Fx.now, calendar: Fx.calendar) == .thisWeek)
    }

    @Test func lateBedtimeIsReported() {
        let ids = Fx.ids(Fx.summaries { offset, s in
            if offset == 0 { s.night = Fx.night(endingOn: Fx.day(0), hours: 7, bedtime: 60) }
        })
        #expect(ids.contains("sleep-timing-\(Fx.key(Fx.day(0)))"))
    }

    @Test func restlessNightIsReported() {
        let ids = Fx.ids(Fx.summaries { offset, s in
            if offset == 0 { s.night = Fx.night(endingOn: Fx.day(0), hours: 7, awake: 50 * 60) }
        })
        #expect(ids.contains("restless-\(Fx.key(Fx.day(0)))"))
    }

    @Test func restingHeartRateOutsideUsual() {
        let ids = Fx.ids(Fx.summaries { offset, s in
            if offset == 0 { s.restingHR = 62 }
            if offset == 1 { s.hrv = 30 }
        })
        #expect(ids.contains("rhr-day-\(Fx.key(Fx.day(0)))"))
        #expect(ids.contains("hrv-day-\(Fx.key(Fx.day(1)))"))
    }

    @Test func mostActiveDayCountsOnlyCompleteDays() {
        let ids = Fx.ids(Fx.summaries { offset, s in
            if offset == 1 { s.steps = 14_000 }
            if offset == 0 { s.steps = 20_000 }
        })
        #expect(ids.contains("active-day-\(Fx.key(Fx.day(1)))"))
        #expect(!ids.contains("active-day-\(Fx.key(Fx.day(0)))"))
    }

    @Test func declinedSleepHidesSleepRules() {
        let summaries = Fx.summaries { offset, s in
            if offset == 0 { s.night = Fx.night(endingOn: Fx.day(0), hours: 5) }
        }
        let ids = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries,
                                                          recentDays: [], enabledLanes: [.heart, .movement, .sound])).map(\.id)
        #expect(!ids.contains { $0.hasPrefix("sleep-usual-") })
    }
}

// MARK: - Record-based rules

@MainActor
struct RecordRuleTests {
    @Test func stillStretchesSplitWhereTheWatchWasOff() {
        var record = DayRecord(day: Fx.day(1))
        record.motion = [MotionSegment(interval: DateInterval(start: Fx.day(1), duration: 86_400), kind: .stationary)]
        record.hr = Fx.heartRate(1, from: 8, to: 12, bpm: { _ in 60 }) + Fx.heartRate(1, from: 13, to: 20, bpm: { _ in 60 })
        let stretches = InsightEngine.stillStretches(record, until: Fx.day(0))
        #expect(stretches.count == 2)
        #expect(!stretches.contains { $0.contains(Fx.at(1, 12.5)) })
        #expect(!stretches.contains { $0.contains(Fx.at(1, 3)) })
    }

    @Test func longStillStretchIsReported() throws {
        var days: [DayRecord] = []
        for offset in (1...6).reversed() {
            var r = DayRecord(day: Fx.day(offset))
            r.motion = Fx.motion(offset, walksAt: Array(stride(from: 8.0, through: 22.0, by: 1.0)))
            r.hr = Fx.heartRate(offset, from: 7, to: 23, bpm: { _ in 62 })
            days.append(r)
        }
        var today = DayRecord(day: Fx.day(0))
        today.motion = Fx.motion(0, walksAt: [8, 14])
        today.hr = Fx.heartRate(0, from: 7, to: 15, bpm: { _ in 62 })
        days.append(today)

        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: Fx.summaries(), recentDays: days))
        let insight = try #require(insights.first { $0.id == "sedentary-\(Fx.key(Fx.day(0)))" })
        #expect((insight.marker?.duration ?? 0) >= 5 * 3600)
        #expect(insight.group == .today)
    }

    @Test func workoutRecapSummarisesHeartRate() throws {
        var record = DayRecord(day: Fx.day(0))
        let run = Workout(interval: DateInterval(start: Fx.at(0, 10), duration: 1800), name: "Outdoor run")
        record.workouts = [run]
        record.hr = Fx.heartRate(0, from: 9.75, to: 10.5, every: 1, bpm: { _ in 150 })
            + Fx.heartRate(0, from: 10.5 + 1.0 / 60, to: 10.75, every: 1, bpm: { _ in 100 })
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: Fx.summaries(), recentDays: [record]))
        let insight = try #require(insights.first { $0.id == "workout-\(Fx.key(run.interval.start))" })
        #expect(insight.marker == run.interval)
        #expect(insight.summary.contains("averaging **150 bpm**"))
        #expect(insight.lane == .movement)
    }

    @Test func higherSleepingHeartRateIsReported() {
        let days: [DayRecord] = (0...9).reversed().map { offset in
            var r = DayRecord(day: Fx.day(offset))
            r.hr = Fx.heartRate(offset, from: 0, to: 6.2, every: 10, bpm: { i in offset == 0 ? 60 : (i % 2 == 0 ? 52 : 53) })
            return r
        }
        let ids = Fx.ids(Fx.summaries(), days: days)
        #expect(ids.contains("sleeping-hr-\(Fx.key(Fx.day(0)))"))
        #expect(!ids.contains("sleeping-hr-\(Fx.key(Fx.day(1)))"))
    }
}

// MARK: - Patterns

@MainActor
struct PatternTests {
    @Test func lateWorkoutsBeforeShorterNights() throws {
        let lateDays: Set = [12, 9, 6]
        let days: [DayRecord] = (1...12).reversed().map { offset in
            var r = DayRecord(day: Fx.day(offset))
            if lateDays.contains(offset) {
                r.workouts = [Workout(interval: DateInterval(start: Fx.at(offset, 20.5), duration: 3600), name: "Run")]
            }
            return r
        }
        let summaries = Fx.summaries { offset, s in
            let afterLate = lateDays.contains(offset + 1)
            s.night = Fx.night(endingOn: Fx.day(offset), hours: afterLate ? 6 : 7.5)
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: days))
        let insight = try #require(insights.first { $0.id == "late-workout-sleep" })
        #expect(insight.title == "Late workouts, shorter sleep")
        guard case .comparison(let ev) = insight.evidence else {
            Issue.record("Expected comparison evidence")
            return
        }
        #expect(ev.points.filter(\.inFirstGroup).count == 3)
    }

    @Test func activeDaysBeforeLongerNights() throws {
        let summaries = Fx.summaries(31) { offset, s in
            s.steps = offset % 2 == 0 ? 12_000 : 5_000
            s.night = Fx.night(endingOn: Fx.day(offset), hours: (offset + 1) % 2 == 0 ? 8 : 6.5)
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: []))
        let insight = try #require(insights.first { $0.id == "active-day-sleep" })
        #expect(insight.title == "Active days, longer sleep")
    }

    @Test func shortSleepStreak() throws {
        let summaries = Fx.summaries(45) { offset, s in
            s.night = Fx.night(endingOn: Fx.day(offset), hours: offset <= 3 ? 6 : 7)
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: []))
        let insight = try #require(insights.first { $0.id == "sleep-streak" })
        #expect(insight.title == "4 short nights in a row")
        #expect(insight.group == .today)
    }

    @Test func activeStepsStreakIgnoresToday() throws {
        let summaries = Fx.summaries(45) { offset, s in
            s.steps = offset == 0 ? 2_000 : (offset <= 5 ? 10_000 : 8_000)
        }
        let insights = InsightEngine.insights(for: EngineInput(now: Fx.now, calendar: Fx.calendar, summaries: summaries, recentDays: []))
        let insight = try #require(insights.first { $0.id == "steps-streak" })
        #expect(insight.title == "5 active days in a row")
    }
}
