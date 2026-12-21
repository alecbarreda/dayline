import Foundation

/// A personal usual: the middle half of the user's own recent values.
struct UsualRange: Equatable {
    let low: Double
    let median: Double
    let high: Double
    let count: Int

    var range: ClosedRange<Double> { low...high }

    func contains(_ value: Double) -> Bool { range.contains(value) }
}

/// Single-day observations. Each rule runs on every recent day, so past days get their own
/// observations and each one is compared only with the days before it.
extension InsightEngine {
    static let dailyWindow = 14
    static let baselineMinimum = 10

    static func usual(_ values: [Double], minimum: Int = baselineMinimum) -> UsualRange? {
        guard values.count >= minimum,
              let low = Stats.percentile(values, 0.25),
              let median = Stats.median(values),
              let high = Stats.percentile(values, 0.75) else { return nil }
        return UsualRange(low: low, median: median, high: high, count: values.count)
    }

    static func group(for date: Date, now: Date, calendar: Calendar) -> Insight.Group {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return .today }
        return days < 7 ? .thisWeek : .earlier
    }

    static func dayStamp(_ day: Date, now: Date, calendar: Calendar, morning: Bool = false) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return morning ? "THIS MORNING" : "TODAY"
        case 1: return "YESTERDAY"
        case 2..<7: return Format.weekday(day)
        default: return Format.shortDate(day)
        }
    }

    static func eventStamp(_ date: Date, now: Date, calendar: Calendar) -> String {
        let day = dayStamp(date, now: now, calendar: calendar)
        return day == "TODAY" ? Format.clock(date) : "\(day) \(Format.clock(date))"
    }

    private static func key(_ day: Date) -> Int { Int(day.timeIntervalSince1970) }

    // MARK: - Runner

    static func dailyInsights(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        let lanes = input.enabledLanes
        let today = cal.startOfDay(for: input.now)
        guard let windowStart = cal.date(byAdding: .day, value: -(dailyWindow - 1), to: today) else { return [] }

        var result: [Insight] = []
        for (index, summary) in input.summaries.enumerated() where summary.day >= windowStart {
            let prior = Array(input.summaries[..<index].suffix(30))
            let recent = Array(input.summaries[..<index].suffix(dailyWindow - 1))

            if lanes.contains(.sleep) {
                if let insight = sleepVsUsual(summary, prior: prior, recent: recent, input: input) { result.append(insight) }
                if let insight = sleepTiming(summary, prior: prior, recent: recent, input: input) { result.append(insight) }
                if let insight = restlessNight(summary, prior: prior, recent: recent, input: input) { result.append(insight) }
            }
            if lanes.contains(.heart) {
                if let insight = restingHRDay(summary, prior: prior, recent: recent, input: input) { result.append(insight) }
                if let insight = hrvDay(summary, prior: prior, recent: recent, input: input) { result.append(insight) }
            }
            if lanes.contains(.movement), summary.day < today,
               let insight = activeDay(summary, prior: prior, recent: recent, input: input) {
                result.append(insight)
            }
        }

        if lanes.contains(.movement) {
            result += workoutRecaps(input)
            result += sedentaryInsights(input)
        }
        if lanes.isSuperset(of: [.heart, .sleep]) {
            result += sleepingHeartRateInsights(input)
        }
        return result
    }

    private static func series(_ summaries: [DailySummary], _ value: (DailySummary) -> Double?) -> [TrendPoint] {
        summaries.compactMap { s in value(s).map { TrendPoint(day: s.day, value: $0) } }
    }

    // MARK: - Sleep

    static func sleepVsUsual(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        guard let night = s.night, let u = usual(prior.compactMap { $0.night?.asleep }) else { return nil }
        let diff = night.asleep - u.median
        guard !u.contains(night.asleep), abs(diff) >= 30 * 60 else { return nil }
        let short = diff < 0
        let title = short ? "Shorter night than usual" : "Longer night than usual"

        return Insight(
            id: "sleep-usual-\(key(s.day))",
            kind: .measured,
            lane: .sleep,
            date: s.day,
            stamp: dayStamp(s.day, now: input.now, calendar: input.calendar, morning: true),
            group: group(for: s.day, now: input.now, calendar: input.calendar),
            title: title,
            sheetTitle: title,
            summary: "You slept **\(Format.duration(night.asleep))**, **\(Format.duration(abs(diff)))** \(short ? "less" : "more") than your usual of \(Format.duration(u.median)).",
            footnote: "Apple Health sleep · \(u.count) nights",
            detail: "You slept \(Format.duration(night.asleep)) the night ending \(s.day.formatted(.dateTime.weekday(.wide))), \(Format.duration(abs(diff))) \(short ? "less" : "more") than your usual of \(Format.duration(u.median)).",
            measured: [
                MeasuredRow(label: "Asleep", value: Format.duration(night.asleep)),
                MeasuredRow(label: "Your usual", value: Format.duration(u.median)),
                MeasuredRow(label: "Usual range", value: "\(Format.duration(u.low))–\(Format.duration(u.high))"),
                MeasuredRow(label: "Bedtime", value: Format.time12(night.bedtime))
            ],
            method: "Time asleep is compared with the middle half (25th–75th percentile) of your previous \(u.count) nights. Nights outside that range and at least 30 minutes from your median are reported.",
            caveat: "Measured by your Watch. One night is a data point, not a trend.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "Sleep · last \(recent.count + 1) nights", lane: .sleep, unit: .duration,
                points: series(recent + [s]) { $0.night?.asleep }, highlighted: [s.day], usual: u.range))
        )
    }

    static func sleepTiming(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        let cal = input.calendar
        guard let night = s.night,
              let bedUsual = usual(prior.compactMap { $0.night?.bedtimeMinutes(calendar: cal) }),
              let wakeUsual = usual(prior.compactMap { $0.night?.wakeMinutes(calendar: cal) }) else { return nil }

        let bed = night.bedtimeMinutes(calendar: cal), wake = night.wakeMinutes(calendar: cal)
        let bedShift = bed - bedUsual.median, wakeShift = wake - wakeUsual.median
        let threshold: Double = 45
        guard abs(bedShift) >= threshold || abs(wakeShift) >= threshold else { return nil }

        let bedtimeLeads = abs(bedShift) >= abs(wakeShift)
        let title: String
        if bedtimeLeads {
            title = bedShift > 0 ? "Later bedtime than usual" : "Earlier bedtime than usual"
        } else {
            title = wakeShift > 0 ? "Later wake-up than usual" : "Earlier wake-up than usual"
        }

        var parts: [String] = []
        if abs(bedShift) >= threshold {
            parts.append("You fell asleep at **\(Format.clock12(minutes: bed))**, about **\(Format.duration(abs(bedShift) * 60))** \(bedShift > 0 ? "later" : "earlier") than your usual \(Format.clock12(minutes: bedUsual.median)).")
        }
        if abs(wakeShift) >= threshold {
            parts.append("You woke at **\(Format.clock12(minutes: wake))**, about **\(Format.duration(abs(wakeShift) * 60))** \(wakeShift > 0 ? "later" : "earlier") than usual.")
        }
        let summary = parts.joined(separator: " ")

        let lead: (DailySummary) -> Double? = bedtimeLeads
            ? { $0.night?.bedtimeMinutes(calendar: cal) }
            : { $0.night?.wakeMinutes(calendar: cal) }
        let leadUsual = bedtimeLeads ? bedUsual : wakeUsual

        return Insight(
            id: "sleep-timing-\(key(s.day))",
            kind: .measured,
            lane: .sleep,
            date: s.day,
            stamp: dayStamp(s.day, now: input.now, calendar: cal, morning: true),
            group: group(for: s.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: summary,
            footnote: "Apple Health sleep · \(bedUsual.count) nights",
            detail: summary.replacingOccurrences(of: "**", with: ""),
            measured: [
                MeasuredRow(label: "Fell asleep", value: Format.clock12(minutes: bed)),
                MeasuredRow(label: "Usual bedtime", value: Format.clock12(minutes: bedUsual.median)),
                MeasuredRow(label: "Woke", value: Format.clock12(minutes: wake)),
                MeasuredRow(label: "Usual wake time", value: Format.clock12(minutes: wakeUsual.median))
            ],
            method: "Bedtime and wake time are compared with your median over the previous \(bedUsual.count) nights. A shift of \(Format.int(threshold)) minutes or more is reported.",
            caveat: "Timing, not a judgement. Regular timing tends to matter more than any single night.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "\(bedtimeLeads ? "Bedtime" : "Wake time") · last \(recent.count + 1) nights", lane: .sleep, unit: .clock,
                points: series(recent + [s], lead), highlighted: [s.day], usual: leadUsual.range))
        )
    }

    static func restlessNight(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        guard let night = s.night else { return nil }
        let cal = input.calendar

        if let u = usual(prior.compactMap { $0.night?.awake }),
           night.awake > u.high, night.awake - u.median >= 15 * 60, night.awake >= 20 * 60 {
            return Insight(
                id: "restless-\(key(s.day))",
                kind: .measured,
                lane: .sleep,
                date: s.day,
                stamp: dayStamp(s.day, now: input.now, calendar: cal, morning: true),
                group: group(for: s.day, now: input.now, calendar: cal),
                title: "Restless night",
                sheetTitle: "Restless night",
                summary: "You were awake in bed for **\(Format.duration(night.awake))**, more than your usual of \(Format.duration(u.median)).",
                footnote: "Sleep stages · \(u.count) nights",
                detail: "Your Watch recorded \(Format.duration(night.awake)) awake between falling asleep and getting up, compared with a usual \(Format.duration(u.median)).",
                measured: [
                    MeasuredRow(label: "Awake in bed", value: Format.duration(night.awake)),
                    MeasuredRow(label: "Your usual", value: Format.duration(u.median)),
                    MeasuredRow(label: "Asleep", value: Format.duration(night.asleep))
                ],
                method: "Awake time inside the main sleep period is compared with the 75th percentile of your previous \(u.count) nights. At least 20 minutes awake, and 15 more than your median, is reported.",
                caveat: "Brief wake-ups are normal and most aren't remembered.",
                evidence: .daySeries(DaySeriesEvidence(
                    title: "Awake in bed · last \(recent.count + 1) nights", lane: .sleep, unit: .duration,
                    points: series(recent + [s]) { $0.night?.awake }, highlighted: [s.day], usual: u.range))
            )
        }

        if let u = usual(prior.compactMap { $0.night?.deep }),
           night.deep < u.low, u.median - night.deep >= 15 * 60 {
            return Insight(
                id: "deep-sleep-\(key(s.day))",
                kind: .measured,
                lane: .sleep,
                date: s.day,
                stamp: dayStamp(s.day, now: input.now, calendar: cal, morning: true),
                group: group(for: s.day, now: input.now, calendar: cal),
                title: "Less deep sleep than usual",
                sheetTitle: "Less deep sleep than usual",
                summary: "You had **\(Format.duration(night.deep))** of deep sleep, under your usual of \(Format.duration(u.median)).",
                footnote: "Sleep stages · \(u.count) nights",
                detail: "Your Watch recorded \(Format.duration(night.deep)) of deep sleep, compared with a usual \(Format.duration(u.median)).",
                measured: [
                    MeasuredRow(label: "Deep sleep", value: Format.duration(night.deep)),
                    MeasuredRow(label: "Your usual", value: Format.duration(u.median)),
                    MeasuredRow(label: "Asleep", value: Format.duration(night.asleep))
                ],
                method: "Deep sleep is compared with the 25th percentile of your previous \(u.count) nights; 15 minutes or more under your median is reported.",
                caveat: "Sleep stages are estimated by the Watch from movement and heart rate.",
                evidence: .daySeries(DaySeriesEvidence(
                    title: "Deep sleep · last \(recent.count + 1) nights", lane: .sleep, unit: .duration,
                    points: series(recent + [s]) { $0.night?.deep }, highlighted: [s.day], usual: u.range))
            )
        }
        return nil
    }

    // MARK: - Heart

    static func restingHRDay(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        guard let rhr = s.restingHR, let u = usual(prior.compactMap(\.restingHR)) else { return nil }
        let diff = rhr - u.median
        guard !u.contains(rhr), abs(diff) >= 3 else { return nil }
        let higher = diff > 0
        let title = "Resting heart rate \(higher ? "higher" : "lower") than usual"
        let cal = input.calendar

        return Insight(
            id: "rhr-day-\(key(s.day))",
            kind: .measured,
            lane: .heart,
            date: s.day,
            stamp: dayStamp(s.day, now: input.now, calendar: cal),
            group: group(for: s.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: "**\(Format.int(rhr)) bpm**, \(Format.int(abs(diff))) bpm \(higher ? "above" : "below") your usual of \(Format.int(u.median)) bpm.",
            footnote: "Apple Health resting HR · \(u.count) days",
            detail: "Apple Health recorded a resting heart rate of \(Format.int(rhr)) bpm, \(Format.int(abs(diff))) bpm \(higher ? "above" : "below") your usual range of \(Format.int(u.low))–\(Format.int(u.high)) bpm.",
            measured: [
                MeasuredRow(label: "Resting heart rate", value: "\(Format.int(rhr)) bpm"),
                MeasuredRow(label: "Your usual", value: "\(Format.int(u.median)) bpm"),
                MeasuredRow(label: "Usual range", value: "\(Format.int(u.low))–\(Format.int(u.high)) bpm")
            ],
            method: "The day's resting heart rate is compared with the middle half of your previous \(u.count) days. Values outside it by 3 bpm or more from your median are reported.",
            caveat: higher
                ? "Short sleep, alcohol, illness, heat or a hard workout the day before can all raise it."
                : "Rest, recovery and improving fitness can all lower it.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "Resting heart rate · last \(recent.count + 1) days", lane: .heart, unit: .bpm,
                points: series(recent + [s]) { $0.restingHR }, highlighted: [s.day], usual: u.range))
        )
    }

    static func hrvDay(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        guard let hrv = s.hrv, let u = usual(prior.compactMap(\.hrv)), u.median > 0 else { return nil }
        let diff = hrv - u.median
        guard !u.contains(hrv), abs(diff) / u.median >= 0.15 else { return nil }
        let lower = diff < 0
        let title = "HRV \(lower ? "lower" : "higher") than usual"
        let cal = input.calendar

        return Insight(
            id: "hrv-day-\(key(s.day))",
            kind: .measured,
            lane: .heart,
            date: s.day,
            stamp: dayStamp(s.day, now: input.now, calendar: cal),
            group: group(for: s.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: "**\(Format.int(hrv)) ms**, about \(Format.int(abs(diff) / u.median * 100))% \(lower ? "below" : "above") your usual of \(Format.int(u.median)) ms.",
            footnote: "Apple Health HRV (SDNN) · \(u.count) days",
            detail: "Your heart rate variability averaged \(Format.int(hrv)) ms, outside your usual range of \(Format.int(u.low))–\(Format.int(u.high)) ms.",
            measured: [
                MeasuredRow(label: "HRV", value: "\(Format.int(hrv)) ms"),
                MeasuredRow(label: "Your usual", value: "\(Format.int(u.median)) ms"),
                MeasuredRow(label: "Usual range", value: "\(Format.int(u.low))–\(Format.int(u.high)) ms")
            ],
            method: "The day's average HRV is compared with the middle half of your previous \(u.count) days. A difference of 15% or more from your median is reported.",
            caveat: "HRV varies a lot from day to day. Short sleep, alcohol, training load and illness lower it.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "HRV · last \(recent.count + 1) days", lane: .heart, unit: .ms,
                points: series(recent + [s]) { $0.hrv }, highlighted: [s.day], usual: u.range))
        )
    }

    // MARK: - Movement

    static func activeDay(_ s: DailySummary, prior: [DailySummary], recent: [DailySummary], input: EngineInput) -> Insight? {
        guard let steps = s.steps, let u = usual(prior.compactMap(\.steps)) else { return nil }
        let window = recent.compactMap(\.steps)
        guard window.count >= 10, let most = window.max(), let least = window.min() else { return nil }

        let busiest = steps > most && steps >= u.median * 1.2
        let quietest = steps < least && steps <= u.median * 0.6
        guard busiest || quietest else { return nil }
        let days = window.count + 1
        let title = busiest ? "Most active day in \(days) days" : "Least active day in \(days) days"
        let cal = input.calendar

        return Insight(
            id: "active-day-\(key(s.day))",
            kind: .measured,
            lane: .movement,
            date: s.day,
            stamp: dayStamp(s.day, now: input.now, calendar: cal),
            group: group(for: s.day, now: input.now, calendar: cal),
            title: title,
            sheetTitle: title,
            summary: "**\(Format.int(steps)) steps**, \(busiest ? "more" : "fewer") than any of the \(window.count) days before. Your usual is \(Format.int(u.median)).",
            footnote: "Apple Health steps · \(days) days",
            detail: "You took \(Format.int(steps)) steps on \(s.day.formatted(.dateTime.weekday(.wide))), the \(busiest ? "most" : "fewest") in \(days) days. Your usual is \(Format.int(u.median)) a day.",
            measured: [
                MeasuredRow(label: "Steps", value: Format.int(steps)),
                MeasuredRow(label: "Your usual", value: Format.int(u.median)),
                MeasuredRow(label: busiest ? "Previous high" : "Previous low", value: Format.int(busiest ? most : least))
            ],
            method: "A complete day is compared with the \(window.count) days before it. It's reported when it beats all of them and is at least 20% above (or 40% below) your median.",
            caveat: "Measured by Apple Health. Weekends, travel and weather all change how much you move.",
            evidence: .daySeries(DaySeriesEvidence(
                title: "Steps · last \(days) days", lane: .movement, unit: .steps,
                points: series(recent + [s]) { $0.steps }, highlighted: [s.day], usual: u.range))
        )
    }

    static func workoutRecaps(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        let showHeart = input.enabledLanes.contains(.heart)
        return input.recentDays.flatMap { day -> [Insight] in
            let dayRecoveries = recoveries(in: day)
            return day.workouts.filter { $0.interval.duration >= 5 * 60 && $0.interval.start <= input.now }.map { workout -> Insight in
                let during = day.hr.filter { workout.interval.contains($0.date) }
                let average = showHeart ? Stats.mean(during.map(\.bpm)) : nil
                let peak = showHeart ? during.max(by: { $0.bpm < $1.bpm }) : nil
                let recovery = showHeart ? dayRecoveries.first(where: { abs($0.end.timeIntervalSince(workout.interval.end)) < 300 }) : nil
                let minutes = Format.duration(workout.interval.duration)
                let window = DateInterval(start: workout.interval.start.addingTimeInterval(-300), end: workout.interval.end.addingTimeInterval(420))

                var summary = "**\(minutes)** \(workout.name.lowercased())"
                if let average, let peak {
                    summary += ", averaging **\(Format.int(average)) bpm** and peaking at \(Format.int(peak.bpm)) bpm"
                }
                summary += "."
                if let recovery {
                    summary += " Your heart rate dropped **\(Format.int(recovery.drop)) bpm** in the first minute after."
                }

                var rows = [
                    MeasuredRow(label: "Duration", value: minutes),
                    MeasuredRow(label: "Time", value: "\(Format.time12(workout.interval.start))–\(Format.time12(workout.interval.end))")
                ]
                if let average { rows.append(MeasuredRow(label: "Average heart rate", value: "\(Format.int(average)) bpm")) }
                if let peak { rows.append(MeasuredRow(label: "Peak heart rate", value: "\(Format.int(peak.bpm)) bpm")) }
                if let recovery { rows.append(MeasuredRow(label: "One-minute recovery", value: "\(Format.int(recovery.drop)) bpm")) }

                return Insight(
                    id: "workout-\(key(workout.interval.start))",
                    kind: .measured,
                    lane: .movement,
                    date: workout.interval.start,
                    stamp: eventStamp(workout.interval.start, now: input.now, calendar: cal),
                    group: group(for: workout.interval.start, now: input.now, calendar: cal),
                    title: "\(workout.name), \(minutes)",
                    sheetTitle: workout.name,
                    summary: summary,
                    footnote: "Apple Health workout\(showHeart ? " + heart rate" : "")",
                    detail: summary.replacingOccurrences(of: "**", with: ""),
                    measured: rows,
                    method: "Heart-rate samples recorded during the workout are averaged; recovery is the drop from the end of exercise to one minute later.",
                    caveat: "Workout heart rate depends on effort, heat and hydration.",
                    evidence: .workout(WorkoutEvidence(
                        workout: workout, window: window,
                        series: showHeart ? day.hr.filter { window.contains($0.date) } : [],
                        average: average, peak: peak, recovery: recovery)),
                    marker: workout.interval
                )
            }
        }
    }

    /// Awake, stationary stretches, split wherever the Watch recorded no heart rate for
    /// 30 minutes (off the wrist or charging), so a charging Watch never counts as sitting.
    static func stillStretches(_ day: DayRecord, until end: Date) -> [DateInterval] {
        let times = day.hr.map(\.date).sorted()
        guard let first = times.first, let last = times.last else { return [] }
        let bounds = DateInterval(start: day.day, end: max(day.day, min(day.interval.end, end)))
        let inBed = day.sleep.map(\.interval)

        var still: [DateInterval] = []
        for seg in day.motion where seg.kind == .stationary {
            guard let clipped = seg.interval.intersection(with: bounds), clipped.duration > 0 else { continue }
            still += subtract(clipped, inBed)
        }

        var gaps: [DateInterval] = []
        if first.timeIntervalSince(bounds.start) > 1800 { gaps.append(DateInterval(start: bounds.start, end: first)) }
        for (a, b) in zip(times, times.dropFirst()) where b.timeIntervalSince(a) > 1800 {
            gaps.append(DateInterval(start: a, end: b))
        }
        if bounds.end.timeIntervalSince(last) > 1800 { gaps.append(DateInterval(start: last, end: bounds.end)) }

        return still.flatMap { subtract($0, gaps) }.filter { $0.duration >= 60 }
    }

    static func sedentaryInsights(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        let today = cal.startOfDay(for: input.now)
        var history: [TrendPoint] = []
        var result: [Insight] = []

        for day in input.recentDays {
            let end = cal.isDate(day.day, inSameDayAs: today) ? input.now : day.interval.end
            guard let longest = stillStretches(day, until: end).max(by: { $0.duration < $1.duration }) else { continue }
            defer { history.append(TrendPoint(day: day.day, value: longest.duration)) }

            guard let u = usual(history.map(\.value), minimum: 5),
                  longest.duration >= 2 * 3600,
                  longest.duration > u.high,
                  longest.duration - u.median >= 30 * 60 else { continue }

            let span = "\(Format.time12(longest.start)) to \(Format.time12(longest.end))"
            let source = day.motionFromWatch ? "your Watch's step count" : "your iPhone's motion sensor"
            result.append(Insight(
                id: "sedentary-\(key(day.day))",
                kind: .measured,
                lane: .movement,
                date: longest.start,
                stamp: eventStamp(longest.start, now: input.now, calendar: cal),
                group: group(for: day.day, now: input.now, calendar: cal),
                title: "Long stretch without moving",
                sheetTitle: "Long stretch without moving",
                summary: "You were still for **\(Format.duration(longest.duration))**, from \(span), longer than your usual longest of \(Format.duration(u.median)).",
                footnote: "Motion · \(u.count) days",
                detail: "From \(span) you didn't walk or exercise for \(Format.duration(longest.duration)). On a usual day your longest still stretch is about \(Format.duration(u.median)).",
                measured: [
                    MeasuredRow(label: "Longest still stretch", value: Format.duration(longest.duration)),
                    MeasuredRow(label: "From", value: Format.time12(longest.start)),
                    MeasuredRow(label: "To", value: Format.time12(longest.end)),
                    MeasuredRow(label: "Your usual longest", value: Format.duration(u.median))
                ],
                method: "Still time while awake comes from \(source). Stretches are cut wherever your Watch recorded no heart rate for 30 minutes, so time off the wrist isn't counted. Two hours or more, beyond 3 in 4 of your recent days, is reported.",
                caveat: "Riding in a car can count as still if your iPhone wasn't with you.",
                evidence: .daySeries(DaySeriesEvidence(
                    title: "Longest still stretch · last \(history.count + 1) days", lane: .movement, unit: .duration,
                    points: history + [TrendPoint(day: day.day, value: longest.duration)],
                    highlighted: [day.day], usual: u.range)),
                marker: longest
            ))
        }
        return result
    }

    // MARK: - Sleeping heart rate

    /// Average heart rate between falling asleep and waking, leaving out time awake in bed.
    static func sleepingHeartRate(night: NightSummary, records: [DayRecord]) -> Double? {
        let window = DateInterval(start: night.bedtime, end: max(night.wake, night.bedtime))
        let awake = records.flatMap(\.sleep).filter { $0.stage == .awake }.map(\.interval)
        let samples = records.flatMap(\.hr).filter { s in
            window.contains(s.date) && !awake.contains { $0.contains(s.date) }
        }
        guard samples.count >= 6 else { return nil }
        return Stats.mean(samples.map(\.bpm))
    }

    static func sleepingHeartRateInsights(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        var history: [TrendPoint] = []
        var result: [Insight] = []

        for (index, day) in input.recentDays.enumerated() {
            guard let night = input.summaries.first(where: { cal.isDate($0.day, inSameDayAs: day.day) })?.night else { continue }
            let records = index > 0 ? [input.recentDays[index - 1], day] : [day]
            guard let bpm = sleepingHeartRate(night: night, records: records) else { continue }
            defer { history.append(TrendPoint(day: day.day, value: bpm)) }

            guard let u = usual(history.map(\.value), minimum: 6),
                  bpm - u.median >= 3, bpm > u.high else { continue }
            let diff = bpm - u.median

            result.append(Insight(
                id: "sleeping-hr-\(key(day.day))",
                kind: .measured,
                lane: .heart,
                date: day.day,
                stamp: dayStamp(day.day, now: input.now, calendar: cal, morning: true),
                group: group(for: day.day, now: input.now, calendar: cal),
                title: "Higher heart rate while asleep",
                sheetTitle: "Higher heart rate while asleep",
                summary: "Your heart rate averaged **\(Format.int(bpm)) bpm** while you slept, **\(Format.int(diff)) bpm** above your usual of \(Format.int(u.median)).",
                footnote: "Heart rate during sleep · \(u.count) nights",
                detail: "Between \(Format.time12(night.bedtime)) and \(Format.time12(night.wake)) your heart rate averaged \(Format.int(bpm)) bpm, compared with a usual \(Format.int(u.median)) bpm on recent nights.",
                measured: [
                    MeasuredRow(label: "Sleeping heart rate", value: "\(Format.int(bpm)) bpm"),
                    MeasuredRow(label: "Your usual", value: "\(Format.int(u.median)) bpm"),
                    MeasuredRow(label: "Asleep", value: Format.duration(night.asleep))
                ],
                method: "Heart-rate samples between falling asleep and waking (time awake in bed left out) are averaged and compared with your previous \(u.count) nights. 3 bpm or more above your median, and above 3 in 4 nights, is reported.",
                caveat: "Illness, alcohol, a late meal, heat or stress can all raise sleeping heart rate. Not a diagnosis.",
                evidence: .daySeries(DaySeriesEvidence(
                    title: "Sleeping heart rate · last \(history.count + 1) nights", lane: .heart, unit: .bpm,
                    points: history + [TrendPoint(day: day.day, value: bpm)], highlighted: [day.day], usual: u.range))
            ))
        }
        return result
    }
}
