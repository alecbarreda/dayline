import Foundation

struct WeekDay: Identifiable, Hashable {
    let day: Date
    let steps: Double?
    let asleep: TimeInterval?
    let restingHR: Double?
    /// Today, still being recorded.
    let isPartial: Bool

    var id: Date { day }
}

struct WeekRow: Identifiable, Hashable {
    let lane: Lane
    let label: String
    let current: String
    let previous: String?
    let change: String?

    var id: String { label }
}

/// Seven days ending on a given day, compared with the seven before.
struct WeeklySummary {
    let first: Date
    let last: Date
    let days: [WeekDay]
    let daysWithData: Int
    let averageSleep: TimeInterval?
    let averageSteps: Double?
    let restingHR: Double?
    let loudMinutes: Double?
    let workouts: Int?
    let rows: [WeekRow]
    let highlights: [String]
    let observations: [Insight]

    var title: String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }
}

enum WeeklyReport {
    static let minimumDays = 3

    static func make(summaries: [DailySummary], recentDays: [DayRecord], insights: [Insight],
                     endingOn day: Date, now: Date, calendar: Calendar) -> WeeklySummary? {
        let last = calendar.startOfDay(for: day)
        guard let first = calendar.date(byAdding: .day, value: -6, to: last),
              let previousFirst = calendar.date(byAdding: .day, value: -13, to: last),
              let after = calendar.date(byAdding: .day, value: 1, to: last) else { return nil }

        let today = calendar.startOfDay(for: now)
        let week = summaries.filter { $0.day >= first && $0.day <= last }
        let previous = summaries.filter { $0.day >= previousFirst && $0.day < first }
        guard week.filter(hasData).count >= minimumDays else { return nil }

        let days: [WeekDay] = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let s = week.first { calendar.isDate($0.day, inSameDayAs: date) }
            return WeekDay(day: date, steps: s?.steps, asleep: s?.night?.asleep, restingHR: s?.restingHR,
                           isPartial: calendar.isDate(date, inSameDayAs: today))
        }

        let complete = week.filter { !calendar.isDate($0.day, inSameDayAs: today) }
        let sleep = Stats.mean(week.compactMap { $0.night?.asleep })
        let prevSleep = Stats.mean(previous.compactMap { $0.night?.asleep })
        let steps = Stats.mean(complete.compactMap(\.steps))
        let prevSteps = Stats.mean(previous.compactMap(\.steps))
        let rhr = Stats.mean(week.compactMap(\.restingHR))
        let prevRHR = Stats.mean(previous.compactMap(\.restingHR))
        let hrv = Stats.mean(week.compactMap(\.hrv))
        let prevHRV = Stats.mean(previous.compactMap(\.hrv))
        let loud = sum(week.compactMap(\.loudMinutes))
        let prevLoud = sum(previous.compactMap(\.loudMinutes))

        let coveredDays = days.map(\.day).filter { d in recentDays.contains { calendar.isDate($0.day, inSameDayAs: d) } }
        let workouts: Int? = coveredDays.count == 7
            ? recentDays.filter { $0.day >= first && $0.day < after }.reduce(0) { $0 + $1.workouts.count }
            : nil

        var rows: [WeekRow] = []
        if let sleep {
            rows.append(WeekRow(lane: .sleep, label: "Sleep a night", current: Format.duration(sleep),
                                previous: prevSleep.map { Format.duration($0) },
                                change: prevSleep.flatMap { prev in change(sleep - prev, threshold: 600, format: { Format.duration($0) }) }))
        }
        if let steps {
            rows.append(WeekRow(lane: .movement, label: "Steps a day", current: Format.int(steps),
                                previous: prevSteps.map { Format.int($0) },
                                change: prevSteps.flatMap { prev in change(steps - prev, threshold: 250, format: { Format.int($0) }) }))
        }
        if let rhr {
            rows.append(WeekRow(lane: .heart, label: "Resting heart rate", current: "\(Format.int(rhr)) bpm",
                                previous: prevRHR.map { "\(Format.int($0)) bpm" },
                                change: prevRHR.flatMap { prev in change(rhr - prev, threshold: 1, format: { Format.int($0) }) }))
        }
        if let hrv {
            rows.append(WeekRow(lane: .heart, label: "HRV", current: "\(Format.int(hrv)) ms",
                                previous: prevHRV.map { "\(Format.int($0)) ms" },
                                change: prevHRV.flatMap { prev in change(hrv - prev, threshold: 2, format: { Format.int($0) }) }))
        }
        if let loud {
            rows.append(WeekRow(lane: .sound, label: "Loud time", current: "\(Format.int(loud)) min",
                                previous: prevLoud.map { "\(Format.int($0)) min" },
                                change: prevLoud.flatMap { prev in change(loud - prev, threshold: 10, format: { Format.int($0) }) }))
        }

        let observations = insights.filter { $0.date >= first && $0.date < after }

        return WeeklySummary(
            first: first,
            last: last,
            days: days,
            daysWithData: week.filter(hasData).count,
            averageSleep: sleep,
            averageSteps: steps,
            restingHR: rhr,
            loudMinutes: loud,
            workouts: workouts,
            rows: rows,
            highlights: highlights(days: days, sleep: sleep, prevSleep: prevSleep, rhr: rhr, prevRHR: prevRHR,
                                   loud: loud, workouts: workouts, observations: observations.count),
            observations: observations
        )
    }

    static func hasData(_ s: DailySummary) -> Bool {
        s.night != nil || (s.steps ?? 0) > 0 || s.restingHR != nil
    }

    private static func sum(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +)
    }

    /// "+12m" / "−300", or nil when the difference is too small to mention.
    static func change(_ delta: Double, threshold: Double, format: (Double) -> String) -> String? {
        guard abs(delta) >= threshold else { return nil }
        return (delta > 0 ? "+" : "−") + format(abs(delta))
    }

    static func highlights(days: [WeekDay], sleep: TimeInterval?, prevSleep: TimeInterval?, rhr: Double?, prevRHR: Double?,
                           loud: Double?, workouts: Int?, observations: Int) -> [String] {
        var lines: [String] = []
        let weekday = Date.FormatStyle.dateTime.weekday(.wide)

        if let sleep {
            var line = "Sleep averaged \(Format.duration(sleep)) a night"
            if let prevSleep {
                let diff = sleep - prevSleep
                line += abs(diff) < 10 * 60
                    ? ", about the same as the week before."
                    : ", \(Format.duration(abs(diff))) \(diff > 0 ? "more" : "less") than the week before."
            } else {
                line += "."
            }
            lines.append(line)
        }

        let nights = days.filter { $0.asleep != nil }
        if nights.count >= 2, let shortest = nights.min(by: { ($0.asleep ?? 0) < ($1.asleep ?? 0) }), let asleep = shortest.asleep {
            lines.append("Your shortest night ended \(shortest.day.formatted(weekday)) at \(Format.duration(asleep)).")
        }

        let full = days.filter { !$0.isPartial && $0.steps != nil }
        if let busiest = full.max(by: { ($0.steps ?? 0) < ($1.steps ?? 0) }), let steps = busiest.steps, steps > 0 {
            lines.append("Your most active day was \(busiest.day.formatted(weekday)) with \(Format.int(steps)) steps.")
        }

        if let rhr, let prevRHR, abs(rhr - prevRHR) >= 2 {
            lines.append("Resting heart rate averaged \(Format.int(rhr)) bpm, \(Format.int(abs(rhr - prevRHR))) bpm \(rhr > prevRHR ? "higher" : "lower") than the week before.")
        }
        if let workouts, workouts > 0 {
            lines.append("You logged \(workouts) workout\(workouts == 1 ? "" : "s").")
        }
        if let loud, loud >= 1 {
            lines.append("You spent \(Format.int(loud)) min above \(Format.int(InsightEngine.loudThreshold)) dBA.")
        }
        if observations > 0 {
            lines.append("Dayline noted \(observations) observation\(observations == 1 ? "" : "s").")
        }
        return lines
    }
}
