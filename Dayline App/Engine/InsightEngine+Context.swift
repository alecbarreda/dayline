import Foundation

/// How heart rate and movement filled the day, following the spec's
/// activation + context → interpretation table.
struct DayContext {
    var active: TimeInterval = 0
    var exercise: TimeInterval = 0
    var vehicle: TimeInterval = 0
    var still: TimeInterval = 0
    var longestStill: DateInterval?

    /// Elevated while moving or just after: physical activation.
    var physicalActivation: TimeInterval = 0
    /// Brief rises (under 5 min) while still: unexplained activation.
    var briefStillRises: TimeInterval = 0
    /// Sustained rises (5+ min) while still: possible mental or emotional arousal.
    var sustainedStillRises: TimeInterval = 0
    /// Elevated while still in a loud place.
    var loudRises: TimeInterval = 0
}

extension InsightEngine {
    static let briefRiseMargin: Double = 5

    // MARK: - Day in context

    static func subtract(_ interval: DateInterval, _ cuts: [DateInterval]) -> [DateInterval] {
        var pieces = [interval]
        for cut in cuts {
            pieces = pieces.flatMap { piece -> [DateInterval] in
                guard let overlap = piece.intersection(with: cut), overlap.duration > 0 else { return [piece] }
                var out: [DateInterval] = []
                if overlap.start > piece.start { out.append(DateInterval(start: piece.start, end: overlap.start)) }
                if overlap.end < piece.end { out.append(DateInterval(start: overlap.end, end: piece.end)) }
                return out
            }
        }
        return pieces
    }

    static func dayContext(_ day: DayRecord, seated: ClosedRange<Double>?, until end: Date) -> DayContext {
        var ctx = DayContext()
        let bounds = DateInterval(start: day.day, end: max(day.day, min(day.interval.end, end)))
        let sleep = day.sleep.map(\.interval)

        for seg in day.motion {
            guard let clipped = seg.interval.intersection(with: bounds), clipped.duration > 0 else { continue }
            switch seg.kind {
            case .walking:
                ctx.active += clipped.duration
            case .running, .cycling:
                ctx.active += clipped.duration
                ctx.exercise += clipped.duration
            case .automotive:
                ctx.vehicle += clipped.duration
            case .stationary:
                for piece in subtract(clipped, sleep) {
                    ctx.still += piece.duration
                    if piece.duration > (ctx.longestStill?.duration ?? 0) { ctx.longestStill = piece }
                }
            case .unknown:
                break
            }
        }
        let workoutTime = day.workouts.compactMap { $0.interval.intersection(with: bounds)?.duration }.reduce(0, +)
        ctx.exercise = max(ctx.exercise, workoutTime)

        guard let seated else { return ctx }
        let sustained = activations(in: day, seated: seated).map(\.interval)
        let samples = day.hr.filter { bounds.contains($0.date) }.sorted { $0.date < $1.date }

        for (i, sample) in samples.enumerated() where !day.isAsleep(at: sample.date) && sample.bpm > seated.upperBound {
            let next = i + 1 < samples.count ? samples[i + 1].date : sample.date.addingTimeInterval(300)
            let weight = min(max(next.timeIntervalSince(sample.date), 0), 600)
            let kind = day.motion(at: sample.date) ?? .unknown
            let inWorkout = day.workouts.contains { $0.interval.contains(sample.date) }

            if kind == .walking || kind.isExercise || inWorkout || recentlyActive(day, at: sample.date) {
                ctx.physicalActivation += weight
            } else if kind == .stationary {
                if isLoud(day, at: sample.date) {
                    ctx.loudRises += weight
                } else if sustained.contains(where: { $0.contains(sample.date) }) {
                    ctx.sustainedStillRises += weight
                } else if sample.bpm > seated.upperBound + briefRiseMargin {
                    ctx.briefStillRises += weight
                }
            }
        }
        return ctx
    }

    // MARK: - Recurring activation

    static func partOfDay(_ date: Date, calendar: Calendar) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "morning"
        case 12..<17: "afternoon"
        case 17..<22: "evening"
        default: "night"
        }
    }

    static func recurringActivationInsight(_ input: EngineInput) -> Insight? {
        let cal = input.calendar
        guard let seated = seatedRange(input.recentDays) else { return nil }
        let episodes = input.recentDays.flatMap { activations(in: $0, seated: seated) }
        let days = Set(episodes.map { cal.startOfDay(for: $0.interval.start) }).count
        guard days >= 3, let last = episodes.last else { return nil }

        let parts = Dictionary(grouping: episodes) { partOfDay($0.interval.start, calendar: cal) }
        let common = parts.max { $0.value.count < $1.value.count }?.key ?? "afternoon"
        let lift = Stats.mean(episodes.map { $0.meanBPM - seated.upperBound }) ?? 0
        let longest = episodes.map(\.interval.duration).max() ?? 0
        let span = input.recentDays.count

        return Insight(
            id: "recurring-activation",
            kind: .pattern,
            lane: .heart,
            date: last.interval.start,
            stamp: "\(span) DAYS",
            group: .thisWeek,
            title: "Recurring activation while still",
            sheetTitle: "Recurring activation while still",
            summary: "Your heart rate rose while you were still on **\(days) of the last \(span) days**, most often in the **\(common)**.",
            footnote: "\(episodes.count) episodes · seated range \(Format.int(seated.lowerBound))–\(Format.int(seated.upperBound)) bpm",
            detail: "Dayline found \(episodes.count) stretches of \(Format.int(minActivationMinutes))+ minutes when your heart rate stayed above your seated range while your Watch recorded no movement, on \(days) different days. Most happened in the \(common).",
            measured: [
                MeasuredRow(label: "Episodes (\(span) days)", value: "\(episodes.count)"),
                MeasuredRow(label: "Days with an episode", value: "\(days)"),
                MeasuredRow(label: "Most common time", value: common.capitalized),
                MeasuredRow(label: "Average rise above range", value: "+\(Format.int(lift)) bpm"),
                MeasuredRow(label: "Longest episode", value: "\(Format.int(longest / 60)) min")
            ],
            method: "Each episode is a run of \(Format.int(minActivationMinutes))+ minutes above the 90th percentile of your seated range, while stationary, not just after walking or exercise, and not in a loud place. Days with at least one episode are counted over the last \(span) days.",
            caveat: "A recurring pattern, not a diagnosis. Meetings, caffeine and stress can all play a part.",
            evidence: .recurring(RecurringActivationEvidence(episodes: episodes, days: days, seated: seated))
        )
    }

    // MARK: - Heart-rate recovery

    /// Drop in heart rate one minute after each workout or sustained run/ride.
    static func recoveries(in day: DayRecord) -> [Recovery] {
        var ends = day.workouts.map { ($0.interval.end, $0.name) }
        for seg in day.motion where seg.kind.isExercise && seg.interval.duration >= 600 {
            if !ends.contains(where: { abs($0.0.timeIntervalSince(seg.interval.end)) < 300 }) {
                ends.append((seg.interval.end, seg.kind.label))
            }
        }
        return ends.sorted { $0.0 < $1.0 }.compactMap { end, name in
            let target = end.addingTimeInterval(60)
            guard let peak = day.hr.filter({ $0.date <= end && $0.date >= end.addingTimeInterval(-180) }).max(by: { $0.bpm < $1.bpm }),
                  let after = day.hr.filter({ abs($0.date.timeIntervalSince(target)) <= 30 })
                    .min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) }),
                  peak.bpm > after.bpm else { return nil }
            return Recovery(end: end, name: name, peak: peak, after: after)
        }
    }

    static func recoveryInsight(_ input: EngineInput) -> Insight? {
        let cal = input.calendar
        guard let dayIndex = input.recentDays.lastIndex(where: { !recoveries(in: $0).isEmpty }),
              let latest = recoveries(in: input.recentDays[dayIndex]).last else { return nil }
        let day = input.recentDays[dayIndex]
        guard (cal.dateComponents([.day], from: day.day, to: cal.startOfDay(for: input.now)).day ?? 99) <= 3 else { return nil }

        let history = input.summaries.suffix(30).compactMap { s in s.hrRecovery.map { TrendPoint(day: s.day, value: $0) } }
        let prior = history.filter { !cal.isDate($0.day, inSameDayAs: day.day) }.map(\.value)
        guard prior.count >= 3, let usual = Stats.median(prior) else { return nil }

        let diff = latest.drop - usual
        let verdict = abs(diff) < 4 ? "about your usual" : diff < 0 ? "slower than your usual" : "faster than your usual"
        let title = abs(diff) < 4 ? "Heart rate recovered as usual" : diff < 0 ? "Slower recovery after your workout" : "Faster recovery after your workout"
        let series = day.hr.filter { $0.date >= latest.end.addingTimeInterval(-600) && $0.date <= latest.end.addingTimeInterval(300) }
        let isToday = cal.isDate(day.day, inSameDayAs: input.now)

        return Insight(
            id: "recovery",
            kind: .measured,
            lane: .heart,
            date: latest.end,
            stamp: isToday ? Format.clock(latest.end) : "\(Format.weekday(day.day)) \(Format.clock(latest.end))",
            group: isToday ? .today : .thisWeek,
            title: title,
            sheetTitle: title,
            summary: "One minute after your \(latest.name.lowercased()), your heart rate dropped **\(Format.int(latest.drop)) bpm**, \(verdict) of **\(Format.int(usual)) bpm**.",
            footnote: "Heart rate recovery · \(prior.count) workouts",
            detail: "Your heart rate went from \(Format.int(latest.peak.bpm)) bpm at the end of your \(latest.name.lowercased()) to \(Format.int(latest.after.bpm)) bpm a minute later. Your usual one-minute drop is \(Format.int(usual)) bpm.",
            measured: [
                MeasuredRow(label: "Heart rate at the end", value: "\(Format.int(latest.peak.bpm)) bpm"),
                MeasuredRow(label: "One minute later", value: "\(Format.int(latest.after.bpm)) bpm"),
                MeasuredRow(label: "Drop", value: "\(Format.int(latest.drop)) bpm"),
                MeasuredRow(label: "Your usual drop", value: "\(Format.int(usual)) bpm")
            ],
            method: "The highest heart rate in the last 3 minutes of exercise is compared with the reading closest to one minute after it ended. Your usual is the median over your last 30 days of workouts; a difference of 4 bpm or more is called out.",
            caveat: "Recovery depends on how hard you finished, heat and hydration. Not a fitness assessment.",
            evidence: .recovery(RecoveryEvidence(recovery: latest, series: series, usualDrop: usual, history: history))
        )
    }

    // MARK: - Sleep → next-day activity

    static func sleepActivityEvidence(_ summaries: [DailySummary], now: Date, calendar: Calendar) -> SleepActivityEvidence? {
        let durations = summaries.suffix(90).compactMap { $0.night?.asleep }
        guard durations.count >= 14, let threshold = Stats.percentile(durations, 0.15) else { return nil }

        let points = summaries.suffix(31)
            .filter { !calendar.isDate($0.day, inSameDayAs: now) }
            .compactMap { s -> SleepActivityPoint? in
                guard let night = s.night, let steps = s.steps else { return nil }
                return SleepActivityPoint(day: s.day, asleep: night.asleep, steps: steps, isShort: night.asleep < threshold)
            }
        let short = points.filter(\.isShort).map(\.steps)
        let other = points.filter { !$0.isShort }.map(\.steps)
        guard short.count >= 2, other.count >= 7,
              let shortMean = Stats.mean(short), let otherMean = Stats.mean(other),
              abs(otherMean - shortMean) >= 1000 else { return nil }
        return SleepActivityEvidence(points: points, threshold: threshold, shortSteps: shortMean, otherSteps: otherMean)
    }

    static func sleepActivityInsight(_ input: EngineInput) -> Insight? {
        guard let ev = sleepActivityEvidence(input.summaries, now: input.now, calendar: input.calendar) else { return nil }
        let gap = abs(ev.otherSteps - ev.shortSteps)
        let fewer = ev.shortSteps < ev.otherSteps
        let gapText = Format.int((gap / 100).rounded() * 100)
        let shortCount = ev.points.filter(\.isShort).count

        return Insight(
            id: "sleep-activity",
            kind: .inferred,
            lane: .movement,
            date: ev.points.last?.day ?? input.now,
            stamp: "30 DAYS",
            group: .thisWeek,
            title: fewer ? "Shorter nights, quieter days" : "Shorter nights, busier days",
            sheetTitle: fewer ? "Shorter nights, quieter days" : "Shorter nights, busier days",
            summary: "On days after a night under **\(Format.duration(ev.threshold))**, you took about **\(gapText) \(fewer ? "fewer" : "more") steps** than after longer nights.",
            footnote: "Sleep + steps · \(shortCount) short nights, 30 days",
            detail: "After your \(shortCount) shortest nights this month you averaged \(Format.int(ev.shortSteps)) steps the next day, compared with \(Format.int(ev.otherSteps)) after the other nights.",
            measured: [
                MeasuredRow(label: "Steps after short nights", value: Format.int(ev.shortSteps)),
                MeasuredRow(label: "Steps after other nights", value: Format.int(ev.otherSteps)),
                MeasuredRow(label: "Short nights (30 days)", value: "\(shortCount)"),
                MeasuredRow(label: "Short means under", value: Format.duration(ev.threshold))
            ],
            method: "Each complete day in the last 30 is paired with the night before it. Nights under your 15th-percentile sleep duration are compared with the rest; a gap of 1,000 steps or more is reported.",
            caveat: "An association, not a cause. Weekends, weather and plans also change how much you move.",
            evidence: .sleepActivity(ev)
        )
    }

    // MARK: - Baseline changes

    static func baselineChangeInsights(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        let lanes = input.enabledLanes
        var result: [Insight] = []
        let complete = input.summaries.filter { !cal.isDate($0.day, inSameDayAs: input.now) }

        if lanes.contains(.movement) {
            let recent = complete.suffix(7).compactMap(\.steps)
            let before = complete.dropLast(7).suffix(21).compactMap(\.steps)
            if recent.count >= 5, before.count >= 14,
               let r = Stats.mean(recent), let b = Stats.mean(before), b > 0, abs(r / b - 1) >= 0.15,
               let series = trend(.steps, summaries: input.summaries, window: 30, now: input.now, calendar: cal) {
                let pct = Format.int(abs(r / b - 1) * 100)
                let dir = r < b ? "down" : "up"
                result.append(Insight(
                    id: "steps-change",
                    kind: .measured,
                    lane: .movement,
                    date: complete.last?.day ?? input.now,
                    stamp: "7 DAYS",
                    group: .thisWeek,
                    title: "Daily steps \(dir) \(pct)%",
                    sheetTitle: "Daily steps \(dir) \(pct)%",
                    summary: "You averaged **\(Format.int(r)) steps** over the last 7 days, compared with **\(Format.int(b))** over the 3 weeks before.",
                    footnote: "Apple Health steps · 28 days",
                    detail: "You averaged \(Format.int(r)) steps a day this week, \(pct)% \(r < b ? "fewer" : "more") than your \(Format.int(b)) over the previous three weeks.",
                    measured: [
                        MeasuredRow(label: "Last 7 days", value: Format.int(r)),
                        MeasuredRow(label: "Previous 21 days", value: Format.int(b))
                    ],
                    method: "The mean of your last 7 complete days is compared with the 21 days before them. Changes of 15% or more are reported.",
                    caveat: "Measured by Apple Health. Travel, weather and illness all change daily movement.",
                    evidence: .trend(series)
                ))
            }

            if let pace = trend(.walkingPace, summaries: input.summaries, window: 30, now: input.now, calendar: cal) {
                let values = pace.points.map(\.value)
                if values.count >= 21, let early = Stats.mean(Array(values.prefix(7))), let late = Stats.mean(Array(values.suffix(7))), abs(late - early) >= 0.15 {
                    let dir = late < early ? "slower" : "faster"
                    result.append(Insight(
                        id: "pace-change",
                        kind: .measured,
                        lane: .movement,
                        date: pace.points.last?.day ?? input.now,
                        stamp: "30 DAYS",
                        group: .thisWeek,
                        title: "Walking pace is \(dir)",
                        sheetTitle: "Walking pace is \(dir)",
                        summary: "Your walking pace averaged **\(String(format: "%.1f", late)) mph** this week, compared with **\(String(format: "%.1f", early)) mph** a month ago.",
                        footnote: "Apple Health walking speed · 30 days",
                        detail: "Your walking pace averaged \(String(format: "%.2f", late)) mph over the last 7 days and \(String(format: "%.2f", early)) mph in the first week of the month.",
                        measured: [
                            MeasuredRow(label: "Last 7 days", value: String(format: "%.2f mph", late)),
                            MeasuredRow(label: "First 7 days", value: String(format: "%.2f mph", early))
                        ],
                        method: "Apple Health's walking speed is averaged over the first and last 7 days of the 30-day window. Changes of 0.15 mph or more are reported.",
                        caveat: "Pace changes with shoes, terrain and who you walk with.",
                        evidence: .trend(pace)
                    ))
                }
            }
        }

        if lanes.contains(.sound), let series = trend(.loudTime, summaries: input.summaries, window: 30, now: input.now, calendar: cal) {
            let prior = series.points.dropLast().map(\.value)
            if let today = series.points.last, let high = Stats.percentile(prior, 0.9), today.value >= max(high, 20) {
                result.append(Insight(
                    id: "loud-day",
                    kind: .measured,
                    lane: .sound,
                    date: today.day,
                    stamp: cal.isDate(today.day, inSameDayAs: input.now) ? "TODAY" : Format.weekday(today.day),
                    group: cal.isDate(today.day, inSameDayAs: input.now) ? .today : .thisWeek,
                    title: "A louder day than usual",
                    sheetTitle: "A louder day than usual",
                    summary: "You've spent **\(Format.int(today.value)) min** above \(Format.int(loudThreshold)) dBA, more than 9 in 10 of your days this month.",
                    footnote: "Environmental sound · 30 days",
                    detail: "Your Watch measured \(Format.int(today.value)) minutes above \(Format.int(loudThreshold)) dBA. On 90% of your days this month it was under \(Format.int(high)) minutes.",
                    measured: [
                        MeasuredRow(label: "Loud time", value: "\(Format.int(today.value)) min"),
                        MeasuredRow(label: "Your 90th percentile", value: "\(Format.int(high)) min")
                    ],
                    method: "Minutes of environmental sound at or above \(Format.int(loudThreshold)) dBA are compared with the 90th percentile of your last 30 days.",
                    caveat: "Only levels are measured; your Watch never records audio.",
                    evidence: .trend(series)
                ))
            }
        }
        return result
    }
}
