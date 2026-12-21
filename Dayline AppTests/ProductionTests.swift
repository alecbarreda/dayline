import Foundation
import Testing
@testable import Dayline_App

@MainActor
private enum Make {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    static let base = date(2026, 12, 2)

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: base)!
    }

    static func insight(_ id: String, group: Insight.Group, date: Date, marker: DateInterval? = nil) -> Insight {
        let series = TrendSeries(metric: .steps, points: [], current: 0, usual: 0...1, scale: 0...1, caption: "")
        return Insight(id: id, kind: .measured, lane: .movement, date: date, stamp: "", group: group,
                       title: id, sheetTitle: id, summary: "**\(id)**", footnote: "", detail: "", measured: [],
                       method: "", caveat: "", evidence: .trend(series), marker: marker)
    }

    static func night(endingOn day: Date, hours: Double) -> NightSummary {
        let bed = day.addingTimeInterval(-30 * 60)
        return NightSummary(bedtime: bed, wake: bed.addingTimeInterval(hours * 3600), asleep: hours * 3600,
                            deep: 3600, core: hours * 3600 - 5400, rem: 1800, awake: 600)
    }

    static func sampleInput(now: Date) async throws -> (EngineInput, [DayRecord]) {
        let source = SampleDataSource(now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let summaries = try await source.summaries(endingOn: today, count: 90)
        var days: [DayRecord] = []
        for back in (0..<14).reversed() {
            days.append(try await source.dayRecord(for: calendar.date(byAdding: .day, value: -back, to: today)!))
        }
        return (EngineInput(now: now, calendar: calendar, summaries: summaries, recentDays: days), days)
    }
}

// MARK: - Beta feedback: Today's count must agree with Insights

@MainActor
struct ObservationCountTests {
    let now = Make.date(2026, 12, 2, 15, 0)

    @Test func todayCountsUnmarkedObservationsFromTheTodayGroup() {
        let insights = [
            Make.insight("short-sleep", group: .today, date: Make.day(0)),
            Make.insight("bedtime", group: .thisWeek, date: Make.day(0)),
            Make.insight("steps-change", group: .thisWeek, date: Make.day(1))
        ]
        let today = InsightEngine.observations(on: Make.day(0), in: insights, now: now, calendar: Make.calendar)
        #expect(today.map(\.id) == ["short-sleep"])
    }

    @Test func pastDayCountsWhatIsDatedOrMarkedThere() {
        let yesterday = Make.day(1)
        let insights = [
            Make.insight("steps-change", group: .thisWeek, date: yesterday),
            Make.insight("loud", group: .thisWeek, date: Make.day(3),
                         marker: DateInterval(start: yesterday.addingTimeInterval(20 * 3600), duration: 1800)),
            Make.insight("other", group: .thisWeek, date: Make.day(4))
        ]
        let ids = InsightEngine.observations(on: yesterday, in: insights, now: now, calendar: Make.calendar).map(\.id)
        #expect(Set(ids) == ["steps-change", "loud"])
    }

    @Test func sampleDayCountsAddUpToTheInsightsTab() async throws {
        let (input, _) = try await Make.sampleInput(now: now)
        let insights = InsightEngine.insights(for: input)
        let today = InsightEngine.observations(on: now, in: insights, now: now, calendar: Make.calendar)
        let week = insights.filter { $0.group == .thisWeek }
        let earlier = insights.filter { $0.group == .earlier }
        #expect(today.count + week.count + earlier.count == insights.count)
        #expect(!insights.isEmpty)
    }
}

// MARK: - Beta feedback: early-day empty state

@MainActor
struct EarlyDayTests {
    @Test func earlyMorningIsFlagged() async throws {
        let now = Make.date(2026, 12, 2, 7, 15)
        let (input, days) = try await Make.sampleInput(now: now)
        let progress = InsightEngine.progress(record: days.last, summary: input.summaries.last, now: now, calendar: Make.calendar)
        #expect(progress.isEarly)
        #expect(progress.hasAnyData)
    }

    @Test func afternoonIsNotEarly() async throws {
        let now = Make.date(2026, 12, 2, 16, 0)
        let (input, days) = try await Make.sampleInput(now: now)
        let progress = InsightEngine.progress(record: days.last, summary: input.summaries.last, now: now, calendar: Make.calendar)
        #expect(!progress.isEarly)
        #expect((progress.awakeFor ?? 0) > 3 * 3600)
    }

    @Test func pastDaysAreNeverEarly() {
        let record = DayRecord(day: Make.day(3))
        let progress = InsightEngine.progress(record: record, summary: nil, now: Make.date(2026, 12, 2, 7, 0), calendar: Make.calendar)
        #expect(!progress.isEarly)
        #expect(!progress.hasAnyData)
    }

    @Test func nothingYetTodayIsEarly() {
        let record = DayRecord(day: Make.day(0))
        let progress = InsightEngine.progress(record: record, summary: nil, now: Make.date(2026, 12, 2, 2, 0), calendar: Make.calendar)
        #expect(progress.isEarly)
        #expect(progress.awakeFor == nil)
    }
}

// MARK: - Ribbon readout

@MainActor
struct SnapshotTests {
    let day = Make.day(0)

    private var record: DayRecord {
        var r = DayRecord(day: day)
        r.hr = [HRSample(date: day.addingTimeInterval(10 * 3600), bpm: 70),
                HRSample(date: day.addingTimeInterval(10 * 3600 + 300), bpm: 90)]
        r.motion = [MotionSegment(interval: DateInterval(start: day.addingTimeInterval(9 * 3600), duration: 7200), kind: .walking)]
        r.sound = [SoundSample(interval: DateInterval(start: day.addingTimeInterval(10 * 3600), duration: 600), dBA: 72)]
        r.sleep = [SleepSegment(interval: DateInterval(start: day.addingTimeInterval(2 * 3600), duration: 3600), stage: .deep)]
        return r
    }

    @Test func picksTheNearestReadings() {
        let snap = record.snapshot(at: day.addingTimeInterval(10 * 3600 + 200))
        #expect(snap.heartRate?.bpm == 90)
        #expect(snap.motion == .walking)
        #expect(snap.sound == 72)
        #expect(snap.sleep == nil)
    }

    @Test func farFromAnyReadingIsEmpty() {
        let snap = record.snapshot(at: day.addingTimeInterval(18 * 3600))
        #expect(snap.heartRate == nil)
        #expect(snap.sound == nil)
        #expect(snap.isEmpty)
    }

    @Test func reportsSleepStage() {
        let snap = record.snapshot(at: day.addingTimeInterval(2.5 * 3600))
        #expect(snap.sleep == .deep)
        #expect(RibbonReadout.value(.sleep, snap, enabledLanes: Set(Lane.allCases)) == "Deep")
        #expect(RibbonReadout.value(.heart, snap, enabledLanes: [.sleep]) == "Off")
    }
}

// MARK: - Lane detail numbers

@MainActor
struct DayStatsTests {
    let day = Make.day(0)

    private func sample(_ minute: Double, _ length: Double, _ level: Double) -> SoundSample {
        SoundSample(interval: DateInterval(start: day.addingTimeInterval(minute * 60), duration: length * 60), dBA: level)
    }

    @Test func equivalentLevelWeightsEnergy() throws {
        #expect(abs(try #require(DayStats.equivalentLevel([sample(0, 10, 80), sample(10, 10, 80)])) - 80) < 0.001)
        let mixed = try #require(DayStats.equivalentLevel([sample(0, 10, 70), sample(10, 10, 90)]))
        #expect(abs(mixed - 87.03) < 0.05)
        #expect(DayStats.equivalentLevel([]) == nil)
    }

    @Test func loudStretchesMergeShortGapsAndDropBlips() {
        let samples = [sample(0, 3, 85), sample(4, 3, 84), sample(60, 2, 90), sample(90, 10, 60)]
        let stretches = DayStats.loudStretches(samples)
        #expect(stretches.count == 1)
        #expect(stretches.first?.duration == 7 * 60)
    }

    @Test func stillTimeLeavesOutSleep() {
        var record = DayRecord(day: day)
        record.motion = [MotionSegment(interval: DateInterval(start: day, duration: 10 * 3600), kind: .stationary)]
        record.sleep = [SleepSegment(interval: DateInterval(start: day, duration: 7 * 3600), stage: .core)]
        let stats = DayStats.movement(record, until: day.addingTimeInterval(86_400))
        #expect(stats.time[.stationary] == 3 * 3600)
        #expect(stats.onTheMove == 0)
    }
}

// MARK: - Weekly summary

@MainActor
struct WeeklySummaryTests {
    let now = Make.date(2026, 12, 2, 12, 0)

    private func summaries(thisWeekSleep: Double, lastWeekSleep: Double) -> [DailySummary] {
        (0..<14).reversed().map { offset in
            let day = Make.day(offset)
            let hours = offset < 7 ? thisWeekSleep : lastWeekSleep
            let steps: Double = offset == 0 ? 1_000 : (offset == 2 ? 12_000 : 8_000)
            return DailySummary(day: day, restingHR: offset < 7 ? 58 : 54, steps: steps,
                                night: Make.night(endingOn: day, hours: hours), loudMinutes: 10)
        }
    }

    @Test func needsThreeDaysOfData() {
        let few = (0..<2).map { DailySummary(day: Make.day($0), steps: 5000) }
        #expect(WeeklyReport.make(summaries: few, recentDays: [], insights: [], endingOn: Make.day(0), now: now, calendar: Make.calendar) == nil)
    }

    @Test func comparesWithTheWeekBefore() throws {
        let week = try #require(WeeklyReport.make(summaries: summaries(thisWeekSleep: 6, lastWeekSleep: 7), recentDays: [],
                                                  insights: [], endingOn: Make.day(0), now: now, calendar: Make.calendar))
        #expect(week.days.count == 7)
        #expect(week.averageSleep == 6 * 3600)
        let sleepRow = try #require(week.rows.first { $0.lane == .sleep })
        #expect(sleepRow.change == "−1h")
        #expect(week.highlights.contains { $0.contains("1h less than the week before") })
        #expect(week.highlights.contains { $0.contains("4 bpm higher") })
    }

    @Test func todaysPartialStepsAreLeftOutOfTheAverage() throws {
        let week = try #require(WeeklyReport.make(summaries: summaries(thisWeekSleep: 7, lastWeekSleep: 7), recentDays: [],
                                                  insights: [], endingOn: Make.day(0), now: now, calendar: Make.calendar))
        #expect(week.averageSteps == (8_000 * 5 + 12_000) / 6)
        #expect(week.days.last?.isPartial == true)
        #expect(week.workouts == nil)
    }

    @Test func collectsObservationsInsideTheWeek() throws {
        let insights = [
            Make.insight("in", group: .thisWeek, date: Make.day(3)),
            Make.insight("out", group: .thisWeek, date: Make.day(9))
        ]
        let week = try #require(WeeklyReport.make(summaries: summaries(thisWeekSleep: 7, lastWeekSleep: 7), recentDays: [],
                                                  insights: insights, endingOn: Make.day(0), now: now, calendar: Make.calendar))
        #expect(week.observations.map(\.id) == ["in"])
    }
}

// MARK: - Notification bookkeeping

@MainActor
struct NotificationTrackerTests {
    @Test func onlyUnannouncedTodayObservationsAreNew() {
        let today = Make.insight("activation-1", group: .today, date: Make.day(0))
        let seenToday = Make.insight("short-sleep", group: .today, date: Make.day(0))
        let week = Make.insight("bedtime", group: .thisWeek, date: Make.day(0))
        let seen: Set = [ObservationTracker.key(for: seenToday, calendar: Make.calendar)]
        let fresh = ObservationTracker.unseen([today, seenToday, week], seen: seen, calendar: Make.calendar)
        #expect(fresh.map(\.id) == ["activation-1"])
    }

    @Test func sameRuleOnAnotherDayIsNewAgain() {
        let monday = Make.insight("short-sleep", group: .today, date: Make.day(2))
        let wednesday = Make.insight("short-sleep", group: .today, date: Make.day(0))
        #expect(ObservationTracker.key(for: monday, calendar: Make.calendar) != ObservationTracker.key(for: wednesday, calendar: Make.calendar))
    }

    @Test func oldKeysArePruned() {
        let recent = ObservationTracker.key(for: Make.insight("a", group: .today, date: Make.day(1)), calendar: Make.calendar)
        let old = ObservationTracker.key(for: Make.insight("b", group: .today, date: Make.day(45)), calendar: Make.calendar)
        #expect(ObservationTracker.pruned([recent, old, "garbage"], now: Make.base) == [recent])
    }

    @Test func notificationTextDropsMarkdown() {
        #expect(NotificationService.plain("About **12 bpm** above") == "About 12 bpm above")
    }
}
