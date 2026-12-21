import SwiftUI
import Charts

/// A bar per day with the observed day highlighted and the user's usual range shaded.
struct DaySeriesChart: View {
    let ev: DaySeriesEvidence

    var body: some View {
        let color = ev.lane.color
        let values = ev.points.map(\.value) + [ev.usual?.lowerBound, ev.usual?.upperBound, ev.reference].compactMap { $0 }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.15, ev.unit.minimumPad)
        let floor = ev.unit.startsAtZero ? 0 : lo - pad
        let top = hi + pad
        let first = ev.points.first?.day ?? .now
        let last = (ev.points.last?.day ?? .now).addingTimeInterval(86_400)

        EvidenceCard(title: ev.title) {
            Chart {
                if let usual = ev.usual {
                    RectangleMark(xStart: .value("Start", first), xEnd: .value("End", last),
                                  yStart: .value("Low", usual.lowerBound), yEnd: .value("High", usual.upperBound))
                        .foregroundStyle(Color.white.opacity(0.09))
                }
                ForEach(ev.points) { p in
                    BarMark(x: .value("Day", p.day, unit: .day),
                            yStart: .value("Base", floor), yEnd: .value("Value", p.value), width: .ratio(0.6))
                        .foregroundStyle(ev.highlighted.contains(p.day) ? color : color.opacity(0.3))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if let reference = ev.reference {
                    RuleMark(y: .value("Reference", reference))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            if let label = ev.referenceLabel {
                                Text(label).font(DFont.axis).foregroundStyle(Palette.textSecondary)
                            }
                        }
                }
            }
            .chartYScale(domain: floor...top)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 140)

            AxisLabels(labels: [ev.points.first.map { Format.shortDate($0.day) } ?? "", "LATEST"])

            VStack(alignment: .leading, spacing: 6) {
                LegendRow(color: color, text: ev.highlighted.count > 1 ? "The days in this observation" : "The day in this observation")
                if let usual = ev.usual {
                    LegendRow(color: Color.white.opacity(0.25), text: "Your usual · \(ev.unit.format(usual.lowerBound))–\(ev.unit.format(usual.upperBound))")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let marked = ev.points.filter { ev.highlighted.contains($0.day) }
            .map { "\($0.day.formatted(.dateTime.weekday(.wide))): \(ev.unit.format($0.value))" }
        var text = "\(ev.title). Highlighted: \(marked.joined(separator: ", "))."
        if let usual = ev.usual {
            text += " Usual range \(ev.unit.format(usual.lowerBound)) to \(ev.unit.format(usual.upperBound))."
        }
        return text
    }
}

/// Heart rate across a workout, with the session shaded and the one-minute recovery marked.
struct WorkoutChart: View {
    let ev: WorkoutEvidence

    var body: some View {
        let values = ev.series.map(\.bpm)
        let lo = (values.min() ?? 60) - 6, hi = (values.max() ?? 160) + 10
        let mid = ev.window.start.addingTimeInterval(ev.window.duration / 2)

        EvidenceCard(title: "Evidence · \(ev.workout.name)") {
            if ev.series.isEmpty {
                Text("No heart-rate samples were recorded during this workout.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                Chart {
                    RectangleMark(xStart: .value("Start", ev.workout.interval.start), xEnd: .value("End", ev.workout.interval.end),
                                  yStart: .value("Low", lo), yEnd: .value("High", hi))
                        .foregroundStyle(Palette.movement.opacity(0.12))
                    ForEach(ev.series, id: \.self) { s in
                        LineMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                            .foregroundStyle(Palette.heart)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                    }
                    if let average = ev.average {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("AVG \(Format.int(average))").font(DFont.axis).foregroundStyle(Palette.textSecondary)
                            }
                    }
                    if let recovery = ev.recovery {
                        PointMark(x: .value("Time", recovery.peak.date), y: .value("BPM", recovery.peak.bpm))
                            .foregroundStyle(Palette.textPrimary)
                            .symbolSize(50)
                        PointMark(x: .value("Time", recovery.after.date), y: .value("BPM", recovery.after.bpm))
                            .foregroundStyle(Palette.textPrimary)
                            .symbolSize(50)
                            .annotation(position: .bottom) {
                                Text("−\(Format.int(recovery.drop)) IN 1 MIN").font(DFont.axis).foregroundStyle(Palette.textPrimary)
                            }
                    }
                }
                .chartXScale(domain: ev.window.start...ev.window.end)
                .chartYScale(domain: lo...hi)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 170)

                AxisLabels(labels: [Format.clock(ev.window.start), Format.clock(mid), Format.clock(ev.window.end)])
                VStack(alignment: .leading, spacing: 6) {
                    LegendRow(color: Palette.movement.opacity(0.5), text: "Workout")
                    LegendRow(color: Palette.heart, text: "Heart rate", bar: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Heart rate during the \(ev.workout.name.lowercased())\(ev.average.map { ", averaging \(Format.int($0)) bpm" } ?? "")")
    }
}

/// Two groups of days side by side: the group averages as bars, each day as a dot.
struct ComparisonChart: View {
    let ev: ComparisonEvidence

    var body: some View {
        let color = ev.lane.color
        let values = ev.points.map(\.value) + [ev.firstMean, ev.secondMean]
        let top = (values.max() ?? 1) * 1.1

        EvidenceCard(title: "Evidence · \(ev.points.count) nights") {
            Chart {
                BarMark(x: .value("Average", ev.firstMean), y: .value("Group", ev.firstLabel), height: .ratio(0.5))
                    .foregroundStyle(color.opacity(0.85))
                    .clipShape(Capsule())
                    .annotation(position: .trailing) {
                        Text(ev.unit.format(ev.firstMean)).font(DFont.axis).foregroundStyle(Palette.textPrimary)
                    }
                BarMark(x: .value("Average", ev.secondMean), y: .value("Group", ev.secondLabel), height: .ratio(0.5))
                    .foregroundStyle(color.opacity(0.3))
                    .clipShape(Capsule())
                    .annotation(position: .trailing) {
                        Text(ev.unit.format(ev.secondMean)).font(DFont.axis).foregroundStyle(Palette.textPrimary)
                    }
                ForEach(ev.points) { p in
                    PointMark(x: .value("Night", p.value), y: .value("Group", p.inFirstGroup ? ev.firstLabel : ev.secondLabel))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .symbolSize(18)
                }
            }
            .chartXScale(domain: 0...top)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let label = value.as(String.self) {
                            Text(label).font(DFont.axis).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
            .frame(height: 150)

            LegendRow(color: Color.white.opacity(0.75), text: "Each dot is one night; bars are the averages")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ev.firstLabel): \(ev.unit.format(ev.firstMean)) on average. \(ev.secondLabel): \(ev.unit.format(ev.secondMean)).")
    }
}

#Preview("Day series chart") {
    InsightPreview(.daySeries) { insight in
        PreviewStack {
            if case .daySeries(let ev) = insight.evidence {
                DaySeriesChart(ev: ev).glassCard()
            }
        }
    }
}

#Preview("Workout chart") {
    InsightPreview(.workout) { insight in
        PreviewStack {
            if case .workout(let ev) = insight.evidence {
                WorkoutChart(ev: ev).glassCard()
            }
        }
    }
}

#Preview("Comparison chart") {
    InsightPreview(.comparison) { insight in
        PreviewStack {
            if case .comparison(let ev) = insight.evidence {
                ComparisonChart(ev: ev).glassCard()
            }
        }
    }
}
