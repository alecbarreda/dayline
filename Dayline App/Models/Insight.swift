import Foundation

struct Insight: Identifiable {
    enum Kind: String, CaseIterable {
        case inferred, measured, pattern

        var label: String { rawValue.uppercased() }
    }

    enum Group: String, CaseIterable {
        case today = "Today"
        case thisWeek = "This week"
        case earlier = "Earlier"

        var rank: Int {
            switch self {
            case .today: 0
            case .thisWeek: 1
            case .earlier: 2
            }
        }
    }

    let id: String
    let kind: Kind
    let lane: Lane
    let date: Date
    let stamp: String
    let group: Group
    let title: String
    let sheetTitle: String
    /// Markdown; **bold** marks the measured values.
    let summary: String
    let footnote: String
    let detail: String
    let measured: [MeasuredRow]
    let method: String
    let caveat: String
    let evidence: Evidence
    var marker: DateInterval? = nil

    var eyebrow: String { "\(kind.label) · \(stamp)" }
}

struct MeasuredRow: Hashable {
    let label: String
    let value: String
}

enum Evidence {
    case activation(ActivationEvidence)
    case shortSleep(ShortSleepEvidence)
    case loudEvenings(LoudEveningEvidence)
    case bedtime(BedtimeEvidence)
    case recurring(RecurringActivationEvidence)
    case recovery(RecoveryEvidence)
    case sleepActivity(SleepActivityEvidence)
    case trend(TrendSeries)
    case daySeries(DaySeriesEvidence)
    case workout(WorkoutEvidence)
    case comparison(ComparisonEvidence)
}

/// How a daily value is written: durations in seconds, clock times in minutes from midnight.
enum DayUnit {
    case duration, clock, bpm, ms, steps

    func format(_ value: Double) -> String {
        switch self {
        case .duration: Format.duration(value)
        case .clock: Format.clock12(minutes: value)
        case .bpm: "\(Format.int(value)) bpm"
        case .ms: "\(Format.int(value)) ms"
        case .steps: Format.int(value)
        }
    }

    var startsAtZero: Bool { self == .duration || self == .steps }

    var minimumPad: Double {
        switch self {
        case .duration: 600
        case .clock: 15
        case .bpm: 2
        case .ms: 3
        case .steps: 300
        }
    }
}

/// One value per day, with the day (or days) the observation is about highlighted.
struct DaySeriesEvidence {
    let title: String
    let lane: Lane
    let unit: DayUnit
    let points: [TrendPoint]
    let highlighted: Set<Date>
    let usual: ClosedRange<Double>?
    var reference: Double? = nil
    var referenceLabel: String? = nil
}

struct WorkoutEvidence {
    let workout: Workout
    let window: DateInterval
    let series: [HRSample]
    let average: Double?
    let peak: HRSample?
    let recovery: Recovery?
}

struct ComparisonPoint: Identifiable, Hashable {
    let day: Date
    let value: Double
    let inFirstGroup: Bool
    var id: Date { day }
}

/// Two groups of days compared on one outcome, e.g. sleep after late workouts vs other nights.
struct ComparisonEvidence {
    let lane: Lane
    let unit: DayUnit
    let firstLabel: String
    let secondLabel: String
    let firstMean: Double
    let secondMean: Double
    let points: [ComparisonPoint]
}

struct Activation: Hashable {
    let interval: DateInterval
    let peak: HRSample
    let meanBPM: Double
}

struct ActivationEvidence {
    let activation: Activation
    let window: DateInterval
    let series: [HRSample]
    let seated: ClosedRange<Double>
    let motion: MotionKind
    let soundRange: ClosedRange<Double>?
    let soundAtPeak: Double?
}

struct NightPoint: Identifiable, Hashable {
    let day: Date
    let asleep: TimeInterval
    let restingHR: Double?
    let isShort: Bool
    let isHigher: Bool

    var id: Date { day }
}

struct ShortSleepEvidence {
    let nights: [NightPoint]
    let threshold: TimeInterval
    let usualRHR: Double
    let shortCount: Int
    let higherCount: Int
    let lastNight: NightPoint?
}

struct LoudEveningEvidence {
    let day: Date
    let window: DateInterval
    let hr: [HRSample]
    let sound: [SoundSample]
    let loudStretch: DateInterval
    let loudRange: ClosedRange<Double>
    let loudEvenings: Int
    let loudMinutes: Double
    let loudHR: Double
    let quietHR: Double
    let diffRange: ClosedRange<Double>
}

struct BedtimePoint: Identifiable, Hashable {
    let day: Date
    let minutes: Double
    var id: Date { day }
}

struct BedtimeEvidence {
    let points: [BedtimePoint]
    let earlierMean: Double
    let recentMean: Double
    let weekdaySleep: TimeInterval?
    let weekendSleep: TimeInterval?
}

struct RecurringActivationEvidence {
    let episodes: [Activation]
    let days: Int
    let seated: ClosedRange<Double>
}

struct Recovery: Hashable {
    let end: Date
    let name: String
    let peak: HRSample
    let after: HRSample
    var drop: Double { peak.bpm - after.bpm }
}

struct RecoveryEvidence {
    let recovery: Recovery
    let series: [HRSample]
    let usualDrop: Double
    let history: [TrendPoint]
}

struct SleepActivityPoint: Identifiable, Hashable {
    let day: Date
    let asleep: TimeInterval
    let steps: Double
    let isShort: Bool
    var id: Date { day }
}

struct SleepActivityEvidence {
    let points: [SleepActivityPoint]
    let threshold: TimeInterval
    let shortSteps: Double
    let otherSteps: Double
}

enum TrendMetric: String, CaseIterable, Identifiable {
    case restingHR, walkingHR, hrv, hrRecovery
    case steps, distance, flights, walkingPace
    case sleepDuration, bedtime, wakeTime, bedtimeVariability
    case loudTime, headphoneTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .restingHR: "Resting heart rate"
        case .walkingHR: "Walking heart rate"
        case .hrv: "Heart rate variability"
        case .hrRecovery: "Heart rate recovery"
        case .steps: "Steps"
        case .distance: "Walking + running distance"
        case .flights: "Flights climbed"
        case .walkingPace: "Walking pace"
        case .sleepDuration: "Sleep duration"
        case .bedtime: "Bedtime"
        case .wakeTime: "Wake time"
        case .bedtimeVariability: "Bedtime regularity"
        case .loudTime: "Loud time"
        case .headphoneTime: "Loud headphone time"
        }
    }

    var lane: Lane {
        switch self {
        case .restingHR, .walkingHR, .hrv, .hrRecovery: .heart
        case .steps, .distance, .flights, .walkingPace: .movement
        case .sleepDuration, .bedtime, .wakeTime, .bedtimeVariability: .sleep
        case .loudTime, .headphoneTime: .sound
        }
    }

    var unit: String {
        switch self {
        case .restingHR, .walkingHR: "bpm"
        case .hrv: "ms"
        case .hrRecovery: "bpm drop"
        case .distance: "mi"
        case .walkingPace: "mph"
        case .bedtimeVariability: "min"
        case .loudTime, .headphoneTime: "min"
        case .steps, .flights, .sleepDuration, .bedtime, .wakeTime: ""
        }
    }

    var source: SourceKind {
        switch self {
        case .restingHR, .walkingHR: .restingHR
        case .hrv, .hrRecovery: .heartRate
        case .steps, .distance, .flights, .walkingPace: .steps
        case .sleepDuration, .bedtime, .wakeTime, .bedtimeVariability: .sleep
        case .loudTime: .sound
        case .headphoneTime: .headphones
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .distance, .walkingPace: String(format: "%.1f", value)
        case .sleepDuration: Format.duration(value * 3600)
        case .bedtime, .wakeTime: Format.clock(minutes: value)
        case .bedtimeVariability: "±" + Format.int(value)
        default: Format.int(value)
        }
    }

    /// Axis label used under the range bar.
    func axis(_ value: Double) -> String {
        switch self {
        case .steps: value >= 1000 ? String(format: "%.1fK", value / 1000).replacingOccurrences(of: ".0K", with: "K") : Format.int(value)
        case .sleepDuration: Format.hoursShort(value)
        case .bedtimeVariability: Format.int(value)
        default: format(value)
        }
    }
}

struct TrendPoint: Identifiable, Hashable {
    let day: Date
    let value: Double
    var id: Date { day }
}

struct TrendSeries {
    let metric: TrendMetric
    let points: [TrendPoint]
    let current: Double
    let usual: ClosedRange<Double>
    let scale: ClosedRange<Double>
    let caption: String
}
