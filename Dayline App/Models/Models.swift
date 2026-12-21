import SwiftUI

enum Lane: String, CaseIterable, Identifiable {
    case movement, heart, sound, sleep

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .movement: Palette.movement
        case .heart: Palette.heart
        case .sound: Palette.sound
        case .sleep: Palette.sleep
        }
    }

    var code: String {
        switch self {
        case .movement: "ACT"
        case .heart: "HR"
        case .sound: "dB"
        case .sleep: "SLP"
        }
    }

    var title: String {
        switch self {
        case .movement: "Movement"
        case .heart: "Heart"
        case .sound: "Sound"
        case .sleep: "Sleep"
        }
    }

    var blurb: String {
        switch self {
        case .movement: "Steps, workouts, and whether you were still or on the move."
        case .heart: "Heart rate, resting heart rate and HRV against your own usual."
        case .sound: "How loud your surroundings and headphones get through the day."
        case .sleep: "How long and how regularly you sleep."
        }
    }
}

struct HRSample: Hashable {
    let date: Date
    let bpm: Double
}

enum MotionKind: String {
    case stationary, walking, running, cycling, automotive, unknown

    var label: String {
        switch self {
        case .stationary: "Stationary"
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .automotive: "In a vehicle"
        case .unknown: "Unknown"
        }
    }

    var isExercise: Bool { self == .running || self == .cycling }
}

struct MotionSegment: Hashable {
    let interval: DateInterval
    let kind: MotionKind
}

struct SoundSample: Hashable {
    let interval: DateInterval
    let dBA: Double
}

enum SleepStage: String {
    case awake, rem, core, deep, unspecified

    var isAsleep: Bool { self != .awake }

    var label: String {
        switch self {
        case .awake: "Awake"
        case .rem: "REM"
        case .core: "Core"
        case .deep: "Deep"
        case .unspecified: "Asleep"
        }
    }
}

struct SleepSegment: Hashable {
    let interval: DateInterval
    let stage: SleepStage
}

/// A step count the Watch recorded over a short interval.
struct StepSample: Hashable {
    let interval: DateInterval
    let count: Double
}

struct Workout: Hashable {
    let interval: DateInterval
    let name: String
}

/// Everything recorded for one calendar day, used by the ribbon and the per-day rules.
struct DayRecord {
    let day: Date
    var hr: [HRSample] = []
    var motion: [MotionSegment] = []
    var sound: [SoundSample] = []
    var sleep: [SleepSegment] = []
    var workouts: [Workout] = []
    var headphones: [SoundSample] = []
    /// Watch step samples; used to rebuild movement when the iPhone wasn't carried.
    var steps: [StepSample] = []
    /// True when `motion` was rebuilt from Watch steps instead of the iPhone's motion sensor.
    var motionFromWatch = false

    var interval: DateInterval {
        DateInterval(start: day, duration: 86_400)
    }

    func motion(at date: Date) -> MotionKind? {
        motion.first { $0.interval.contains(date) }?.kind
    }

    func isAsleep(at date: Date) -> Bool {
        sleep.contains { $0.stage.isAsleep && $0.interval.contains(date) }
    }

    var latestSample: Date? {
        [hr.last?.date, sound.last?.interval.end].compactMap { $0 }.max()
    }
}

struct NightSummary: Hashable {
    let bedtime: Date
    let wake: Date
    let asleep: TimeInterval
    let deep: TimeInterval
    let core: TimeInterval
    let rem: TimeInterval
    let awake: TimeInterval

    func wakeMinutes(calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: wake)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    /// Minutes from local midnight, negative before midnight (23:50 → -10).
    func bedtimeMinutes(calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: bedtime)
        let m = Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
        return m > 12 * 60 ? m - 24 * 60 : m
    }

    /// Groups raw sleep segments into one summary per main sleep period.
    static func nights(from segments: [SleepSegment], calendar: Calendar = .current) -> [Date: NightSummary] {
        let sorted = segments.sorted { $0.interval.start < $1.interval.start }
        var clusters: [[SleepSegment]] = []
        for seg in sorted {
            if let last = clusters.last?.last, seg.interval.start.timeIntervalSince(last.interval.end) < 2 * 3600 {
                clusters[clusters.count - 1].append(seg)
            } else {
                clusters.append([seg])
            }
        }

        var result: [Date: NightSummary] = [:]
        for cluster in clusters {
            guard let summary = summarize(cluster), summary.asleep >= 3 * 3600 else { continue }
            let key = calendar.startOfDay(for: summary.wake)
            if let existing = result[key], existing.asleep >= summary.asleep { continue }
            result[key] = summary
        }
        return result
    }

    private static func summarize(_ cluster: [SleepSegment]) -> NightSummary? {
        let asleepSegs = cluster.filter { $0.stage.isAsleep }
        guard let first = asleepSegs.first, let last = asleepSegs.max(by: { $0.interval.end < $1.interval.end }) else { return nil }
        func total(_ stage: SleepStage) -> TimeInterval {
            cluster.filter { $0.stage == stage }.reduce(0) { $0 + $1.interval.duration }
        }
        let asleep = asleepSegs.reduce(0) { $0 + $1.interval.duration }
        return NightSummary(
            bedtime: first.interval.start,
            wake: last.interval.end,
            asleep: asleep,
            deep: total(.deep),
            core: total(.core) + total(.unspecified),
            rem: total(.rem),
            awake: total(.awake)
        )
    }
}

struct DailySummary: Hashable {
    let day: Date
    var restingHR: Double?
    var hrv: Double?
    var steps: Double?
    var walkingSpeed: Double?
    var night: NightSummary?
    var loudMinutes: Double?
    var walkingHR: Double?
    /// Miles walked or run.
    var distance: Double?
    var flights: Double?
    /// Average heart-rate drop one minute after exercise.
    var hrRecovery: Double?
    var headphoneLoudMinutes: Double?
}

enum SourceKind: String, CaseIterable, Identifiable {
    case heartRate, restingHR, sleep, steps, motion, sound, headphones

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heartRate: "Heart rate & HRV"
        case .restingHR: "Resting & walking HR"
        case .sleep: "Sleep"
        case .steps: "Steps & workouts"
        case .motion: "Motion & fitness"
        case .sound: "Sound exposure"
        case .headphones: "Headphone audio"
        }
    }

    var purpose: String {
        switch self {
        case .heartRate: "Spots changes in heart activity in context."
        case .restingHR: "Builds your personal cardiac baseline."
        case .sleep: "Duration, timing and stages across nights."
        case .steps: "How much and how hard you moved."
        case .motion: "Still, walking, running or in a vehicle."
        case .sound: "Loud stretches and daily exposure, in dBA. No audio is recorded."
        case .headphones: "Loud listening, in dBA. Nothing is recorded."
        }
    }

    var badge: String {
        switch self {
        case .heartRate: "HR"
        case .restingHR: "RHR"
        case .sleep: "SLP"
        case .steps: "ACT"
        case .motion: "MOT"
        case .sound: "dB"
        case .headphones: "HP"
        }
    }

    var lane: Lane {
        switch self {
        case .heartRate, .restingHR: .heart
        case .sleep: .sleep
        case .steps, .motion: .movement
        case .sound, .headphones: .sound
        }
    }

    /// What the user loses when this source is off.
    var declinedNote: String {
        switch self {
        case .heartRate: "Declined. The HR lane and heart insights are hidden."
        case .restingHR: "Declined. Resting HR trends are hidden."
        case .sleep: "Declined. The sleep lane and sleep insights are hidden."
        case .steps: "Declined. Step and pace trends are hidden."
        case .motion: "Declined. Heart readings can't be matched to what you were doing."
        case .sound: "Declined. The dB lane and noise insights are hidden."
        case .headphones: "Declined. Headphone levels are not counted."
        }
    }
}

enum SourceStatus: Equatable {
    case on, declined, noData, unavailable
}
