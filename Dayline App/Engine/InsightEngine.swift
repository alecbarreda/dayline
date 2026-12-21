import Foundation

struct EngineInput {
    var now: Date
    var calendar: Calendar = .current
    /// One entry per day, oldest first; the last entry is today.
    var summaries: [DailySummary]
    /// Detailed records for recent days, oldest first.
    var recentDays: [DayRecord]
    var enabledLanes: Set<Lane> = Set(Lane.allCases)
}

/// Turns raw readings into observations. Every rule compares the user against
/// their own history, never a population norm.
enum InsightEngine {
    static let minActivationMinutes: Double = 5
    static let minActivationLift: Double = 8
    static let loudThreshold: Double = 80
    static let loudEveningMinutes: Double = 15
    static let higherRHRMargin: Double = 4
    static let bedtimeShiftMinutes: Double = 20

    static func insights(for input: EngineInput) -> [Insight] {
        let lanes = input.enabledLanes
        var result: [Insight] = []

        if lanes.isSuperset(of: [.heart, .movement]) {
            result += activationInsights(input)
        }
        if lanes.isSuperset(of: [.heart, .sleep]), let insight = shortSleepInsight(input) {
            result.append(insight)
        }
        if lanes.isSuperset(of: [.heart, .sound]), let insight = loudEveningInsight(input) {
            result.append(insight)
        }
        if lanes.contains(.sleep), let insight = bedtimeInsight(input) {
            result.append(insight)
        }
        if lanes.isSuperset(of: [.heart, .movement]) {
            if let insight = recurringActivationInsight(input) { result.append(insight) }
            if let insight = recoveryInsight(input) { result.append(insight) }
        }
        if lanes.isSuperset(of: [.sleep, .movement]), let insight = sleepActivityInsight(input) {
            result.append(insight)
        }
        if lanes.contains(.heart) {
            result += measuredInsights(input)
        }
        result += baselineChangeInsights(input)
        result += dailyInsights(input)
        result += patternInsights(input)

        return result.sorted {
            if $0.group != $1.group { return $0.group.rank < $1.group.rank }
            return $0.date > $1.date
        }
    }

    // MARK: - Seated range & activation

    static func recentlyActive(_ day: DayRecord, at date: Date) -> Bool {
        day.motion.contains { seg in
            (seg.kind == .walking || seg.kind.isExercise)
                && seg.interval.start <= date
                && date.timeIntervalSince(seg.interval.end) < 600
        }
    }

    static func isSeated(_ day: DayRecord, _ sample: HRSample) -> Bool {
        day.motion(at: sample.date) == .stationary
            && !day.isAsleep(at: sample.date)
            && !recentlyActive(day, at: sample.date)
    }

    /// 10th–90th percentile of heart rate while awake and stationary.
    static func seatedRange(_ days: [DayRecord]) -> ClosedRange<Double>? {
        let values = days.flatMap { day in day.hr.filter { isSeated(day, $0) }.map(\.bpm) }
        guard values.count >= 30,
              let lo = Stats.percentile(values, 0.10),
              let hi = Stats.percentile(values, 0.90) else { return nil }
        return lo.rounded()...hi.rounded()
    }

    static func activations(in day: DayRecord, seated: ClosedRange<Double>) -> [Activation] {
        var runs: [[HRSample]] = []
        var current: [HRSample] = []

        for sample in day.hr.sorted(by: { $0.date < $1.date }) {
            let qualifies = sample.bpm > seated.upperBound && isSeated(day, sample) && !isLoud(day, at: sample.date)
            if qualifies, let last = current.last, sample.date.timeIntervalSince(last.date) <= 360 {
                current.append(sample)
            } else {
                if !current.isEmpty { runs.append(current) }
                current = qualifies ? [sample] : []
            }
        }
        if !current.isEmpty { runs.append(current) }

        return runs.compactMap { run in
            guard let first = run.first, let last = run.last,
                  let peak = run.max(by: { $0.bpm < $1.bpm }),
                  let mean = Stats.mean(run.map(\.bpm)) else { return nil }
            let interval = DateInterval(start: first.date, end: last.date.addingTimeInterval(60))
            guard interval.duration / 60 >= minActivationMinutes,
                  mean - seated.upperBound >= minActivationLift else { return nil }
            return Activation(interval: interval, peak: peak, meanBPM: mean)
        }
    }

    static func activationInsights(_ input: EngineInput) -> [Insight] {
        let cal = input.calendar
        guard let seated = seatedRange(input.recentDays) else { return [] }
        let seatedDays = input.recentDays.filter { day in day.hr.contains { isSeated(day, $0) } }.count

        return input.recentDays.flatMap { day -> [Insight] in
            let found = activations(in: day, seated: seated)
            guard let activation = found.last else { return [] }

            let mid = activation.interval.start.addingTimeInterval(activation.interval.duration / 2)
            let window = DateInterval(start: mid.addingTimeInterval(-1800), end: mid.addingTimeInterval(1800))
            let series = day.hr.filter { window.contains($0.date) }
            let windowSound = day.sound.filter { $0.interval.intersects(window) }.map(\.dBA)
            let soundRange = windowSound.min().flatMap { lo in windowSound.max().map { lo...$0 } }
            let soundAtPeak = day.sound.first { $0.interval.contains(activation.peak.date) }?.dBA
            let motion = day.motion(at: activation.peak.date) ?? .stationary

            let lift = activation.meanBPM - seated.upperBound
            let liftText = lift >= 10 ? Format.int((lift / 5).rounded() * 5) : Format.int(lift)
            let minutes = Format.int(activation.interval.duration / 60)
            let range = "\(Format.int(seated.lowerBound))–\(Format.int(seated.upperBound)) bpm"

            var rows = [
                MeasuredRow(label: "Peak heart rate", value: "\(Format.int(activation.peak.bpm)) bpm"),
                MeasuredRow(label: "Above seated range", value: "\(minutes) min"),
                MeasuredRow(label: "Motion", value: motion.label)
            ]
            if let soundAtPeak {
                rows.append(MeasuredRow(label: "Sound at the time", value: "\(Format.int(soundAtPeak)) dBA"))
            }

            let evidence = ActivationEvidence(
                activation: activation, window: window, series: series, seated: seated,
                motion: motion, soundRange: soundRange, soundAtPeak: soundAtPeak
            )

            return [Insight(
                id: "activation-\(Int(activation.interval.start.timeIntervalSince1970))",
                kind: .inferred,
                lane: .heart,
                date: activation.interval.start,
                stamp: eventStamp(activation.interval.start, now: input.now, calendar: cal),
                group: group(for: day.day, now: input.now, calendar: cal),
                title: "Heart rate rose while you were still",
                sheetTitle: "Unexplained activation",
                summary: "About **\(liftText) bpm** above your seated range for \(minutes) minutes, with no movement recorded. This may reflect mental or emotional arousal.",
                footnote: "Seated range \(range) · \(seatedDays) days",
                detail: "Your heart rate stayed about \(liftText) bpm above your seated range for \(minutes) minutes while your Watch recorded no movement. This may reflect mental or emotional arousal; other explanations are possible.",
                measured: rows,
                method: "Heart rate above the 90th percentile of your seated range (\(range), \(seatedDays) days) for \(Format.int(minActivationMinutes))+ minutes, while you were stationary, had not just been walking or exercising, and it wasn't loud around you.",
                caveat: "An observation, not a medical assessment.",
                evidence: .activation(evidence),
                marker: activation.interval
            )]
        }
    }

    // MARK: - Short sleep → resting HR

    static func shortSleepEvidence(_ summaries: [DailySummary]) -> ShortSleepEvidence? {
        let durations = summaries.suffix(90).compactMap { $0.night?.asleep }
        guard durations.count >= 14,
              let threshold = Stats.percentile(durations, 0.15),
              let usual = Stats.median(summaries.suffix(30).compactMap(\.restingHR)) else { return nil }

        func point(_ s: DailySummary) -> NightPoint? {
            guard let night = s.night else { return nil }
            let isShort = night.asleep < threshold
            let higher = isShort && (s.restingHR.map { $0 >= usual + higherRHRMargin } ?? false)
            return NightPoint(day: s.day, asleep: night.asleep, restingHR: s.restingHR, isShort: isShort, isHigher: higher)
        }

        let month = summaries.suffix(30).compactMap(point)
        let lastShorts = month.filter { $0.isShort && $0.restingHR != nil }.suffix(4)
        let higher = lastShorts.filter(\.isHigher).count
        guard lastShorts.count >= 2, higher >= 2, higher * 2 >= lastShorts.count else { return nil }

        return ShortSleepEvidence(
            nights: Array(summaries.suffix(14).compactMap(point)),
            threshold: threshold,
            usualRHR: usual,
            shortCount: lastShorts.count,
            higherCount: higher,
            lastNight: summaries.last.flatMap(point)
        )
    }

    static func shortSleepInsight(_ input: EngineInput) -> Insight? {
        guard let ev = shortSleepEvidence(input.summaries) else { return nil }
        let last = ev.lastNight
        let thisMorning = last.map { $0.isHigher && input.calendar.isDate($0.day, inSameDayAs: input.now) } ?? false
        let tally = "\(ev.higherCount) of your last \(ev.shortCount) short nights"
        let usual = Format.int(ev.usualRHR)

        let summary: String
        let detail: String
        if thisMorning, let last, let rhr = last.restingHR {
            let lift = Format.int(rhr - ev.usualRHR)
            summary = "After **\(Format.duration(last.asleep))** of sleep, your resting heart rate this morning was **\(lift) bpm** above your usual. This has happened after \(tally)."
            detail = "After \(Format.duration(last.asleep)) of sleep, your resting heart rate this morning was \(lift) bpm above your usual. The same thing happened after \(tally)."
        } else {
            summary = "Your resting heart rate was at least **\(Format.int(higherRHRMargin)) bpm** above your usual the morning after **\(tally)**."
            detail = summary.replacingOccurrences(of: "**", with: "")
        }

        var rows: [MeasuredRow] = []
        if let last {
            rows.append(MeasuredRow(label: "Last night's sleep", value: Format.duration(last.asleep)))
            if let rhr = last.restingHR {
                rows.append(MeasuredRow(label: "Resting HR this morning", value: "\(Format.int(rhr)) bpm"))
            }
        }
        rows.append(MeasuredRow(label: "Your usual resting HR", value: "\(usual) bpm"))
        rows.append(MeasuredRow(label: "Short nights, higher RHR after", value: "\(ev.higherCount) of \(ev.shortCount)"))

        return Insight(
            id: "short-sleep",
            kind: .inferred,
            lane: .sleep,
            date: last?.day ?? input.now,
            stamp: thisMorning ? "THIS MORNING" : "30 DAYS",
            group: thisMorning ? .today : .thisWeek,
            title: "Short sleep, higher resting heart rate",
            sheetTitle: "Short sleep, higher resting heart rate",
            summary: summary,
            footnote: "Short = under \(Format.duration(ev.threshold)) · 30 days",
            detail: detail,
            measured: rows,
            method: "Nights shorter than your 15th percentile (\(Format.duration(ev.threshold)) over your sleep history) were compared with the resting heart rate Apple Health recorded the next morning. “Higher” means at least \(Format.int(higherRHRMargin)) bpm above your 30-day median.",
            caveat: "An association across a few nights, not a cause.",
            evidence: .shortSleep(ev)
        )
    }

    // MARK: - Loud evenings → heart rate

    private struct Evening {
        let day: DayRecord
        let loudMinutes: Double
        let loudHR: Double?
        let eveningHR: Double?
        let stretch: DateInterval?
        let stretchSamples: [SoundSample]
    }

    static func isLoud(_ day: DayRecord, at date: Date) -> Bool {
        day.sound.contains { $0.dBA >= loudThreshold && $0.interval.contains(date) }
    }

    private static func usable(_ day: DayRecord, _ sample: HRSample) -> Bool {
        guard !day.isAsleep(at: sample.date) else { return false }
        let kind = day.motion(at: sample.date) ?? .unknown
        return !kind.isExercise && kind != .automotive
    }

    private static func evening(_ day: DayRecord, now: Date) -> Evening {
        let start = day.day.addingTimeInterval(18 * 3600)
        let end = min(day.day.addingTimeInterval(24 * 3600), now)
        guard end > start else {
            return Evening(day: day, loudMinutes: 0, loudHR: nil, eveningHR: nil, stretch: nil, stretchSamples: [])
        }
        let window = DateInterval(start: start, end: end)

        let loud = day.sound
            .filter { $0.dBA >= loudThreshold && $0.interval.intersects(window) }
            .sorted { $0.interval.start < $1.interval.start }
        let minutes = loud.reduce(0) { $0 + ($1.interval.intersection(with: window)?.duration ?? 0) } / 60

        var chains: [[SoundSample]] = []
        for s in loud {
            if let last = chains.last?.last, s.interval.start.timeIntervalSince(last.interval.end) <= 120 {
                chains[chains.count - 1].append(s)
            } else {
                chains.append([s])
            }
        }
        func span(_ chain: [SoundSample]) -> TimeInterval {
            guard let first = chain.first, let last = chain.last else { return 0 }
            return last.interval.end.timeIntervalSince(first.interval.start)
        }
        let longest = chains.max { span($0) < span($1) }
        let stretch = longest.flatMap { chain in
            chain.first.flatMap { first in chain.last.map { DateInterval(start: first.interval.start, end: $0.interval.end) } }
        }

        let hr = day.hr.filter { window.contains($0.date) && usable(day, $0) }
        let loudHR = hr.filter { s in loud.contains { $0.interval.contains(s.date) } }
        let sevenToEleven = DateInterval(start: day.day.addingTimeInterval(19 * 3600), end: day.day.addingTimeInterval(23 * 3600))
        let typical = hr.filter { sevenToEleven.contains($0.date) }

        return Evening(
            day: day,
            loudMinutes: minutes,
            loudHR: Stats.mean(loudHR.map(\.bpm)),
            eveningHR: Stats.mean(typical.map(\.bpm)),
            stretch: stretch,
            stretchSamples: longest ?? []
        )
    }

    static func loudEveningEvidence(_ days: [DayRecord], now: Date) -> LoudEveningEvidence? {
        let evenings = days.suffix(7).map { evening($0, now: now) }
        let loud = evenings.filter { $0.loudMinutes >= loudEveningMinutes && $0.loudHR != nil }
        let quiet = evenings.filter { $0.loudMinutes < loudEveningMinutes && $0.eveningHR != nil }
        guard loud.count >= 2, !quiet.isEmpty,
              let loudHR = Stats.mean(loud.compactMap(\.loudHR)),
              let quietHR = Stats.mean(quiet.compactMap(\.eveningHR)),
              loudHR - quietHR >= 5,
              let featured = loud.max(by: { ($0.stretch?.duration ?? 0) < ($1.stretch?.duration ?? 0) }),
              let stretch = featured.stretch else { return nil }

        let diffs = loud.compactMap(\.loudHR).map { $0 - quietHR }
        let window = DateInterval(start: stretch.start.addingTimeInterval(-35 * 60), end: stretch.end.addingTimeInterval(45 * 60))
        let levels = featured.stretchSamples.map(\.dBA)

        return LoudEveningEvidence(
            day: featured.day.day,
            window: window,
            hr: featured.day.hr.filter { window.contains($0.date) },
            sound: featured.day.sound.filter { $0.interval.intersects(window) },
            loudStretch: stretch,
            loudRange: (levels.min() ?? loudThreshold)...(levels.max() ?? loudThreshold),
            loudEvenings: loud.count,
            loudMinutes: stretch.duration / 60,
            loudHR: loudHR,
            quietHR: quietHR,
            diffRange: (diffs.min() ?? 0)...(diffs.max() ?? 0)
        )
    }

    static func loudEveningInsight(_ input: EngineInput) -> Insight? {
        guard let ev = loudEveningEvidence(input.recentDays, now: input.now) else { return nil }
        let lo = Format.int(ev.diffRange.lowerBound), hi = Format.int(ev.diffRange.upperBound)
        let diff = lo == hi ? lo : "\(lo)–\(hi)"
        let weekday = ev.day.formatted(.dateTime.weekday(.wide))
        let isToday = input.calendar.isDate(ev.day, inSameDayAs: input.now)

        return Insight(
            id: "loud-evenings",
            kind: .inferred,
            lane: .sound,
            date: ev.loudStretch.start,
            stamp: "\(Format.weekday(ev.day)) \(Format.clock(ev.loudStretch.start))",
            group: isToday ? .today : .thisWeek,
            title: "Loud places, faster heart",
            sheetTitle: "Loud places, faster heart",
            summary: "During \(ev.loudEvenings) evenings above **\(Format.int(loudThreshold)) dBA**, your heart rate ran **\(diff) bpm** higher than on quiet evenings. This is an association, not a cause.",
            footnote: "Sound exposure + evening HR · 7 days",
            detail: "On \(ev.loudEvenings) evenings this week you spent \(Format.int(loudEveningMinutes))+ minutes above \(Format.int(loudThreshold)) dBA. On those evenings your heart rate ran \(diff) bpm higher than on quiet evenings.",
            measured: [
                MeasuredRow(label: "Evenings above \(Format.int(loudThreshold)) dBA (7 days)", value: "\(ev.loudEvenings)"),
                MeasuredRow(label: "Loud stretch, \(weekday)", value: "\(Format.int(ev.loudMinutes)) min"),
                MeasuredRow(label: "HR during loud stretches", value: "\(Format.int(ev.loudHR)) bpm"),
                MeasuredRow(label: "HR, quiet evenings", value: "\(Format.int(ev.quietHR)) bpm")
            ],
            method: "On evenings with at least \(Format.int(loudEveningMinutes)) minutes above \(Format.int(loudThreshold)) dBA, heart-rate samples taken during the loud stretches were compared with 7–11 PM on the other evenings this week. Samples taken while exercising, driving or asleep were left out.",
            caveat: "An association, not a cause. Crowds, caffeine or company may also play a part.",
            evidence: .loudEvenings(ev),
            marker: ev.loudStretch
        )
    }

    // MARK: - Bedtime drift

    static func bedtimeEvidence(_ summaries: [DailySummary], calendar: Calendar) -> BedtimeEvidence? {
        let points = summaries.suffix(14).compactMap { s in
            s.night.map { BedtimePoint(day: s.day, minutes: $0.bedtimeMinutes(calendar: calendar)) }
        }
        guard points.count >= 10 else { return nil }
        let half = points.count / 2
        guard let earlier = Stats.mean(points.prefix(half).map(\.minutes)),
              let recent = Stats.mean(points.suffix(points.count - half).map(\.minutes)) else { return nil }

        let month = summaries.suffix(30).filter { $0.night != nil }
        let weekend = Stats.mean(month.filter { calendar.isDateInWeekend($0.day) }.compactMap { $0.night?.asleep })
        let weekday = Stats.mean(month.filter { !calendar.isDateInWeekend($0.day) }.compactMap { $0.night?.asleep })

        return BedtimeEvidence(points: points, earlierMean: earlier, recentMean: recent, weekdaySleep: weekday, weekendSleep: weekend)
    }

    static func bedtimeInsight(_ input: EngineInput) -> Insight? {
        guard let ev = bedtimeEvidence(input.summaries, calendar: input.calendar) else { return nil }
        let shift = ev.recentMean - ev.earlierMean
        guard abs(shift) >= bedtimeShiftMinutes else { return nil }

        let from = Format.clock12(minutes: ev.earlierMean), to = Format.clock12(minutes: ev.recentMean)
        var summary = "Your average bedtime moved from **\(from)** to **\(to)**."
        var rows = [
            MeasuredRow(label: "Average bedtime, week before", value: from),
            MeasuredRow(label: "Average bedtime, last week", value: to)
        ]
        if let wd = ev.weekdaySleep, let we = ev.weekendSleep {
            let gap = we - wd
            if abs(gap) >= 15 * 60 {
                summary += " Weekday sleep is **\(Format.duration(abs(gap)))** \(gap > 0 ? "shorter" : "longer") than weekends."
            }
            rows.append(MeasuredRow(label: "Weekday sleep (30 days)", value: Format.duration(wd)))
            rows.append(MeasuredRow(label: "Weekend sleep (30 days)", value: Format.duration(we)))
        }

        return Insight(
            id: "bedtime",
            kind: .pattern,
            lane: .sleep,
            date: ev.points.last?.day ?? input.now,
            stamp: "2 WEEKS",
            group: .thisWeek,
            title: shift > 0 ? "Bedtime is drifting later" : "Bedtime is moving earlier",
            sheetTitle: shift > 0 ? "Bedtime is drifting later" : "Bedtime is moving earlier",
            summary: summary,
            footnote: "\(ev.points.count) nights of sleep data",
            detail: summary.replacingOccurrences(of: "**", with: ""),
            measured: rows,
            method: "Your average bedtime over the most recent nights was compared with the nights before them (\(ev.points.count) nights in total). A shift of \(Format.int(bedtimeShiftMinutes)) minutes or more is reported.",
            caveat: "A pattern in timing, not a judgement. Later nights matter mostly when they cut into sleep.",
            evidence: .bedtime(ev)
        )
    }

    // MARK: - Measured

    static func measuredInsights(_ input: EngineInput) -> [Insight] {
        var result: [Insight] = []
        let now = input.now

        if let rhr = trend(.restingHR, summaries: input.summaries, window: 30, now: now, calendar: input.calendar) {
            let pts = rhr.points.map(\.value)
            let n = min(7, pts.count / 3)
            if n > 0, let early = Stats.mean(Array(pts.prefix(n))), let late = Stats.mean(Array(pts.suffix(n))), abs(late - early) >= 3 {
                let delta = Format.int(abs(late - early))
                let dir = late > early ? "up" : "down"
                result.append(Insight(
                    id: "rhr-trend",
                    kind: .measured,
                    lane: .heart,
                    date: rhr.points.last?.day ?? now,
                    stamp: "30 DAYS",
                    group: .thisWeek,
                    title: "Resting heart rate \(dir) \(delta) bpm",
                    sheetTitle: "Resting heart rate \(dir) \(delta) bpm",
                    summary: "Your last \(n) days averaged **\(Format.int(late)) bpm**, about **\(delta) bpm** \(late > early ? "higher" : "lower") than a month ago.",
                    footnote: "Apple Health resting HR · 30 days",
                    detail: "Your last \(n) days averaged \(Format.int(late)) bpm, compared with \(Format.int(early)) bpm at the start of the month. Your usual range over this period is \(Format.int(rhr.usual.lowerBound))–\(Format.int(rhr.usual.upperBound)) bpm.",
                    measured: [
                        MeasuredRow(label: "Today", value: "\(Format.int(rhr.current)) bpm"),
                        MeasuredRow(label: "First \(n) days average", value: "\(Format.int(early)) bpm"),
                        MeasuredRow(label: "Last \(n) days average", value: "\(Format.int(late)) bpm"),
                        MeasuredRow(label: "Usual range", value: "\(Format.int(rhr.usual.lowerBound))–\(Format.int(rhr.usual.upperBound)) bpm")
                    ],
                    method: "The average of your most recent \(n) daily resting heart rates is compared with the first \(n) days of the 30-day window. Changes of 3 bpm or more are reported.",
                    caveat: "Measured by Apple Health. Fitness, illness, heat and stress all move resting heart rate.",
                    evidence: .trend(rhr)
                ))
            }
        }

        if let hrv = trend(.hrv, summaries: input.summaries, window: 30, now: now, calendar: input.calendar) {
            let streak = belowStreak(hrv)
            if streak >= 3 {
                result.append(Insight(
                    id: "hrv-low",
                    kind: .measured,
                    lane: .heart,
                    date: hrv.points.last?.day ?? now,
                    stamp: "\(streak) DAYS",
                    group: .thisWeek,
                    title: "HRV below your usual for \(streak) days",
                    sheetTitle: "HRV below your usual",
                    summary: "Heart rate variability has been under your usual range of **\(Format.int(hrv.usual.lowerBound))–\(Format.int(hrv.usual.upperBound)) ms** for \(streak) days in a row.",
                    footnote: "Apple Health HRV (SDNN) · 30 days",
                    detail: "Heart rate variability has been under your usual range of \(Format.int(hrv.usual.lowerBound))–\(Format.int(hrv.usual.upperBound)) ms for \(streak) days in a row. Today's reading is \(Format.int(hrv.current)) ms.",
                    measured: [
                        MeasuredRow(label: "Today", value: "\(Format.int(hrv.current)) ms"),
                        MeasuredRow(label: "Usual range", value: "\(Format.int(hrv.usual.lowerBound))–\(Format.int(hrv.usual.upperBound)) ms"),
                        MeasuredRow(label: "Days below in a row", value: "\(streak)")
                    ],
                    method: "Your usual range is the middle half (25th–75th percentile) of your daily HRV over 30 days. Three or more consecutive days below it are reported.",
                    caveat: "Measured by Apple Health. Short sleep, alcohol, training load and illness all lower HRV.",
                    evidence: .trend(hrv)
                ))
            }
        }
        return result
    }

    // MARK: - Trends

    static let partialDayMetrics: Set<TrendMetric> = [.steps, .distance, .flights, .loudTime, .headphoneTime]

    static func value(_ metric: TrendMetric, _ s: DailySummary, calendar: Calendar) -> Double? {
        switch metric {
        case .restingHR: s.restingHR
        case .walkingHR: s.walkingHR
        case .hrv: s.hrv
        case .hrRecovery: s.hrRecovery
        case .steps: s.steps
        case .distance: s.distance
        case .flights: s.flights
        case .walkingPace: s.walkingSpeed
        case .sleepDuration: s.night.map { $0.asleep / 3600 }
        case .bedtime: s.night.map { $0.bedtimeMinutes(calendar: calendar) }
        case .wakeTime: s.night.map { $0.wakeMinutes(calendar: calendar) }
        case .bedtimeVariability: nil
        case .loudTime: s.loudMinutes
        case .headphoneTime: s.headphoneLoudMinutes
        }
    }

    /// Rolling 7-night standard deviation of bedtime, in minutes.
    static func bedtimeVariability(_ summaries: [DailySummary], window: Int, calendar: Calendar) -> [TrendPoint] {
        let all = Array(summaries.suffix(window + 6))
        return all.indices.dropFirst(min(6, all.count)).compactMap { i in
            let nights = all[(i - 6)...i].compactMap { $0.night?.bedtimeMinutes(calendar: calendar) }
            guard nights.count >= 4, let sd = Stats.standardDeviation(nights) else { return nil }
            return TrendPoint(day: all[i].day, value: sd)
        }
    }

    static func belowStreak(_ series: TrendSeries) -> Int {
        var streak = 0
        for p in series.points.reversed() {
            guard p.value < series.usual.lowerBound else { break }
            streak += 1
        }
        return streak
    }

    static func trend(_ metric: TrendMetric, summaries: [DailySummary], window: Int, now: Date, calendar: Calendar) -> TrendSeries? {
        let points = metric == .bedtimeVariability
            ? bedtimeVariability(summaries, window: window, calendar: calendar)
            : summaries.suffix(window).compactMap { s in value(metric, s, calendar: calendar).map { TrendPoint(day: s.day, value: $0) } }
        guard points.count >= 3, let last = points.last else { return nil }

        let values = points.map(\.value)
        let isPartialToday = partialDayMetrics.contains(metric) && calendar.isDate(last.day, inSameDayAs: now)
        let baseline = isPartialToday ? Array(values.dropLast()) : values
        guard let lo = Stats.percentile(baseline, 0.25), let hi = Stats.percentile(baseline, 0.75),
              let minV = values.min(), let maxV = values.max() else { return nil }

        let pad = max((maxV - minV) * 0.15, metric == .walkingPace || metric == .distance ? 0.1 : 1)
        let floor = partialDayMetrics.contains(metric) || metric == .bedtimeVariability ? 0 : minV - pad
        let scale = floor...(maxV + pad)
        let usual = lo...hi

        let draft = TrendSeries(metric: metric, points: points, current: last.value, usual: usual, scale: scale, caption: "")
        return TrendSeries(
            metric: metric, points: points, current: last.value, usual: usual, scale: scale,
            caption: caption(for: draft, window: window, partialToday: isPartialToday, summaries: Array(summaries.suffix(window)), calendar: calendar)
        )
    }

    static func position(_ value: Double, in usual: ClosedRange<Double>) -> String {
        if value < usual.lowerBound { return "Below your usual." }
        if value > usual.upperBound { return "Above your usual." }
        return "Within your usual."
    }

    private static func weekTotal(_ summaries: [DailySummary], _ value: (DailySummary) -> Double?) -> Double {
        summaries.suffix(7).compactMap(value).reduce(0, +)
    }

    private static func caption(for s: TrendSeries, window: Int, partialToday: Bool, summaries: [DailySummary], calendar: Calendar) -> String {
        let values = s.points.map(\.value)
        let n = max(1, min(7, values.count / 3))
        let early = Stats.mean(Array(values.prefix(n))) ?? s.current
        let late = Stats.mean(Array(values.suffix(n))) ?? s.current
        let delta = late - early
        let lead = partialToday ? "So far today." : position(s.current, in: s.usual)

        switch s.metric {
        case .restingHR, .walkingHR:
            if abs(delta) < 1.5 { return "Steady over \(window) days." }
            return "\(delta > 0 ? "Up" : "Down") about \(Format.int(abs(delta))) bpm over \(window) days."
        case .hrv:
            let streak = belowStreak(s)
            if streak >= 3 { return "Below your usual for the last \(streak) days." }
            return position(s.current, in: s.usual)
        case .hrRecovery:
            if s.current < s.usual.lowerBound { return "Slower than your usual after your last workout." }
            if s.current > s.usual.upperBound { return "Faster than your usual after your last workout." }
            return "Drop in the first minute after exercise. Within your usual."
        case .steps:
            var text = lead
            let complete = summaries.filter { !calendar.isDateInToday($0.day) }
            let weekend = Stats.mean(complete.filter { calendar.isDateInWeekend($0.day) }.compactMap(\.steps))
            let weekday = Stats.mean(complete.filter { !calendar.isDateInWeekend($0.day) }.compactMap(\.steps))
            if let weekend, let weekday, abs(weekday - weekend) >= 500 {
                let gap = Format.int((abs(weekday - weekend) / 100).rounded() * 100)
                text += " About \(gap) \(weekend < weekday ? "fewer" : "more") on weekends."
            }
            return text
        case .distance:
            return "\(lead) \(String(format: "%.1f", weekTotal(summaries, \.distance))) mi in the last 7 days."
        case .flights:
            return "\(lead) \(Format.int(weekTotal(summaries, \.flights))) flights in the last 7 days."
        case .walkingPace:
            if abs(delta) < 0.05 { return "Steady over \(window) days." }
            return "About \(String(format: "%.1f", abs(delta))) mph \(delta < 0 ? "slower" : "faster") than \(window) days ago."
        case .sleepDuration:
            let recent = values.suffix(14)
            if s.current <= (recent.min() ?? 0), recent.count >= 7 { return "Shortest night in \(recent.count) days." }
            if s.current >= (recent.max() ?? 0), recent.count >= 7 { return "Longest night in \(recent.count) days." }
            return position(s.current, in: s.usual)
        case .bedtime, .wakeTime:
            if abs(delta) < 10 { return "Steady over \(window) days." }
            return "About \(Format.int(abs(delta))) min \(delta > 0 ? "later" : "earlier") than \(window) days ago."
        case .bedtimeVariability:
            let base = "Bedtimes vary by about ±\(Format.int(s.current)) min over the last week."
            if delta > 8 { return base + " Less regular than \(window) days ago." }
            if delta < -8 { return base + " More regular than \(window) days ago." }
            return base
        case .loudTime:
            let week = Format.int(weekTotal(summaries, \.loudMinutes))
            let base = partialToday ? "So far today." : "Yesterday."
            return "\(base) \(week) min above \(Format.int(loudThreshold)) dBA in the last 7 days."
        case .headphoneTime:
            return "\(lead) \(Format.int(weekTotal(summaries, \.headphoneLoudMinutes))) min of loud listening in the last 7 days."
        }
    }

    static func trends(summaries: [DailySummary], window: Int, now: Date, calendar: Calendar, enabledSources: Set<SourceKind>) -> [TrendSeries] {
        TrendMetric.allCases
            .filter { enabledSources.contains($0.source) }
            .compactMap { trend($0, summaries: summaries, window: window, now: now, calendar: calendar) }
    }
}
