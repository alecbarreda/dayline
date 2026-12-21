import Foundation

/// Core Motion reports what the iPhone felt. When the phone sat on a desk while the Watch
/// counted steps, movement is rebuilt from the Watch's step samples and workouts instead.
extension InsightEngine {
    /// Steps per minute above which an interval counts as walking or running.
    static let walkingCadence: Double = 40
    static let runningCadence: Double = 130

    static func motionKind(forWorkout name: String) -> MotionKind {
        switch name {
        case "Walk", "Hike": .walking
        case "Ride": .cycling
        default: .running
        }
    }

    /// Still, walking, running and workouts for one day, from Watch data alone.
    static func motionFromSteps(_ steps: [StepSample], workouts: [Workout], day: Date, end: Date) -> [MotionSegment] {
        let bounds = DateInterval(start: day, end: max(day, end))
        guard bounds.duration > 0, !steps.isEmpty else { return [] }

        var moving: [MotionSegment] = []
        for sample in steps.sorted(by: { $0.interval.start < $1.interval.start }) {
            let padded = DateInterval(start: sample.interval.start, end: max(sample.interval.end, sample.interval.start.addingTimeInterval(60)))
            let cadence = sample.count / (padded.duration / 60)
            guard cadence >= walkingCadence,
                  let clipped = padded.intersection(with: bounds), clipped.duration > 0 else { continue }
            let kind: MotionKind = cadence >= runningCadence ? .running : .walking

            if let last = moving.last, last.kind == kind, clipped.start.timeIntervalSince(last.interval.end) <= 120 {
                moving[moving.count - 1] = MotionSegment(
                    interval: DateInterval(start: last.interval.start, end: max(last.interval.end, clipped.end)), kind: kind)
            } else {
                moving.append(MotionSegment(interval: clipped, kind: kind))
            }
        }

        let sessions = workouts.compactMap { w -> MotionSegment? in
            guard let clipped = w.interval.intersection(with: bounds), clipped.duration > 0 else { return nil }
            return MotionSegment(interval: clipped, kind: motionKind(forWorkout: w.name))
        }
        let sessionTimes = sessions.map(\.interval)
        moving = moving.flatMap { seg in
            subtract(seg.interval, sessionTimes).map { MotionSegment(interval: $0, kind: seg.kind) }
        } + sessions

        let still = subtract(bounds, moving.map(\.interval)).map { MotionSegment(interval: $0, kind: .stationary) }
        return (moving + still)
            .filter { $0.interval.duration > 0 }
            .sorted { $0.interval.start < $1.interval.start }
    }

    static func movingTime(_ segments: [MotionSegment]) -> TimeInterval {
        segments.filter { $0.kind == .walking || $0.kind.isExercise }.reduce(0) { $0 + $1.interval.duration }
    }

    /// Uses the Watch's version when the phone saw less than half the walking the Watch
    /// counted steps for. Drives the phone detected are kept, since the Watch can't tell them apart.
    static func reconcileMotion(phone: [MotionSegment], watch: [MotionSegment]) -> (segments: [MotionSegment], fromWatch: Bool) {
        guard !watch.isEmpty else { return (phone, false) }
        guard !phone.isEmpty else { return (watch, true) }

        let watchMoving = movingTime(watch)
        guard watchMoving >= 600, movingTime(phone) < watchMoving * 0.5 else { return (phone, false) }

        let drives = phone.filter { $0.kind == .automotive }
        let driveTimes = drives.map(\.interval)
        let adjusted = watch.flatMap { seg in
            subtract(seg.interval, driveTimes).map { MotionSegment(interval: $0, kind: seg.kind) }
        }
        return ((adjusted + drives).sorted { $0.interval.start < $1.interval.start }, true)
    }
}
