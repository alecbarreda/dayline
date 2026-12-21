import Foundation
import Testing
@testable import Dayline_App

@MainActor
private enum Fixture {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    static func day(_ offset: Int, from base: Date? = nil) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: base ?? date(2026, 10, 28))!
    }

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// A still day: awake 08:00–22:00, heart rate cycling 62–70 every 5 minutes.
    static func stillDay(_ day: Date, spikeAt hour: Double? = nil, spikeBPM: Double = 92,
                         spikeMinutes: Int = 8, spikeMotion: MotionKind = .stationary) -> DayRecord {
        var rec = DayRecord(day: day)
        let spike = hour.map { DateInterval(start: day.addingTimeInterval($0 * 3600), duration: Double(spikeMinutes * 60)) }

        if let spike, spikeMotion != .stationary {
            rec.motion = [
                MotionSegment(interval: DateInterval(start: day, end: spike.start), kind: .stationary),
                MotionSegment(interval: spike, kind: spikeMotion),
                MotionSegment(interval: DateInterval(start: spike.end, end: day.addingTimeInterval(86_400)), kind: .stationary)
            ]
        } else {
            rec.motion = [MotionSegment(interval: DateInterval(start: day, duration: 86_400), kind: .stationary)]
        }

        for i in stride(from: 8 * 3600, to: 22 * 3600, by: 300) {
            let t = day.addingTimeInterval(Double(i))
            if let spike, spike.contains(t) || t.timeIntervalSince(spike.end) < 600 && t > spike.start { continue }
            rec.hr.append(HRSample(date: t, bpm: 62 + Double((i / 300) % 9)))
        }
        if let spike {
            for k in 0..<spikeMinutes {
                rec.hr.append(HRSample(date: spike.start.addingTimeInterval(Double(k * 60)), bpm: spikeBPM))
            }
            rec.hr.sort { $0.date < $1.date }
        }
        return rec
    }

    static func night(endingOn day: Date, hours: Double, bedtimeMinutes: Double = -30) -> NightSummary {
        let bed = day.addingTimeInterval(bedtimeMinutes * 60)
        return NightSummary(bedtime: bed, wake: bed.addingTimeInterval(hours * 3600), asleep: hours * 3600,
                            deep: 3600, core: hours * 3600 - 5400, rem: 1800, awake: 600)
    }
}

@MainActor
struct StatsTests {
    @Test func percentileInterpolates() {
        #expect(Stats.percentile([1, 2, 3, 4, 5], 0.5) == 3)
        #expect(Stats.percentile([10, 20], 0.25) == 12.5)
        #expect(Stats.percentile([], 0.5) == nil)
        #expect(Stats.median([3, 1, 2]) == 2)
    }

    @Test func formatting() {
        #expect(Format.duration(5 * 3600 + 40 * 60) == "5h 40m")
        #expect(Format.duration(52 * 60) == "52m")
        #expect(Format.duration(7 * 3600) == "7h")
        #expect(Format.clock(minutes: -10) == "23:50")
        #expect(Format.clock(minutes: 30) == "00:30")
        #expect(Format.clock12(minutes: 30) == "12:30 AM")
        #expect(Format.clock12(minutes: -10) == "11:50 PM")
    }
}

@MainActor
struct ActivationTests {
    let days = (1...7).map { Fixture.stillDay(Fixture.day($0)) }

    @Test func seatedRangeComesFromStillAwakeSamples() throws {
        let range = try #require(InsightEngine.seatedRange(days))
        #expect(range.lowerBound >= 62 && range.lowerBound <= 64)
        #expect(range.upperBound >= 68 && range.upperBound <= 70)
    }

    @Test func detectsSustainedRiseWhileStill() throws {
        let seated = try #require(InsightEngine.seatedRange(days))
        let today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1)
        let found = InsightEngine.activations(in: today, seated: seated)
        #expect(found.count == 1)
        #expect(found.first?.peak.bpm == 92)
        #expect((found.first?.interval.duration ?? 0) >= 5 * 60)
    }

    @Test func ignoresRiseWhileWalking() throws {
        let seated = try #require(InsightEngine.seatedRange(days))
        let today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1, spikeMotion: .walking)
        #expect(InsightEngine.activations(in: today, seated: seated).isEmpty)
    }

    @Test func ignoresShortBlips() throws {
        let seated = try #require(InsightEngine.seatedRange(days))
        let today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1, spikeMinutes: 3)
        #expect(InsightEngine.activations(in: today, seated: seated).isEmpty)
    }

    @Test func ignoresRiseInLoudPlace() throws {
        let seated = try #require(InsightEngine.seatedRange(days))
        var today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1)
        let loud = DateInterval(start: Fixture.day(0).addingTimeInterval(14 * 3600), duration: 3600)
        today.sound = [SoundSample(interval: loud, dBA: 86)]
        #expect(InsightEngine.activations(in: today, seated: seated).isEmpty)
    }

    @Test func notEnoughHistoryMeansNoRange() {
        #expect(InsightEngine.seatedRange([DayRecord(day: Fixture.day(0))]) == nil)
    }
}

@MainActor
struct SleepTests {
    private func summaries(shortHigher: Int, shortNotHigher: Int) -> [DailySummary] {
        (0..<30).reversed().map { offset in
            let day = Fixture.day(offset)
            let isHigherShort = offset < shortHigher * 2 && offset % 2 == 0
            let isPlainShort = !isHigherShort && offset >= 20 && offset < 20 + shortNotHigher
            let hours = isHigherShort || isPlainShort ? 5.5 : 7.0
            return DailySummary(day: day, restingHR: isHigherShort ? 60 : 52, night: Fixture.night(endingOn: day, hours: hours))
        }
    }

    @Test func shortNightsFollowedByHigherRestingHR() throws {
        let ev = try #require(InsightEngine.shortSleepEvidence(summaries(shortHigher: 3, shortNotHigher: 1)))
        #expect(ev.shortCount == 4)
        #expect(ev.higherCount == 3)
        #expect(ev.usualRHR == 52)
        #expect(ev.lastNight?.isShort == true)
    }

    @Test func noInsightWhenShortNightsLookNormal() {
        #expect(InsightEngine.shortSleepEvidence(summaries(shortHigher: 0, shortNotHigher: 4)) == nil)
    }

    @Test func bedtimeDriftIsReported() throws {
        let rows = (0..<14).reversed().map { offset in
            let day = Fixture.day(offset)
            return DailySummary(day: day, night: Fixture.night(endingOn: day, hours: 7, bedtimeMinutes: offset >= 7 ? -10 : 30))
        }
        let input = EngineInput(now: Fixture.date(2026, 10, 28, 18), calendar: Fixture.calendar, summaries: rows, recentDays: [])
        let insight = try #require(InsightEngine.bedtimeInsight(input))
        #expect(insight.title == "Bedtime is drifting later")
        #expect(insight.summary.contains("11:50 PM"))
        #expect(insight.summary.contains("12:30 AM"))
    }

    @Test func nightsAreGroupedByWakeDayAndNapsIgnored() {
        let base = Fixture.date(2026, 10, 28)
        let segments = [
            SleepSegment(interval: DateInterval(start: base.addingTimeInterval(-1800), duration: 3 * 3600), stage: .core),
            SleepSegment(interval: DateInterval(start: base.addingTimeInterval(9000), duration: 600), stage: .awake),
            SleepSegment(interval: DateInterval(start: base.addingTimeInterval(9600), duration: 3 * 3600), stage: .deep),
            SleepSegment(interval: DateInterval(start: base.addingTimeInterval(14 * 3600), duration: 3600), stage: .core)
        ]
        let nights = NightSummary.nights(from: segments, calendar: Fixture.calendar)
        #expect(nights.count == 1)
        let night = nights[base]
        #expect(night?.asleep == TimeInterval(21_600))
        #expect(night?.awake == 600)
        #expect(night?.bedtimeMinutes(calendar: Fixture.calendar) == -30)
    }
}

@MainActor
struct SampleDataTests {
    private func input(lanes: Set<Lane> = Set(Lane.allCases)) async throws -> EngineInput {
        let now = Fixture.date(2026, 10, 28, 18, 30)
        let source = SampleDataSource(now: now, calendar: Fixture.calendar)
        let today = Fixture.calendar.startOfDay(for: now)
        let summaries = try await source.summaries(endingOn: today, count: 90)
        var days: [DayRecord] = []
        for back in (0..<14).reversed() {
            days.append(try await source.dayRecord(for: Fixture.day(back, from: today)))
        }
        return EngineInput(now: now, calendar: Fixture.calendar, summaries: summaries, recentDays: days, enabledLanes: lanes)
    }

    @Test func sampleDataProducesEachCoreObservation() async throws {
        let ids = InsightEngine.insights(for: try await input()).map(\.id)
        #expect(ids.contains { $0.hasPrefix("activation-") })
        #expect(ids.contains("short-sleep"))
        #expect(ids.contains("loud-evenings"))
        #expect(ids.contains("bedtime"))
    }

    @Test func declinedSoundHidesNoiseInsights() async throws {
        let ids = InsightEngine.insights(for: try await input(lanes: [.heart, .movement, .sleep])).map(\.id)
        #expect(!ids.contains("loud-evenings"))
        #expect(ids.contains("short-sleep"))
    }

    @Test func declinedHeartHidesHeartInsights() async throws {
        let insights = InsightEngine.insights(for: try await input(lanes: [.movement, .sound, .sleep]))
        #expect(insights.allSatisfy { $0.lane != .heart })
        #expect(!insights.contains { $0.id == "short-sleep" || $0.id == "loud-evenings" || $0.id.hasPrefix("activation-") })
    }

    @Test func sampleDataProducesExtendedInferences() async throws {
        let ids = InsightEngine.insights(for: try await input()).map(\.id)
        #expect(ids.contains("recurring-activation"))
        #expect(ids.contains("recovery"))
        #expect(ids.contains("sleep-activity"))
    }

    @Test func nothingIsRecordedAfterNow() async throws {
        let now = Fixture.date(2026, 10, 28, 9, 15)
        let source = SampleDataSource(now: now, calendar: Fixture.calendar)
        let record = try await source.dayRecord(for: now)
        #expect(record.hr.allSatisfy { $0.date <= now })
        #expect(record.sound.allSatisfy { $0.interval.end <= now })
    }

    @Test func trendsUsePersonalRange() async throws {
        let engineInput = try await input()
        let series = try #require(InsightEngine.trend(.restingHR, summaries: engineInput.summaries, window: 30, now: engineInput.now, calendar: Fixture.calendar))
        #expect(series.points.count == 30)
        #expect(series.usual.lowerBound <= series.usual.upperBound)
        #expect(series.scale.lowerBound <= series.usual.lowerBound)
        #expect(series.caption.hasPrefix("Up about"))
    }
}

@MainActor
struct ContextTests {
    let history = (1...7).map { Fixture.stillDay(Fixture.day($0)) }

    @Test func sustainedRiseWhileStillIsPossibleArousal() throws {
        let seated = try #require(InsightEngine.seatedRange(history))
        let today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1)
        let ctx = InsightEngine.dayContext(today, seated: seated, until: today.interval.end)
        #expect(ctx.sustainedStillRises >= 7 * 60)
        #expect(ctx.physicalActivation == 0)
    }

    @Test func riseWhileWalkingIsPhysicalActivation() throws {
        let seated = try #require(InsightEngine.seatedRange(history))
        let today = Fixture.stillDay(Fixture.day(0), spikeAt: 14.1, spikeMotion: .walking)
        let ctx = InsightEngine.dayContext(today, seated: seated, until: today.interval.end)
        #expect(ctx.physicalActivation >= 7 * 60)
        #expect(ctx.sustainedStillRises == 0)
        #expect(ctx.active == 8 * 60)
    }

    @Test func stillTimeExcludesSleep() {
        let day = Fixture.day(0)
        var rec = DayRecord(day: day)
        rec.motion = [MotionSegment(interval: DateInterval(start: day, duration: 86_400), kind: .stationary)]
        rec.sleep = [SleepSegment(interval: DateInterval(start: day, duration: 7 * 3600), stage: .core)]
        let ctx = InsightEngine.dayContext(rec, seated: nil, until: rec.interval.end)
        #expect(ctx.still == 17 * 3600)
        #expect(ctx.longestStill?.duration == TimeInterval(61_200))
    }

    @Test func recoveryIsTheOneMinuteDrop() {
        let day = Fixture.day(0)
        let runEnd = day.addingTimeInterval(18.5 * 3600)
        var rec = DayRecord(day: day)
        rec.motion = [
            MotionSegment(interval: DateInterval(start: day.addingTimeInterval(18 * 3600), end: runEnd), kind: .running),
            MotionSegment(interval: DateInterval(start: runEnd, duration: 3600), kind: .stationary)
        ]
        rec.hr = [
            HRSample(date: runEnd.addingTimeInterval(-120), bpm: 142),
            HRSample(date: runEnd.addingTimeInterval(-30), bpm: 150),
            HRSample(date: runEnd.addingTimeInterval(55), bpm: 120),
            HRSample(date: runEnd.addingTimeInterval(150), bpm: 104)
        ]
        let found = InsightEngine.recoveries(in: rec)
        #expect(found.count == 1)
        #expect(found.first?.drop == 30)
    }

    @Test func bedtimeVariabilityTracksIrregularNights() {
        let steady = (0..<10).reversed().map { DailySummary(day: Fixture.day($0), night: Fixture.night(endingOn: Fixture.day($0), hours: 7, bedtimeMinutes: -30)) }
        let irregular = (0..<10).reversed().map { DailySummary(day: Fixture.day($0), night: Fixture.night(endingOn: Fixture.day($0), hours: 7, bedtimeMinutes: $0 % 2 == 0 ? -90 : 30)) }
        let a = InsightEngine.bedtimeVariability(steady, window: 3, calendar: Fixture.calendar)
        let b = InsightEngine.bedtimeVariability(irregular, window: 3, calendar: Fixture.calendar)
        #expect(a.count == 3 && a.allSatisfy { $0.value == 0 })
        #expect(b.allSatisfy { $0.value > 55 })
    }

    @Test func shortNightsFollowedByFewerSteps() throws {
        let rows = (0..<30).reversed().map { offset in
            let short = offset % 7 == 3
            return DailySummary(day: Fixture.day(offset), steps: short ? 6000 : 9000,
                                night: Fixture.night(endingOn: Fixture.day(offset), hours: short ? 5.5 : 7.2))
        }
        let ev = try #require(InsightEngine.sleepActivityEvidence(rows, now: Fixture.date(2026, 10, 28, 18), calendar: Fixture.calendar))
        #expect(ev.shortSteps == 6000)
        #expect(ev.otherSteps == 9000)
    }

    @Test func subtractSplitsIntervals() {
        let base = Fixture.day(0)
        let pieces = InsightEngine.subtract(DateInterval(start: base, duration: 10), [DateInterval(start: base.addingTimeInterval(3), duration: 2)])
        #expect(pieces.map(\.duration) == [3, 5])
    }
}
