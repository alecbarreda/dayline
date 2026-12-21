import Foundation

/// Patterns that link two signals across days, and streaks.
extension InsightEngine {
    static let lateWorkoutHours: Double = 3

    static func patternInsights(_ input: EngineInput) -> [Insight] {
        let lanes = input.enabledLanes
        var result: [Insight] = []
        if lanes.isSuperset(of: [.movement, .sleep]) {
            if let insight = lateWorkoutSleepInsight(input) { result.append(insight) }
            if let insight = activeDaySleepInsight(input) { result.append(insight) }
        }
        if lanes.contains(.sleep), let insight = sleepStreakInsight(input) { result.append(insight) }
        if lanes.contains(.movement), let insight = stepsStreakInsight(input) { result.append(insight) }
        return result
    }

    private static func nightAfter(_ day: Date, in summaries: [DailySummary], calendar: Calendar) -> NightSummary? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        return summaries.first { calendar.isDate($0.day, inSameDayAs: next) }?.night
    }

    // MARK: - Late workout → sleep

    static func lateWorkoutSleepEvidence(_ input: EngineInput) -> ComparisonEvidence? {
        let cal = input.calendar
        var points: [ComparisonPoint] = []
        for day in input.recentDays {
            guard let night = nightAfter(day.day, in: input.summaries, calendar: cal) else { continue }
            let late = day.workouts.contains { w in
                let gap = night.bedtime.timeIntervalSince(w.interval.end)
                return gap >= 0 && gap <= lateWorkoutHours * 3600
            }
            points.append(ComparisonPoint(day: cal.startOfDay(for: night.wake), value: night.asleep, inFirstGroup: late))
        }
        let late = points.filter(\.inFirstGroup).map(\.value)
        let other = points.filter { !$0.inFirstGroup }.map(\.value)
        guard late.count >= 2, other.count >= 5,
              let lateMean = Stats.mean(late), let otherMean = Stats.mean(other),
              abs(lateMean - otherMean) >= 20 * 60 else { return nil }
        return ComparisonEvidence(lane: .sleep, unit: .duration,
                                  firstLabel: "After a late workout", secondLabel: "Other nights",
                                  firstMean: lateMean, secondMean: otherMean, points: points)
    }

    static func lateWorkoutSleepInsight(_ input: EngineInput) -> Insight? {
        guard let ev = lateWorkoutSleepEvidence(input) else { return nil }
        let diff = ev.firstMean - ev.secondMean
        let shorter = diff < 0
        let lateCount = ev.points.filter(\.inFirstGroup).count
        let title = shorter ? "Late workouts, shorter sleep" : "Late workouts, longer sleep"
        let latest = ev.points.last(where: \.inFirstGroup)?.day ?? input.now

        return Insight(
            id: "late-workout-sleep",
            kind: .inferred,
            lane: .sleep,
            date: latest,
            stamp: "\(input.recentDays.count) DAYS",
            group: .thisWeek,
            title: title,
            sheetTitle: title,
            summary: "On the \(lateCount) nights after a workout within \(Format.int(lateWorkoutHours)) hours of bed, you slept **\(Format.duration(abs(diff)))** \(shorter ? "less" : "more") than on other nights.",
            footnote: "Workouts + sleep · \(ev.points.count) nights",
            detail: "After workouts that ended within \(Format.int(lateWorkoutHours)) hours of bedtime you averaged \(Format.duration(ev.firstMean)) of sleep, compared with \(Format.duration(ev.secondMean)) on other nights.",
            measured: [
                MeasuredRow(label: "After a late workout", value: Format.duration(ev.firstMean)),
                MeasuredRow(label: "Other nights", value: Format.duration(ev.secondMean)),
                MeasuredRow(label: "Late-workout nights", value: "\(lateCount)")
            ],
            method: "Each night in the last \(input.recentDays.count) days is grouped by whether a workout ended within \(Format.int(lateWorkoutHours)) hours of falling asleep. A difference of 20 minutes or more in average sleep is reported.",
            caveat: "An association across a few nights, not a cause. Busy days lead to both late workouts and late nights.",
            evidence: .comparison(ev)
        )
    }

    // MARK: - Active day → sleep

    static func activeDaySleepEvidence(_ summaries: [DailySummary], now: Date, calendar: Calendar) -> ComparisonEvidence? {
        let recent = Array(summaries.suffix(31))
        var pairs: [(night: Date, steps: Double, asleep: TimeInterval)] = []
        for i in recent.indices.dropLast() {
            let day = recent[i]
            guard !calendar.isDate(day.day, inSameDayAs: now),
                  let steps = day.steps, let night = recent[i + 1].night else { continue }
            pairs.append((recent[i + 1].day, steps, night.asleep))
        }
        guard pairs.count >= 12 else { return nil }

        let sorted = pairs.sorted { $0.steps < $1.steps }
        let third = sorted.count / 3
        let quiet = Array(sorted.prefix(third)), busy = Array(sorted.suffix(third))
        guard let busyMean = Stats.mean(busy.map(\.asleep)), let quietMean = Stats.mean(quiet.map(\.asleep)),
              abs(busyMean - quietMean) >= 20 * 60 else { return nil }

        let points = (busy.map { ComparisonPoint(day: $0.night, value: $0.asleep, inFirstGroup: true) }
                      + quiet.map { ComparisonPoint(day: $0.night, value: $0.asleep, inFirstGroup: false) })
            .sorted { $0.day < $1.day }
        return ComparisonEvidence(lane: .sleep, unit: .duration,
                                  firstLabel: "After your most active days", secondLabel: "After your least active days",
                                  firstMean: busyMean, secondMean: quietMean, points: points)
    }

    static func activeDaySleepInsight(_ input: EngineInput) -> Insight? {
        guard let ev = activeDaySleepEvidence(input.summaries, now: input.now, calendar: input.calendar) else { return nil }
        let diff = ev.firstMean - ev.secondMean
        let longer = diff > 0
        let title = longer ? "Active days, longer sleep" : "Active days, shorter sleep"
        let perGroup = ev.points.filter(\.inFirstGroup).count

        return Insight(
            id: "active-day-sleep",
            kind: .inferred,
            lane: .sleep,
            date: ev.points.last?.day ?? input.now,
            stamp: "30 DAYS",
            group: .thisWeek,
            title: title,
            sheetTitle: title,
            summary: "After your most active days you slept **\(Format.duration(abs(diff)))** \(longer ? "more" : "less") than after your least active ones.",
            footnote: "Steps + sleep · \(perGroup * 2) days",
            detail: "On nights after your \(perGroup) most active days this month you averaged \(Format.duration(ev.firstMean)) of sleep, compared with \(Format.duration(ev.secondMean)) after your \(perGroup) least active days.",
            measured: [
                MeasuredRow(label: "After most active days", value: Format.duration(ev.firstMean)),
                MeasuredRow(label: "After least active days", value: Format.duration(ev.secondMean)),
                MeasuredRow(label: "Days in each group", value: "\(perGroup)")
            ],
            method: "Complete days in the last 30 are ranked by steps. The night after the top third is compared with the night after the bottom third; a difference of 20 minutes or more is reported.",
            caveat: "An association, not a cause. Weekends and plans change both how much you move and how long you sleep.",
            evidence: .comparison(ev)
        )
    }

    // MARK: - Streaks

    static func sleepStreakInsight(_ input: EngineInput) -> Insight? {
        let cal = input.calendar
        let nights = input.summaries.suffix(45).filter { $0.night != nil }
        guard let last = nights.last,
              (cal.dateComponents([.day], from: last.day, to: cal.startOfDay(for: input.now)).day ?? 99) <= 1,
              let median = Stats.median(nights.dropLast(7).suffix(30).compactMap { $0.night?.asleep }),
              nights.dropLast(7).count >= baselineMinimum else { return nil }
        let threshold = median - 20 * 60

        var streak: [DailySummary] = []
        for s in nights.reversed() {
            guard let asleep = s.night?.asleep, asleep < threshold else { break }
            if let previous = streak.last,
               cal.dateComponents([.day], from: s.day, to: previous.day).day != 1 { break }
            streak.append(s)
        }
        guard streak.count >= 3 else { return nil }
        let average = Stats.mean(streak.compactMap { $0.night?.asleep }) ?? 0
        let title = "\(streak.count) short nights in a row"

        return Insight(
            id: "sleep-streak",
            kind: .pattern,
            lane: .sleep,
            date: last.day,
            stamp: "\(streak.count) NIGHTS",
            group: group(for: last.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: "Your last \(streak.count) nights averaged **\(Format.duration(average))**, each more than 20 minutes under your usual of \(Format.duration(median)).",
            footnote: "Apple Health sleep · \(streak.count) nights",
            detail: "Each of your last \(streak.count) nights was more than 20 minutes shorter than your usual \(Format.duration(median)). Together they averaged \(Format.duration(average)).",
            measured: [
                MeasuredRow(label: "Nights in a row", value: "\(streak.count)"),
                MeasuredRow(label: "Average", value: Format.duration(average)),
                MeasuredRow(label: "Your usual", value: Format.duration(median))
            ],
            method: "Your usual is the median of 30 nights before the last week. Consecutive recent nights more than 20 minutes under it are counted; three or more is reported.",
            caveat: "Sleep debt builds over several short nights more than any single one.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "Sleep · last 14 nights", lane: .sleep, unit: .duration,
                points: nights.suffix(14).compactMap { s in s.night.map { TrendPoint(day: s.day, value: $0.asleep) } },
                highlighted: Set(streak.map(\.day)), usual: nil,
                reference: threshold, referenceLabel: "SHORT < \(Format.duration(threshold).uppercased())"))
        )
    }

    static func stepsStreakInsight(_ input: EngineInput) -> Insight? {
        let cal = input.calendar
        let complete = input.summaries.filter { !cal.isDate($0.day, inSameDayAs: input.now) && $0.steps != nil }.suffix(45)
        let baseline = complete.dropLast(7).suffix(30).compactMap(\.steps)
        guard let last = complete.last,
              (cal.dateComponents([.day], from: last.day, to: cal.startOfDay(for: input.now)).day ?? 99) <= 1,
              baseline.count >= baselineMinimum, let median = Stats.median(baseline) else { return nil }
        let threshold = median * 1.1

        var streak: [DailySummary] = []
        for s in complete.reversed() {
            guard let steps = s.steps, steps >= threshold else { break }
            if let previous = streak.last,
               cal.dateComponents([.day], from: s.day, to: previous.day).day != 1 { break }
            streak.append(s)
        }
        guard streak.count >= 4 else { return nil }
        let average = Stats.mean(streak.compactMap(\.steps)) ?? 0
        let title = "\(streak.count) active days in a row"

        return Insight(
            id: "steps-streak",
            kind: .pattern,
            lane: .movement,
            date: last.day,
            stamp: "\(streak.count) DAYS",
            group: group(for: last.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: "You've been above your usual steps for **\(streak.count) days**, averaging **\(Format.int(average))** a day.",
            footnote: "Apple Health steps · \(streak.count) days",
            detail: "Each of your last \(streak.count) complete days was at least 10% above your usual \(Format.int(median)) steps. Together they averaged \(Format.int(average)).",
            measured: [
                MeasuredRow(label: "Days in a row", value: "\(streak.count)"),
                MeasuredRow(label: "Average", value: Format.int(average)),
                MeasuredRow(label: "Your usual", value: Format.int(median))
            ],
            method: "Your usual is the median of 30 complete days before the last week. Consecutive recent days at least 10% above it are counted; four or more is reported.",
            caveat: "Measured by Apple Health. Today isn't counted until it's over.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "Steps · last 14 days", lane: .movement, unit: .steps,
                points: complete.suffix(14).compactMap { s in s.steps.map { TrendPoint(day: s.day, value: $0) } },
                highlighted: Set(streak.map(\.day)), usual: nil,
                reference: threshold, referenceLabel: "USUAL +10%"))
        )
    }
}
