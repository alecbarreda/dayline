import Foundation

/// Deterministic, realistic data for the simulator and for demoing without a Watch.
/// It produces raw samples only; every insight is still computed by `InsightEngine`.
final class SampleDataSource: WellnessSource {
    let isSample = true
    let now: Date
    let calendar: Calendar

    private let today: Date
    private let activationOffset: Int
    private let loudOffsets: Set<Int> = [1, 3, 6]
    private let shortNights: Set<Int> = [0, 3, 7, 10, 19, 26, 41, 55, 70, 84]
    private let shortWithoutLift: Set<Int> = [7]
    private var records: [Int: DayRecord] = [:]

    init(now: Date = .now, calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(bySettingHour: 14, minute: 50, second: 0, of: now) ?? now
        activationOffset = now >= cutoff ? 0 : 1
    }

    // MARK: WellnessSource

    func summaries(endingOn day: Date, count: Int) async throws -> [DailySummary] {
        let end = offset(of: day)
        return (end..<(end + count)).reversed().map(summary)
    }

    func dayRecord(for day: Date) async throws -> DayRecord {
        record(offset(of: day))
    }

    func statuses() async -> [SourceKind: SourceStatus] {
        var result = Dictionary(uniqueKeysWithValues: SourceKind.allCases.map { ($0, SourceStatus.on) })
        return result
    }

    // MARK: Plan

    private func offset(of day: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day ?? 0
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: today)!
    }

    private func rng(_ offset: Int, _ salt: UInt64) -> SeededGenerator {
        SeededGenerator(seed: UInt64(bitPattern: Int64(offset)) &* 1_000_003 &+ salt)
    }

    private func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        day(offset).addingTimeInterval(Double(hour * 3600 + minute * 60))
    }

    /// Bedtime (minutes from midnight of the wake day) and minutes asleep for the night ending on `offset`.
    private func nightPlan(_ offset: Int) -> (bed: Double, asleep: Double) {
        var g = rng(offset, 1)
        let weekend = calendar.isDateInWeekend(day(offset))
        let drift = offset < 14 ? -20 + 70 * Double(13 - offset) / 13 : -20
        var bed = drift + Double.random(in: -10...10, using: &g) + (weekend ? 30 : 0)
        var asleep = weekend ? Double.random(in: 420...450, using: &g) : Double.random(in: 365...392, using: &g)
        if shortNights.contains(offset) {
            asleep = offset == 0 ? 340 : Double.random(in: 330...352, using: &g)
            bed = max(bed, 15)
        }
        return (bed, asleep)
    }

    private func nightSegments(_ offset: Int) -> [SleepSegment] {
        let plan = nightPlan(offset)
        var g = rng(offset, 2)
        var t = day(offset).addingTimeInterval(plan.bed * 60)
        var remaining = plan.asleep
        var segments: [SleepSegment] = []
        var cycle = 0.0

        func add(_ stage: SleepStage, _ minutes: Double) {
            guard minutes >= 1 else { return }
            segments.append(SleepSegment(interval: DateInterval(start: t, duration: minutes * 60), stage: stage))
            t += minutes * 60
        }

        while remaining > 1 {
            let length = min(remaining, Double.random(in: 85...100, using: &g))
            let deep = length * max(0.04, 0.24 - cycle * 0.06)
            let rem = length * min(0.34, 0.12 + cycle * 0.06)
            let core = length - deep - rem
            add(.core, core * 0.5)
            add(.deep, deep)
            add(.core, core * 0.5)
            add(.rem, rem)
            remaining -= length
            if remaining > 1, cycle > 0, Bool.random(using: &g) {
                add(.awake, Double.random(in: 2...6, using: &g))
            }
            cycle += 1
        }
        return segments
    }

    private func restingHR(_ offset: Int) -> Double {
        var g = rng(offset, 3)
        var value = 51 + (offset < 30 ? 4 * Double(30 - offset) / 30 : 0) + Double.random(in: -1.2...1.2, using: &g)
        if shortNights.contains(offset), !shortWithoutLift.contains(offset) {
            value += Double.random(in: 6...7.5, using: &g)
        }
        return value.rounded()
    }

    private func summary(_ offset: Int) -> DailySummary {
        var g = rng(offset, 4)
        let weekend = calendar.isDateInWeekend(day(offset))
        let nights = NightSummary.nights(from: nightSegments(offset), calendar: calendar)

        var steps = weekend ? Double.random(in: 6600...8200, using: &g) : Double.random(in: 8400...10_600, using: &g)
        if offset == 0 {
            let wake = nights.values.first?.wake ?? at(0, 7)
            steps *= min(max(now.timeIntervalSince(wake) / (15 * 3600), 0), 1)
        }
        if shortNights.contains(offset) { steps = max(steps - 1800, 0) }
        var flights = Double.random(in: 4...14, using: &g)
        if offset == 0 { flights *= min(max(now.timeIntervalSince(at(0, 7)) / (15 * 3600), 0), 1) }
        let walkingHR = 97 + (offset < 30 ? 3 * Double(30 - offset) / 30 : 0) + Double.random(in: -2...2, using: &g)

        let hrv = offset < 5 ? Double.random(in: 34...39, using: &g) : Double.random(in: 41...52, using: &g)
        let pace = (offset < 30 ? 3.1 : 3.2) + Double.random(in: -0.05...0.05, using: &g)

        let loud: Double
        let phones: Double
        var recovery: Double?
        if offset < 14 {
            let rec = record(offset)
            loud = rec.sound.filter { $0.dBA >= 80 }.reduce(0) { $0 + $1.interval.duration } / 60
            phones = rec.headphones.filter { $0.dBA >= 80 }.reduce(0) { $0 + $1.interval.duration } / 60
            recovery = Stats.mean(InsightEngine.recoveries(in: rec).map(\.drop))
        } else {
            loud = Double.random(in: 4...20, using: &g).rounded()
            phones = offset % 4 == 1 ? Double.random(in: 10...20, using: &g).rounded() : 0
            if offset % 3 == 2 { recovery = Double.random(in: 38...45, using: &g).rounded() }
        }

        return DailySummary(
            day: day(offset),
            restingHR: restingHR(offset),
            hrv: hrv.rounded(),
            steps: steps.rounded(),
            walkingSpeed: pace,
            night: nights[day(offset)],
            loudMinutes: loud,
            walkingHR: walkingHR.rounded(),
            distance: steps / 2200,
            flights: flights.rounded(),
            hrRecovery: recovery,
            headphoneLoudMinutes: phones
        )
    }

    // MARK: Day detail

    private func record(_ offset: Int) -> DayRecord {
        if let cached = records[offset] { return cached }
        let start = day(offset)
        let end = min(start.addingTimeInterval(86_400), now)
        let dayInterval = DateInterval(start: start, end: max(end, start))

        var rec = DayRecord(day: start)
        let nightSegs = nightSegments(offset) + (offset >= 1 ? nightSegments(offset - 1) : [])
        rec.sleep = nightSegs.filter { $0.interval.intersects(dayInterval) && $0.interval.start < now }

        rec.motion = motionPlan(offset).compactMap { seg in
            guard seg.interval.start < end else { return nil }
            return MotionSegment(interval: DateInterval(start: seg.interval.start, end: min(seg.interval.end, end)), kind: seg.kind)
        }
        rec.workouts = rec.motion.filter { $0.kind == .running }.map { Workout(interval: $0.interval, name: "Outdoor run") }
        rec.hr = heartRate(offset, record: rec, end: end)
        rec.sound = sound(offset, record: rec, end: end)
        rec.headphones = headphones(offset, record: rec, end: end)

        if offset > 0 { records[offset] = rec }
        return rec
    }

    private func motionPlan(_ offset: Int) -> [MotionSegment] {
        let weekend = calendar.isDateInWeekend(day(offset))
        var active: [(Date, Double, MotionKind)] = []
        if weekend {
            active = [(at(offset, 10, 30), 50, .walking), (at(offset, 15), 40, .walking)]
        } else {
            active = [
                (at(offset, 7, 40), 12, .walking), (at(offset, 7, 52), 25, .automotive),
                (at(offset, 12, 5), 20, .walking),
                (at(offset, 17, 30), 15, .walking), (at(offset, 17, 45), 25, .automotive)
            ]
        }
        if loudOffsets.contains(offset) {
            active += [(at(offset, 19, 45), 15, .walking), (at(offset, 21, 50), 12, .walking)]
        } else if offset % 3 == 2 {
            active.append((at(offset, 19), 35, .running))
        }

        var segments: [MotionSegment] = []
        var cursor = day(offset)
        for (start, minutes, kind) in active.sorted(by: { $0.0 < $1.0 }) {
            if start > cursor {
                segments.append(MotionSegment(interval: DateInterval(start: cursor, end: start), kind: .stationary))
            }
            let interval = DateInterval(start: start, duration: minutes * 60)
            segments.append(MotionSegment(interval: interval, kind: kind))
            cursor = interval.end
        }
        segments.append(MotionSegment(interval: DateInterval(start: cursor, end: day(offset).addingTimeInterval(86_400)), kind: .stationary))
        return segments
    }

    private func heartRate(_ offset: Int, record rec: DayRecord, end: Date) -> [HRSample] {
        var g = rng(offset, 5)
        let rhr = restingHR(offset)
        let episodeStarts: [Int: (Int, Int)] = [activationOffset: (14, 6), 4: (16, 20), 9: (9, 20), 12: (13, 50)]
        let episode = episodeStarts[offset].map { DateInterval(start: at(offset, $0.0, $0.1), duration: 8 * 60) }
        let denseWindow = episode.map { DateInterval(start: $0.start.addingTimeInterval(-26 * 60), end: $0.start.addingTimeInterval(34 * 60)) }
        let loudEvening = DateInterval(start: at(offset, 20, 5), end: at(offset, 20, 47))
        let isLoudDay = loudOffsets.contains(offset)
        let runs = rec.motion.filter { $0.kind == .running }.map(\.interval)
        let recoveryTau: Double = offset == 2 ? 115 : 80 + Double(offset % 5) * 4

        var samples: [HRSample] = []
        var t = rec.day.addingTimeInterval(Double.random(in: 0...120, using: &g))
        while t < end {
            let asleep = rec.isAsleep(at: t)
            let kind = rec.motion(at: t) ?? .stationary
            var bpm: Double
            var step: Double

            if asleep {
                bpm = rhr + Double.random(in: -1...5, using: &g)
                step = 600
            } else {
                switch kind {
                case .walking: bpm = Double.random(in: 88...104, using: &g); step = 120
                case .running:
                    let left = runs.first { $0.contains(t) }.map { $0.end.timeIntervalSince(t) } ?? 999
                    bpm = left < 180 ? Double.random(in: 144...148, using: &g) : Double.random(in: 132...146, using: &g)
                    step = left < 90 ? 30 : 60
                case .cycling: bpm = Double.random(in: 110...128, using: &g); step = 90
                case .automotive: bpm = Double.random(in: 68...78, using: &g); step = 300
                case .stationary, .unknown:
                    bpm = 67 + Double.random(in: -5...5, using: &g)
                    step = 300
                }
                if let episode, episode.contains(t) {
                    let k = t.timeIntervalSince(episode.start) / 60
                    bpm = 93 - abs(k - 3.5) * 2 + Double.random(in: 0...1.5, using: &g)
                } else if let denseWindow, denseWindow.contains(t), kind == .stationary {
                    bpm = 66 + Double.random(in: -3...3, using: &g)
                }
                if kind == .stationary, let run = runs.first(where: { t >= $0.end && t < $0.end.addingTimeInterval(300) }) {
                    let dt = t.timeIntervalSince(run.end)
                    bpm = 67 + (146 - 67) * exp(-dt / recoveryTau) + Double.random(in: -1...1, using: &g)
                    step = 30
                }
                if isLoudDay, loudEvening.contains(t), kind != .running {
                    bpm += Double.random(in: 9...13, using: &g)
                }
            }
            if let denseWindow, denseWindow.contains(t) { step = 60 }
            samples.append(HRSample(date: t, bpm: bpm.rounded()))
            t += step + Double.random(in: -20...20, using: &g)
        }
        return samples
    }

    private func sound(_ offset: Int, record rec: DayRecord, end: Date) -> [SoundSample] {
        var g = rng(offset, 6)
        let isLoudDay = loudOffsets.contains(offset)
        let loudStretch = DateInterval(start: at(offset, 20, 5), end: at(offset, 20, 47))
        let lunch = DateInterval(start: at(offset, 12, 10), end: at(offset, 12, 22))

        var samples: [SoundSample] = []
        var t = rec.day
        while t < end {
            let loudNight = isLoudDay && loudStretch.contains(t)
            let length: Double = loudNight || lunch.contains(t) ? 180 : 600
            defer { t += length }
            guard !rec.isAsleep(at: t) else { continue }

            let level: Double
            if loudNight {
                level = Double.random(in: 82...91, using: &g)
            } else if lunch.contains(t) {
                level = offset == 0 ? Double.random(in: 80...83, using: &g) : Double.random(in: 72...82, using: &g)
            } else {
                switch rec.motion(at: t) ?? .stationary {
                case .walking, .running: level = Double.random(in: 62...72, using: &g)
                case .automotive: level = Double.random(in: 66...74, using: &g)
                default: level = Double.random(in: 46...56, using: &g)
                }
            }
            let interval = DateInterval(start: t, end: min(t + length, end))
            if interval.duration > 0 {
                samples.append(SoundSample(interval: interval, dBA: level.rounded()))
            }
        }
        return samples
    }

    private func headphones(_ offset: Int, record rec: DayRecord, end: Date) -> [SoundSample] {
        var g = rng(offset, 7)
        var samples: [SoundSample] = []
        for seg in rec.motion where seg.kind == .automotive || (seg.kind == .walking && seg.interval.duration >= 15 * 60) {
            var t = seg.interval.start
            while t < min(seg.interval.end, end) {
                let loud = offset % 4 == 1 && seg.kind == .automotive
                let level = loud ? Double.random(in: 81...86, using: &g) : Double.random(in: 66...77, using: &g)
                let interval = DateInterval(start: t, end: min(t + 300, seg.interval.end, end))
                samples.append(SoundSample(interval: interval, dBA: level.rounded()))
                t += 300
            }
        }
        return samples
    }
}
