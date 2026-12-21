import SwiftUI
import Charts

/// Modal sheet explaining one observation: the data, the measured values and the rule used.
struct EvidenceSheet: View {
    let insight: Insight
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill").font(.scaled(size: 9)).foregroundStyle(Palette.textPrimary)
                        Eyebrow(insight.eyebrow)
                    }
                    Spacer()
                    CircleIconButton(systemImage: "xmark") { dismiss() }
                        .accessibilityLabel("Close")
                }

                Text(insight.sheetTitle)
                    .font(DFont.sheetTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text(insight.detail)
                    .font(.scaled(size: 17))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                evidence

                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow("Measured").padding(.bottom, 6)
                    ForEach(insight.measured, id: \.self) { row in
                        HStack {
                            Text(row.label).foregroundStyle(Palette.textPrimary.opacity(0.92))
                            Spacer()
                            Text(row.value).fontWeight(.semibold).foregroundStyle(Palette.textPrimary)
                        }
                        .font(.scaled(size: 16))
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .combine)
                        Divider().overlay(Palette.hairline)
                    }
                }
                .glassCard(radius: 24)

                VStack(alignment: .leading, spacing: 10) {
                    Eyebrow("How this was inferred")
                    Text(insight.method)
                        .font(.scaled(size: 16))
                        .foregroundStyle(Palette.textPrimary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(insight.caveat)
                        .font(.scaled(size: 14))
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.top, 4)
                }
                .glassCard(radius: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background {
            ZStack {
                Palette.sheet
                RadialGradient(colors: [insight.lane.color.opacity(0.14), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }

    @ViewBuilder
    private var evidence: some View {
        switch insight.evidence {
        case .activation(let ev): ActivationChart(ev: ev)
        case .shortSleep(let ev): ShortSleepChart(ev: ev)
        case .loudEvenings(let ev): LoudEveningChart(ev: ev)
        case .bedtime(let ev): BedtimeChart(ev: ev)
        case .recurring(let ev): RecurringChart(ev: ev)
        case .recovery(let ev): RecoveryChart(ev: ev)
        case .sleepActivity(let ev): SleepActivityChart(ev: ev)
        case .trend(let series): TrendCard(series: series)
        case .daySeries(let ev): DaySeriesChart(ev: ev)
        case .workout(let ev): WorkoutChart(ev: ev)
        case .comparison(let ev): ComparisonChart(ev: ev)
        }
    }
}

struct EvidenceCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(title)
            content()
        }
        .glassCard(radius: 24)
    }
}

private struct ContextPill: View {
    let code: String
    let text: String
    let color: Color
    var filled = false

    var body: some View {
        HStack(spacing: 12) {
            Text(code).font(DFont.axis).foregroundStyle(color).frame(width: 30, alignment: .leading)
            Text(text)
                .font(.scaled(size: 14, weight: .medium))
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Capsule().fill(filled ? color.opacity(0.35) : Color.black.opacity(0.35)))
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        }
    }
}

struct AxisLabels: View {
    let labels: [String]

    var body: some View {
        HStack {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                Text(label)
                if i < labels.count - 1 { Spacer() }
            }
        }
        .font(DFont.axis)
        .foregroundStyle(Palette.textMuted)
    }
}

struct LegendRow: View {
    let color: Color
    let text: String
    var bar = false

    var body: some View {
        HStack(spacing: 8) {
            if bar {
                Capsule().fill(color).frame(width: 14, height: 3)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            }
            Text(text).font(.scaled(size: 14)).foregroundStyle(Palette.textSecondary)
        }
    }
}

// MARK: - Activation

private struct ActivationChart: View {
    let ev: ActivationEvidence

    var body: some View {
        let lo = min(ev.seated.lowerBound, ev.series.map(\.bpm).min() ?? 60) - 6
        let hi = max(ev.activation.peak.bpm, ev.seated.upperBound) + 8
        let mid = ev.window.start.addingTimeInterval(ev.window.duration / 2)

        EvidenceCard(title: "Evidence") {
            Chart {
                RectangleMark(
                    xStart: .value("Start", ev.window.start), xEnd: .value("End", ev.window.end),
                    yStart: .value("Low", ev.seated.lowerBound), yEnd: .value("High", ev.seated.upperBound)
                )
                .foregroundStyle(Palette.heart.opacity(0.22))
                .annotation(position: .top, alignment: .trailing) {
                    Text("SEATED RANGE").font(DFont.axis).foregroundStyle(Palette.heart.opacity(0.9)).padding(4)
                }

                RectangleMark(
                    xStart: .value("Start", ev.activation.interval.start), xEnd: .value("End", ev.activation.interval.end),
                    yStart: .value("Low", lo), yEnd: .value("High", hi)
                )
                .foregroundStyle(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                ForEach(ev.series, id: \.self) { s in
                    LineMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                        .foregroundStyle(Palette.heart)
                        .lineStyle(StrokeStyle(lineWidth: 2.2))
                        .interpolationMethod(.monotone)
                }
                PointMark(x: .value("Time", ev.activation.peak.date), y: .value("BPM", ev.activation.peak.bpm))
                    .foregroundStyle(Palette.textPrimary)
                    .symbolSize(60)
                    .annotation(position: .top) {
                        Text("\(Format.int(ev.activation.peak.bpm)) bpm").font(DFont.axis).foregroundStyle(Palette.textPrimary)
                    }
            }
            .chartXScale(domain: ev.window.start...ev.window.end)
            .chartYScale(domain: lo...hi)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 170)
            .accessibilityLabel("Heart rate from \(Format.time12(ev.window.start)) to \(Format.time12(ev.window.end)), peaking at \(Format.int(ev.activation.peak.bpm)) bpm")

            AxisLabels(labels: [Format.clock(ev.window.start), Format.clock(mid), Format.clock(ev.window.end)])

            ContextPill(code: "ACT", text: "\(ev.motion.label) · \(Format.clock(ev.window.start))–\(Format.clock(ev.window.end))", color: Palette.movement)
            if let range = ev.soundRange {
                let label = range.upperBound < 60 ? "Quiet" : range.upperBound < 80 ? "Moderate" : "Loud"
                ContextPill(code: "dB", text: "\(label) · \(Format.int(range.lowerBound))–\(Format.int(range.upperBound)) dBA", color: Palette.sound, filled: true)
            }
        }
    }
}

// MARK: - Short sleep

private struct ShortSleepChart: View {
    let ev: ShortSleepEvidence

    var body: some View {
        let rhrValues = ev.nights.compactMap(\.restingHR)
        let rLo = (rhrValues.min() ?? 50) - 3, rHi = (rhrValues.max() ?? 60) + 3
        let hours = ev.nights.map { $0.asleep / 3600 }
        let sHi = (hours.max() ?? 8) + 0.3

        EvidenceCard(title: "Evidence · last \(ev.nights.count) nights") {
            Chart {
                ForEach(ev.nights.filter { $0.restingHR != nil }) { n in
                    LineMark(x: .value("Night", n.day, unit: .day), y: .value("RHR", n.restingHR!))
                        .foregroundStyle(Color.white.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Night", n.day, unit: .day), y: .value("RHR", n.restingHR!))
                        .foregroundStyle(n.isHigher ? Palette.heart : Color.white.opacity(0.7))
                        .symbolSize(n.isHigher ? 60 : 22)
                }
            }
            .chartYScale(domain: rLo...rHi)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 70)

            Chart {
                ForEach(ev.nights) { n in
                    BarMark(x: .value("Night", n.day, unit: .day), y: .value("Hours", n.asleep / 3600), width: .ratio(0.6))
                        .foregroundStyle(n.isShort ? Palette.sleep : Palette.sleep.opacity(0.32))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                RuleMark(y: .value("Short", ev.threshold / 3600))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("SHORT < \(Format.duration(ev.threshold).uppercased())").font(DFont.axis).foregroundStyle(Palette.textSecondary)
                    }
            }
            .chartYScale(domain: 0...sHi)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 110)

            AxisLabels(labels: [ev.nights.first.map { Format.shortDate($0.day) } ?? "", "LAST"])

            VStack(alignment: .leading, spacing: 6) {
                LegendRow(color: Palette.sleep, text: "Sleep (short nights bright)")
                LegendRow(color: Palette.heart, text: "Resting heart rate the next morning")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ev.higherCount) of \(ev.shortCount) short nights were followed by a higher resting heart rate")
    }
}

// MARK: - Loud evenings

private struct LoudEveningChart: View {
    let ev: LoudEveningEvidence

    var body: some View {
        let mid = ev.window.start.addingTimeInterval(ev.window.duration / 2)
        let hrValues = ev.hr.map(\.bpm)
        let peak = ev.hr.max { $0.bpm < $1.bpm }

        EvidenceCard(title: "Evidence · \(ev.day.formatted(.dateTime.weekday(.wide))) evening") {
            Chart {
                ForEach(ev.sound, id: \.self) { s in
                    AreaMark(x: .value("Time", s.interval.start), y: .value("dBA", s.dBA))
                        .foregroundStyle(LinearGradient(colors: [Palette.sound.opacity(0.5), Palette.sound.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", s.interval.start), y: .value("dBA", s.dBA))
                        .foregroundStyle(Palette.sound)
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Loud", InsightEngine.loudThreshold))
                    .foregroundStyle(Palette.sound.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("\(Format.int(InsightEngine.loudThreshold)) DBA").font(DFont.axis).foregroundStyle(Palette.sound)
                    }
            }
            .chartXScale(domain: ev.window.start...ev.window.end)
            .chartYScale(domain: 40...100)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 110)

            Chart {
                ForEach(ev.hr, id: \.self) { s in
                    PointMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                        .foregroundStyle(Palette.heart)
                        .symbolSize(ev.loudStretch.contains(s.date) ? 40 : 18)
                }
                if let peak {
                    PointMark(x: .value("Time", peak.date), y: .value("BPM", peak.bpm))
                        .foregroundStyle(Palette.heart)
                        .symbolSize(70)
                        .annotation(position: .top) {
                            Text("\(Format.int(peak.bpm)) bpm")
                                .font(.scaled(size: 12, weight: .semibold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Palette.heart))
                        }
                }
            }
            .chartXScale(domain: ev.window.start...ev.window.end)
            .chartYScale(domain: ((hrValues.min() ?? 60) - 5)...((hrValues.max() ?? 100) + 12))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 90)

            AxisLabels(labels: [Format.clock(ev.window.start), Format.clock(mid), Format.clock(ev.window.end)])

            ContextPill(
                code: "dB",
                text: "Loud · \(Format.int(ev.loudRange.lowerBound))–\(Format.int(ev.loudRange.upperBound)) dBA · \(Format.clock(ev.loudStretch.start))–\(Format.clock(ev.loudStretch.end))",
                color: Palette.sound, filled: true
            )

            HStack(spacing: 16) {
                LegendRow(color: Palette.heart, text: "Heart rate (bpm)")
                LegendRow(color: Palette.sound, text: "Sound level (dBA)", bar: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sound level and heart rate on \(ev.day.formatted(.dateTime.weekday(.wide))) evening. Loud stretch \(Format.int(ev.loudMinutes)) minutes.")
    }
}

// MARK: - Bedtime

private struct BedtimeChart: View {
    let ev: BedtimeEvidence

    var body: some View {
        let values = ev.points.map(\.minutes)
        let lo = (values.min() ?? -60) - 20, hi = (values.max() ?? 60) + 20
        let half = ev.points.count / 2

        EvidenceCard(title: "Evidence · last \(ev.points.count) nights") {
            Chart {
                ForEach(ev.points) { p in
                    LineMark(x: .value("Night", p.day, unit: .day), y: .value("Bedtime", p.minutes))
                        .foregroundStyle(Palette.sleep.opacity(0.5))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Night", p.day, unit: .day), y: .value("Bedtime", p.minutes))
                        .foregroundStyle(Palette.sleep)
                }
                if let first = ev.points.first, ev.points.count > half {
                    RuleMark(xStart: .value("s", first.day, unit: .day), xEnd: .value("e", ev.points[half - 1].day, unit: .day), y: .value("Earlier", ev.earlierMean))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    RuleMark(xStart: .value("s", ev.points[half].day, unit: .day), xEnd: .value("e", ev.points.last!.day, unit: .day), y: .value("Recent", ev.recentMean))
                        .foregroundStyle(Palette.textPrimary)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .stride(by: 30)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel {
                        if let m = value.as(Double.self) {
                            Text(Format.clock(minutes: m)).font(DFont.axis).foregroundStyle(Palette.textMuted)
                        }
                    }
                }
            }
            .frame(height: 160)

            AxisLabels(labels: [ev.points.first.map { Format.shortDate($0.day) } ?? "", "LAST"])

            VStack(alignment: .leading, spacing: 6) {
                LegendRow(color: Color.white.opacity(0.5), text: "Average, earlier nights · \(Format.clock12(minutes: ev.earlierMean))", bar: true)
                LegendRow(color: Palette.textPrimary, text: "Average, recent nights · \(Format.clock12(minutes: ev.recentMean))", bar: true)
            }
        }
    }
}

// MARK: - Recurring activation

private struct RecurringChart: View {
    let ev: RecurringActivationEvidence
    @Environment(\.calendar) private var calendar

    var body: some View {
        EvidenceCard(title: "Evidence · time of day, \(ev.days) days") {
            Chart(ev.episodes, id: \.self) { episode in
                let start = episode.interval.start
                let hour = Double(calendar.component(.hour, from: start)) + Double(calendar.component(.minute, from: start)) / 60
                PointMark(x: .value("Day", calendar.startOfDay(for: start), unit: .day), y: .value("Hour", -hour))
                    .foregroundStyle(Palette.heart)
                    .symbolSize(CGFloat(40 + episode.interval.duration / 60 * 8))
            }
            .chartYScale(domain: -24...(-6))
            .chartYAxis {
                AxisMarks(position: .leading, values: [-6, -9, -12, -15, -18, -21, -24]) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel {
                        if let h = value.as(Double.self) {
                            Text(String(format: "%02d", Int(-h))).font(DFont.axis).foregroundStyle(Palette.textMuted)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) { value in
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(Format.shortDate(d)).font(DFont.axis).foregroundStyle(Palette.textMuted)
                        }
                    }
                }
            }
            .frame(height: 180)

            LegendRow(color: Palette.heart, text: "Each dot is one episode; larger dots lasted longer")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ev.episodes.count) episodes of activation while still across \(ev.days) days")
    }
}

// MARK: - Recovery

private struct RecoveryChart: View {
    let ev: RecoveryEvidence

    var body: some View {
        let r = ev.recovery
        let start = r.end.addingTimeInterval(-600), end = r.end.addingTimeInterval(300)
        let values = ev.series.map(\.bpm)

        EvidenceCard(title: "Evidence · end of \(r.name.lowercased())") {
            Chart {
                RectangleMark(xStart: .value("End", r.end), xEnd: .value("Plus one", r.end.addingTimeInterval(60)))
                    .foregroundStyle(Color.white.opacity(0.07))
                ForEach(ev.series, id: \.self) { s in
                    LineMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                        .foregroundStyle(Palette.heart)
                        .interpolationMethod(.monotone)
                }
                PointMark(x: .value("Time", r.peak.date), y: .value("BPM", r.peak.bpm))
                    .foregroundStyle(Palette.textPrimary)
                    .annotation(position: .top) { Text("\(Format.int(r.peak.bpm))").font(DFont.axis).foregroundStyle(Palette.textPrimary) }
                PointMark(x: .value("Time", r.after.date), y: .value("BPM", r.after.bpm))
                    .foregroundStyle(Palette.textPrimary)
                    .annotation(position: .trailing) { Text("\(Format.int(r.after.bpm)) · −\(Format.int(r.drop))").font(DFont.axis).foregroundStyle(Palette.textPrimary) }
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: ((values.min() ?? 60) - 5)...((values.max() ?? 150) + 10))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 150)

            AxisLabels(labels: [Format.clock(start), "END", Format.clock(end)])

            if ev.history.count >= 2 {
                Chart(ev.history) { p in
                    BarMark(x: .value("Day", p.day, unit: .day), y: .value("Drop", p.value), width: .ratio(0.6))
                        .foregroundStyle(Palette.heart.opacity(p.day == ev.history.last?.day ? 1 : 0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    RuleMark(y: .value("Usual", ev.usualDrop))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 60)
                LegendRow(color: Palette.heart.opacity(0.6), text: "One-minute drop after each workout, 30 days")
            }
        }
    }
}

// MARK: - Sleep → activity

private struct SleepActivityChart: View {
    let ev: SleepActivityEvidence

    private var hoursDomain: ClosedRange<Double> {
        let hours = ev.points.map { $0.asleep / 3600 }
        let lo: Double = (hours.min() ?? 5) - 0.4
        let hi: Double = (hours.max() ?? 8) + 0.4
        return lo...hi
    }

    var body: some View {
        EvidenceCard(title: "Evidence · \(ev.points.count) days") {
            Chart {
                ForEach(ev.points) { p in
                    PointMark(x: .value("Sleep", p.asleep / 3600), y: .value("Steps", p.steps))
                        .foregroundStyle(p.isShort ? Palette.sleep : Palette.movement.opacity(0.6))
                        .symbolSize(p.isShort ? 70 : 35)
                }
                RuleMark(x: .value("Short", ev.threshold / 3600))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("SHORT < \(Format.duration(ev.threshold).uppercased())").font(DFont.axis).foregroundStyle(Palette.textSecondary)
                    }
            }
            .chartXScale(domain: hoursDomain)
            .chartXAxis {
                AxisMarks(values: .stride(by: 0.5)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel {
                        if let h = value.as(Double.self) { Text(Format.duration(h * 3600).uppercased()).font(DFont.axis).foregroundStyle(Palette.textMuted) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(TrendMetric.steps.axis(v)).font(DFont.axis).foregroundStyle(Palette.textMuted) }
                    }
                }
            }
            .frame(height: 180)

            VStack(alignment: .leading, spacing: 6) {
                LegendRow(color: Palette.sleep, text: "After a short night · avg \(Format.int(ev.shortSteps)) steps")
                LegendRow(color: Palette.movement.opacity(0.6), text: "After other nights · avg \(Format.int(ev.otherSteps)) steps")
            }
        }
    }
}


#Preview("Unexplained activation") {
    InsightPreview(.activation) { EvidenceSheet(insight: $0) }
}

#Preview("Short sleep") {
    InsightPreview(.shortSleep) { EvidenceSheet(insight: $0) }
}

#Preview("Loud evenings") {
    InsightPreview(.loudEvenings) { EvidenceSheet(insight: $0) }
}

#Preview("Bedtime") {
    InsightPreview(.bedtime) { EvidenceSheet(insight: $0) }
}

#Preview("Recurring activation") {
    InsightPreview(.recurring) { EvidenceSheet(insight: $0) }
}

#Preview("Recovery") {
    InsightPreview(.recovery) { EvidenceSheet(insight: $0) }
}

#Preview("Sleep & activity") {
    InsightPreview(.sleepActivity) { EvidenceSheet(insight: $0) }
}

#Preview("Trend") {
    InsightPreview(.trend) { EvidenceSheet(insight: $0) }
}

#Preview("Day series") {
    InsightPreview(.daySeries) { EvidenceSheet(insight: $0) }
}

#Preview("Workout") {
    InsightPreview(.workout) { EvidenceSheet(insight: $0) }
}

#Preview("Comparison") {
    InsightPreview(.comparison) { EvidenceSheet(insight: $0) }
}

#Preview("Evidence parts") {
    PreviewStack {
        EvidenceCard(title: "Evidence") {
            AxisLabels(labels: ["13:40", "14:10", "14:40"])
            LegendRow(color: Palette.heart, text: "Heart rate (bpm)")
            LegendRow(color: Palette.sleep, text: "Sleep, short nights bright", bar: true)
        }
    }
}
