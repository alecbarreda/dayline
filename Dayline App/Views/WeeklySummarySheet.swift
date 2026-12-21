import SwiftUI
import Charts

/// Seven days at a glance: highlights, daily steps and sleep, a comparison with the week before,
/// and the observations Dayline made.
struct WeeklySummarySheet: View {
    let summary: WeeklySummary
    @Environment(\.dismiss) private var dismiss
    @State private var openInsight: Insight?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Eyebrow("Weekly summary")
                    Spacer()
                    CircleIconButton(systemImage: "xmark") { dismiss() }
                        .accessibilityLabel("Close")
                }
                Text(summary.title)
                    .font(DFont.sheetTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(coverage)
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)

                if !summary.highlights.isEmpty { highlights }
                stepsChart
                sleepChart
                if !summary.rows.isEmpty { comparison }
                observations
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background {
            ZStack {
                Palette.sheet
                RadialGradient(colors: [Palette.movement.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .sheet(item: $openInsight) { EvidenceSheet(insight: $0) }
    }

    private var coverage: String {
        var text = "\(summary.daysWithData) of 7 days with data"
        if summary.days.contains(where: \.isPartial) { text += " · today so far" }
        return text
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Highlights")
            ForEach(summary.highlights, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "diamond.fill")
                        .font(.scaled(size: 8))
                        .foregroundStyle(Palette.textPrimary)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(DFont.body)
                        .foregroundStyle(Palette.textPrimary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .glassCard(radius: 24)
    }

    private var stepsChart: some View {
        dayChart(title: "Steps", color: Palette.movement,
                 values: summary.days.map { ($0, $0.steps) },
                 label: { Format.int($0) })
    }

    private var sleepChart: some View {
        dayChart(title: "Sleep", color: Palette.sleep,
                 values: summary.days.map { day in (day, day.asleep.map { $0 / 3600 }) },
                 label: { Format.duration($0 * 3600) })
    }

    private func dayChart(title: String, color: Color, values: [(WeekDay, Double?)], label: @escaping (Double) -> String) -> some View {
        let points = values.compactMap { day, value in value.map { DayValue(day: day, value: $0) } }
        let average = Stats.mean(points.filter { !$0.day.isPartial }.map(\.value))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(title, color: color)
                Spacer()
                if let average {
                    Text("avg \(label(average))").font(DFont.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            if points.isEmpty {
                Text("No \(title.lowercased()) recorded this week.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                Chart {
                    ForEach(points) { point in
                        BarMark(x: .value("Day", point.day.day, unit: .day), y: .value(title, point.value))
                            .foregroundStyle(color.opacity(point.day.isPartial ? 0.4 : 0.9))
                            .clipShape(Capsule())
                    }
                    if let average {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Palette.textSecondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { value in
                        AxisValueLabel(centered: true) {
                            if let date = value.as(Date.self) {
                                Text(date.formatted(.dateTime.weekday(.narrow))).font(DFont.axis).foregroundStyle(Palette.textMuted)
                            }
                        }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 120)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(points.map { "\($0.day.day.formatted(.dateTime.weekday(.wide))): \(label($0.value))" }.joined(separator: ", "))
            }
        }
        .glassCard(tint: color, radius: 24)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("Compared with the week before")
                Spacer()
            }
            .padding(.bottom, 6)
            ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    LaneDot(color: row.lane.color, size: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label).font(DFont.body).foregroundStyle(Palette.textPrimary.opacity(0.92))
                        if let previous = row.previous {
                            Text("Week before: \(previous)").font(DFont.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(row.current).font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                        Text(row.change ?? (row.previous == nil ? "" : "about the same"))
                            .font(DFont.caption)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if index < summary.rows.count - 1 { Divider().overlay(Palette.hairline) }
            }
            Text("Changes are shown, not judged. Your usual moves with sleep, training and stress.")
                .font(DFont.caption)
                .foregroundStyle(Palette.textMuted)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(radius: 24)
    }

    @ViewBuilder
    private var observations: some View {
        Eyebrow("Observations this week").padding(.top, 4)
        if summary.observations.isEmpty {
            Text("Nothing stood out from your usual this week.")
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .glassCard(radius: 20, padding: 14)
        } else {
            ForEach(summary.observations) { insight in
                ObservationRow(insight: insight) { openInsight = insight }
            }
        }
    }
}

private struct DayValue: Identifiable {
    let day: WeekDay
    let value: Double
    var id: Date { day.day }
}

#Preview {
    SamplePreview { model in
        if let summary = model.weeklySummary {
            WeeklySummarySheet(summary: summary)
        }
    }
}
