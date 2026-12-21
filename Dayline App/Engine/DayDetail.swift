import Foundation

/// What each sensor recorded at one moment, shown when the user taps the ribbon.
struct MomentSnapshot: Equatable {
    let date: Date
    var heartRate: HRSample?
    var motion: MotionKind?
    var workout: String?
    var sound: Double?
    var headphones: Double?
    var sleep: SleepStage?

    var isEmpty: Bool {
        heartRate == nil && motion == nil && sound == nil && headphones == nil && sleep == nil
    }
}

extension DayRecord {
    /// Readings closest to `date`. Heart rate and sound use the nearest sample within `tolerance`.
    func snapshot(at date: Date, tolerance: TimeInterval = 600) -> MomentSnapshot {
        var snap = MomentSnapshot(date: date)
        if let nearest = hr.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
           abs(nearest.date.timeIntervalSince(date)) <= tolerance {
            snap.heartRate = nearest
        }
        snap.motion = motion(at: date)
        snap.workout = workouts.first { $0.interval.contains(date) }?.name
        snap.sound = Self.level(in: sound, at: date, tolerance: tolerance)
        snap.headphones = Self.level(in: headphones, at: date, tolerance: 0)
        snap.sleep = sleep.first { $0.interval.contains(date) }?.stage
        return snap
    }

    private static func level(in samples: [SoundSample], at date: Date, tolerance: TimeInterval) -> Double? {
        if let hit = samples.first(where: { $0.interval.contains(date) }) { return hit.dBA }
        guard tolerance > 0 else { return nil }
        func distance(_ s: SoundSample) -> TimeInterval {
            min(abs(s.interval.start.timeIntervalSince(date)), abs(s.interval.end.timeIntervalSince(date)))
        }
        guard let nearest = samples.min(by: { distance($0) < distance($1) }), distance(nearest) <= tolerance else { return nil }
        return nearest.dBA
    }
}

// MARK: - Lane summaries for the lane detail sheet

struct HeartDayStats: Equatable {
    let low: Double
    let average: Double
    let high: Double
    let readings: Int
    let aboveSeated: TimeInterval?
}

struct SoundDayStats: Equatable {
    /// Energy-averaged level (LAeq) over the samples.
    let average: Double
    let peak: Double
    let loudMinutes: Double
    let loudStretches: [DateInterval]
    let headphoneLoudMinutes: Double
}

struct MovementDayStats: Equatable {
    let time: [MotionKind: TimeInterval]
    let workouts: [Workout]

    var onTheMove: TimeInterval {
        [MotionKind.walking, .running, .cycling].reduce(0) { $0 + (time[$1] ?? 0) }
    }
}

enum DayStats {
    static func heart(_ record: DayRecord, seated: ClosedRange<Double>?, until end: Date) -> HeartDayStats? {
        let samples = record.hr.filter { $0.date <= end }.sorted { $0.date < $1.date }
        let values = samples.map(\.bpm)
        guard let low = values.min(), let high = values.max(), let mean = Stats.mean(values) else { return nil }

        var above: TimeInterval?
        if let seated {
            var total: TimeInterval = 0
            for (i, sample) in samples.enumerated() where sample.bpm > seated.upperBound && !record.isAsleep(at: sample.date) {
                let next = i + 1 < samples.count ? samples[i + 1].date : sample.date.addingTimeInterval(300)
                total += min(max(next.timeIntervalSince(sample.date), 0), 600)
            }
            above = total
        }
        return HeartDayStats(low: low, average: mean, high: high, readings: samples.count, aboveSeated: above)
    }

    /// 10·log10 of the duration-weighted mean sound energy, so a few loud minutes count properly.
    static func equivalentLevel(_ samples: [SoundSample]) -> Double? {
        guard !samples.isEmpty else { return nil }
        var energy = 0.0, time = 0.0
        for s in samples {
            let d = max(s.interval.duration, 1)
            energy += d * pow(10, s.dBA / 10)
            time += d
        }
        return 10 * log10(energy / time)
    }

    static func loudStretches(_ samples: [SoundSample], minimum: TimeInterval = 300) -> [DateInterval] {
        let loud = samples.filter { $0.dBA >= InsightEngine.loudThreshold }.sorted { $0.interval.start < $1.interval.start }
        var stretches: [DateInterval] = []
        for s in loud {
            if let last = stretches.last, s.interval.start.timeIntervalSince(last.end) <= 120 {
                stretches[stretches.count - 1] = DateInterval(start: last.start, end: max(last.end, s.interval.end))
            } else {
                stretches.append(s.interval)
            }
        }
        return stretches.filter { $0.duration >= minimum }
    }

    static func sound(_ record: DayRecord, until end: Date) -> SoundDayStats? {
        let samples = record.sound.filter { $0.interval.start < end }
        guard let average = equivalentLevel(samples), let peak = samples.map(\.dBA).max() else { return nil }
        func loudMinutes(_ list: [SoundSample]) -> Double {
            list.filter { $0.dBA >= InsightEngine.loudThreshold }.reduce(0) { $0 + $1.interval.duration } / 60
        }
        return SoundDayStats(
            average: average,
            peak: peak,
            loudMinutes: loudMinutes(samples),
            loudStretches: loudStretches(samples),
            headphoneLoudMinutes: loudMinutes(record.headphones.filter { $0.interval.start < end })
        )
    }

    static func movement(_ record: DayRecord, until end: Date) -> MovementDayStats {
        let bounds = DateInterval(start: record.day, end: max(record.day, min(record.interval.end, end)))
        let asleep = record.sleep.filter(\.stage.isAsleep).map(\.interval)
        var time: [MotionKind: TimeInterval] = [:]
        for seg in record.motion {
            guard let clipped = seg.interval.intersection(with: bounds), clipped.duration > 0 else { continue }
            let pieces = seg.kind == .stationary ? InsightEngine.subtract(clipped, asleep) : [clipped]
            time[seg.kind, default: 0] += pieces.reduce(0) { $0 + $1.duration }
        }
        let workouts = record.workouts.filter { $0.interval.start < bounds.end }
        return MovementDayStats(time: time, workouts: workouts)
    }
}

// MARK: - How far into the day we are

struct DayProgress: Equatable {
    /// Time since the user woke, or since the first awake reading.
    let awakeFor: TimeInterval?
    let heartReadings: Int
    let hasAnyData: Bool
    /// Today, but too little has been recorded to compare against the user's usual.
    let isEarly: Bool
}

extension InsightEngine {
    static let earlyDayHours: Double = 3
    static let earlyDayReadings = 12

    static func progress(record: DayRecord?, summary: DailySummary?, now: Date, calendar: Calendar) -> DayProgress {
        let isToday = record.map { calendar.isDate($0.day, inSameDayAs: now) } ?? false
        let end = isToday ? now : (record?.interval.end ?? now)
        let awakeHR = record?.hr.filter { $0.date <= end && !(record?.isAsleep(at: $0.date) ?? false) } ?? []

        var wake: Date?
        if let night = summary?.night, calendar.isDate(night.wake, inSameDayAs: summary?.day ?? now) {
            wake = night.wake
        } else {
            wake = awakeHR.map(\.date).min()
        }
        let awakeFor = wake.map { max(end.timeIntervalSince($0), 0) }

        let hasData = !(record?.hr.isEmpty ?? true)
            || (summary?.steps ?? 0) > 0
            || summary?.night != nil
            || !(record?.sound.isEmpty ?? true)

        let early = isToday && ((awakeFor ?? 0) < earlyDayHours * 3600 || awakeHR.count < earlyDayReadings)
        return DayProgress(awakeFor: awakeFor, heartReadings: awakeHR.count, hasAnyData: hasData, isEarly: early)
    }

    /// Observations that belong to `day`. For today this is exactly the Insights tab's "Today" group,
    /// so both screens always agree; for past days it is everything dated or marked on that day.
    static func observations(on day: Date, in insights: [Insight], now: Date, calendar: Calendar) -> [Insight] {
        if calendar.isDate(day, inSameDayAs: now) {
            return insights.filter { $0.group == .today }
        }
        return insights.filter { insight in
            calendar.isDate(insight.date, inSameDayAs: day)
                || insight.marker.map { calendar.isDate($0.start, inSameDayAs: day) } == true
        }
    }
}

// MARK: - Notifications bookkeeping

enum ObservationTracker {
    /// The same rule can fire on different days, so the key includes the day.
    static func key(for insight: Insight, calendar: Calendar) -> String {
        "\(insight.id)@\(Int(calendar.startOfDay(for: insight.date).timeIntervalSince1970))"
    }

    /// Today's observations that haven't been announced yet.
    static func unseen(_ insights: [Insight], seen: Set<String>, calendar: Calendar) -> [Insight] {
        insights.filter { $0.group == .today && !seen.contains(key(for: $0, calendar: calendar)) }
    }
}

extension ObservationTracker {
    /// Keeps only keys from the last `days` days so the stored set stays small.
    static func pruned(_ keys: Set<String>, now: Date, days: Int = 30) -> [String] {
        let cutoff = now.timeIntervalSince1970 - Double(days) * 86_400
        return keys.filter { key in
            guard let stamp = key.split(separator: "@").last.flatMap({ Double($0) }) else { return false }
            return stamp >= cutoff
        }
        .sorted()
    }
}
