import Foundation
import HealthKit
import CoreMotion

/// Reads Apple Health (via HealthKit) and motion activity (via Core Motion). Read-only.
final class HealthDataSource: WellnessSource {
    let isSample = false
    let calendar: Calendar

    private let store = HKHealthStore()
    private let motionManager = CMMotionActivityManager()

    private let bpm = HKUnit.count().unitDivided(by: .minute())
    private let ms = HKUnit.secondUnit(with: .milli)
    private let metersPerSecond = HKUnit.meter().unitDivided(by: .second())
    private let dBA = HKUnit.decibelAWeightedSoundPressureLevel()

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .heartRate, .restingHeartRate, .walkingHeartRateAverage, .heartRateVariabilitySDNN,
            .heartRateRecoveryOneMinute, .stepCount, .distanceWalkingRunning, .flightsClimbed,
            .walkingSpeed, .environmentalAudioExposure, .headphoneAudioExposure
        ]
        var types: Set<HKObjectType> = Set(quantities.map { HKQuantityType($0) })
        types.insert(HKCategoryType(.sleepAnalysis))
        types.insert(HKObjectType.workoutType())
        return types
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    /// Core Motion asks for permission on the first query.
    func requestMotionAccess() async {
        let now = Date.now
        _ = await motionSegments(from: now.addingTimeInterval(-3600), to: now)
    }

    // MARK: WellnessSource

    func summaries(endingOn day: Date, count: Int) async throws -> [DailySummary] {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))!
        let start = calendar.date(byAdding: .day, value: -count, to: end)!
        let range = DateInterval(start: start, end: end)

        async let rhr = dailyStats(.restingHeartRate, options: .discreteAverage, unit: bpm, range: range)
        async let hrv = dailyStats(.heartRateVariabilitySDNN, options: .discreteAverage, unit: ms, range: range)
        async let steps = dailyStats(.stepCount, options: .cumulativeSum, unit: .count(), range: range)
        async let pace = dailyStats(.walkingSpeed, options: .discreteAverage, unit: metersPerSecond, range: range)
        async let sleep = sleepSegments(DateInterval(start: start.addingTimeInterval(-12 * 3600), end: end))
        async let audio = quantitySamples(.environmentalAudioExposure, range)
        async let phones = quantitySamples(.headphoneAudioExposure, range)
        async let walkHR = dailyStats(.walkingHeartRateAverage, options: .discreteAverage, unit: bpm, range: range)
        async let distance = dailyStats(.distanceWalkingRunning, options: .cumulativeSum, unit: .mile(), range: range)
        async let flights = dailyStats(.flightsClimbed, options: .cumulativeSum, unit: .count(), range: range)
        async let recovery = dailyStats(.heartRateRecoveryOneMinute, options: .discreteAverage, unit: bpm, range: range)

        let (rhrByDay, hrvByDay, stepsByDay, paceByDay, sleepSegs, audioSamples) = await (rhr, hrv, steps, pace, sleep, audio)
        let (phoneSamples, walkHRByDay, distanceByDay, flightsByDay, recoveryByDay) = await (phones, walkHR, distance, flights, recovery)
        let nights = NightSummary.nights(from: sleepSegs, calendar: calendar)
        let loudByDay = loudMinutesByDay(audioSamples)
        let phoneLoudByDay = loudMinutesByDay(phoneSamples)

        return (0..<count).map { i in
            let d = calendar.date(byAdding: .day, value: i, to: start)!
            return DailySummary(
                day: d,
                restingHR: rhrByDay[d],
                hrv: hrvByDay[d],
                steps: stepsByDay[d],
                walkingSpeed: paceByDay[d].map { $0 * 2.236_94 },
                night: nights[d],
                loudMinutes: loudByDay[d],
                walkingHR: walkHRByDay[d],
                distance: distanceByDay[d],
                flights: flightsByDay[d],
                hrRecovery: recoveryByDay[d],
                headphoneLoudMinutes: phoneLoudByDay[d]
            )
        }
    }

    func dayRecord(for day: Date) async throws -> DayRecord {
        let start = calendar.startOfDay(for: day)
        let interval = DateInterval(start: start, duration: 86_400)

        async let hr = quantitySamples(.heartRate, interval)
        async let audio = quantitySamples(.environmentalAudioExposure, interval)
        async let sleep = sleepSegments(DateInterval(start: start.addingTimeInterval(-12 * 3600), end: interval.end))
        async let motion = motionSegments(from: start, to: min(interval.end, .now))
        async let phones = quantitySamples(.headphoneAudioExposure, interval)
        async let workouts = workoutSamples(interval)
        async let stepSamples = quantitySamples(.stepCount, interval)

        var record = DayRecord(day: start)
        record.hr = await hr.map { HRSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: bpm)) }
        record.sound = await audio.map {
            SoundSample(interval: DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)), dBA: $0.quantity.doubleValue(for: dBA))
        }
        record.sleep = await sleep.filter { $0.interval.intersects(interval) }
        record.headphones = await phones.map {
            SoundSample(interval: DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)), dBA: $0.quantity.doubleValue(for: dBA))
        }
        record.workouts = await workouts

        // Only the Watch's steps: the phone's own steps come from the same sensor as Core Motion.
        let watchSteps = await stepSamples.filter { $0.sourceRevision.productType?.hasPrefix("Watch") == true }
        record.steps = watchSteps.map {
            StepSample(interval: DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)), count: $0.quantity.doubleValue(for: .count()))
        }
        let fromWatch = InsightEngine.motionFromSteps(record.steps, workouts: record.workouts, day: start, end: min(interval.end, .now))
        let reconciled = InsightEngine.reconcileMotion(phone: await motion, watch: fromWatch)
        record.motion = reconciled.segments
        record.motionFromWatch = reconciled.fromWatch
        return record
    }

    func statuses() async -> [SourceKind: SourceStatus] {
        guard Self.isAvailable else {
            return Dictionary(uniqueKeysWithValues: SourceKind.allCases.map { ($0, .unavailable) })
        }
        let month = DateInterval(start: Date.now.addingTimeInterval(-30 * 86_400), end: .now)

        async let hr = hasData(HKQuantityType(.heartRate), month)
        async let rhr = hasData(HKQuantityType(.restingHeartRate), month)
        async let sleep = hasData(HKCategoryType(.sleepAnalysis), month)
        async let steps = hasData(HKQuantityType(.stepCount), month)
        async let sound = hasData(HKQuantityType(.environmentalAudioExposure), month)
        async let phones = hasData(HKQuantityType(.headphoneAudioExposure), month)
        let flags = await [SourceKind.heartRate: hr, .restingHR: rhr, .sleep: sleep, .steps: steps, .sound: sound, .headphones: phones]

        var result = flags.mapValues { $0 ? SourceStatus.on : .noData }
        result[.motion] = motionStatus
        return result
    }

    private var motionStatus: SourceStatus {
        guard CMMotionActivityManager.isActivityAvailable() else { return .unavailable }
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: return .on
        case .denied, .restricted: return .declined
        default: return .noData
        }
    }

    // MARK: Background delivery

    private var observing = false

    /// Wakes the app when Health stores new samples instead of polling.
    /// `onUpdate` runs off the main actor; HealthKit's completion is always called.
    func startObserving(onUpdate: @escaping @Sendable () -> Void) async {
        guard Self.isAvailable, !observing else { return }
        observing = true
        let types: [HKSampleType] = [
            HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate), HKQuantityType(.stepCount),
            HKQuantityType(.environmentalAudioExposure), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()
        ]
        for type in types {
            store.execute(Self.observer(for: type, onUpdate: onUpdate))
            try? await store.enableBackgroundDelivery(for: type, frequency: type == HKQuantityType(.heartRate) ? .hourly : .immediate)
        }
    }

    private nonisolated static func observer(for type: HKSampleType, onUpdate: @escaping @Sendable () -> Void) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
            if error == nil { onUpdate() }
            completion()
        }
    }

    // MARK: Queries

    private func loudMinutesByDay(_ samples: [HKQuantitySample]) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for sample in samples {
            let key = calendar.startOfDay(for: sample.startDate)
            let loud = sample.quantity.doubleValue(for: dBA) >= InsightEngine.loudThreshold
            result[key, default: 0] += loud ? sample.endDate.timeIntervalSince(sample.startDate) / 60 : 0
        }
        return result
    }

    private func workoutSamples(_ range: DateInterval) async -> [Workout] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        let workouts = (try? await descriptor.result(for: store)) ?? []
        return workouts.map { w in
            Workout(interval: DateInterval(start: w.startDate, end: max(w.endDate, w.startDate)), name: Self.name(of: w.workoutActivityType))
        }
    }

    private static func name(of type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Run"
        case .walking: "Walk"
        case .cycling: "Ride"
        case .hiking: "Hike"
        case .swimming: "Swim"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength workout"
        case .highIntensityIntervalTraining: "HIIT workout"
        case .elliptical: "Elliptical session"
        case .rowing: "Row"
        case .yoga: "Yoga session"
        default: "Workout"
        }
    }

    private func hasData(_ type: HKSampleType, _ range: DateInterval) async -> Bool {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: predicate)], sortDescriptors: [], limit: 1)
        let results = (try? await descriptor.result(for: store)) ?? []
        return !results.isEmpty
    }

    private func quantitySamples(_ id: HKQuantityTypeIdentifier, _ range: DateInterval) async -> [HKQuantitySample] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return (try? await descriptor.result(for: store)) ?? []
    }

    private func dailyStats(_ id: HKQuantityTypeIdentifier, options: HKStatisticsOptions, unit: HKUnit, range: DateInterval) async -> [Date: Double] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: predicate),
            options: options,
            anchorDate: range.start,
            intervalComponents: DateComponents(day: 1)
        )
        guard let collection = try? await descriptor.result(for: store) else { return [:] }

        var result: [Date: Double] = [:]
        for stats in collection.statistics() {
            let quantity = options.contains(.cumulativeSum) ? stats.sumQuantity() : stats.averageQuantity()
            if let quantity {
                result[calendar.startOfDay(for: stats.startDate)] = quantity.doubleValue(for: unit)
            }
        }
        return result
    }

    private func sleepSegments(_ range: DateInterval) async -> [SleepSegment] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        var samples = (try? await descriptor.result(for: store)) ?? []

        // Prefer the Watch when both the phone and the Watch wrote sleep.
        let fromWatch = samples.filter { $0.sourceRevision.productType?.hasPrefix("Watch") == true }
        if !fromWatch.isEmpty { samples = fromWatch }

        return samples.compactMap { sample in
            let stage: SleepStage
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .asleepDeep: stage = .deep
            case .asleepCore: stage = .core
            case .asleepREM: stage = .rem
            case .asleepUnspecified: stage = .unspecified
            case .awake: stage = .awake
            default: return nil
            }
            return SleepSegment(interval: DateInterval(start: sample.startDate, end: max(sample.endDate, sample.startDate)), stage: stage)
        }
    }

    func motionSegments(from start: Date, to end: Date) async -> [MotionSegment] {
        guard end > start, CMMotionActivityManager.isActivityAvailable() else { return [] }
        let status = CMMotionActivityManager.authorizationStatus()
        guard status != .denied, status != .restricted else { return [] }

        let activities: [CMMotionActivity] = await withCheckedContinuation { continuation in
            motionManager.queryActivityStarting(from: start, to: end, to: .main) { activities, _ in
                continuation.resume(returning: activities ?? [])
            }
        }

        var segments: [MotionSegment] = []
        for (i, activity) in activities.enumerated() {
            let segEnd = i + 1 < activities.count ? activities[i + 1].startDate : end
            guard segEnd > activity.startDate else { continue }
            let kind = Self.kind(of: activity)
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1] = MotionSegment(interval: DateInterval(start: last.interval.start, end: segEnd), kind: kind)
            } else {
                segments.append(MotionSegment(interval: DateInterval(start: activity.startDate, end: segEnd), kind: kind))
            }
        }
        return segments
    }

    private static func kind(of activity: CMMotionActivity) -> MotionKind {
        if activity.automotive { return .automotive }
        if activity.cycling { return .cycling }
        if activity.running { return .running }
        if activity.walking { return .walking }
        if activity.stationary { return .stationary }
        return .unknown
    }
}
