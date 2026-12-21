import SwiftUI
import Charts

struct TrendsView: View {
    @Environment(AppModel.self) private var model
    @State private var window = 30

    var body: some View {
        let series = Dictionary(uniqueKeysWithValues: model.trends(window: window).map { ($0.metric, $0) })
        let nights = Array(model.summaries.suffix(min(window, 14)).compactMap { s in s.night.map { (s.day, $0) } })

        ScreenScaffold(title: "Trends") {
            GlassSegmented(options: [(14, "14 days"), (30, "30 days"), (90, "90 days")], selection: $window)

            if model.phase == .loading && model.summaries.isEmpty {
                LoadingCard()
            } else if series.isEmpty {
                MessageCard(title: "Not enough history yet", message: "Trends need at least three days of data for each measure.")
            } else {
                section("Heart", [.restingHR, .walkingHR, .hrv, .hrRecovery], series)
                section("Movement", [.steps, .distance, .flights, .walkingPace], series)

                if model.enabledLanes.contains(.sleep) {
                    Eyebrow("Sleep").padding(.top, 8)
                    if let s = series[.sleepDuration] { TrendCard(series: s) }
                    if !nights.isEmpty { SleepStagesCard(nights: nights, history: model.summaries.suffix(30).compactMap(\.night)) }
                    ForEach([TrendMetric.bedtime, .wakeTime, .bedtimeVariability], id: \.self) { metric in
                        if let s = series[metric] { TrendCard(series: s) }
                    }
                    SleepByDayTypeCard(summaries: Array(model.summaries.suffix(window)), calendar: model.calendar)
                }

                section("Sound", [.loudTime, .headphoneTime], series)
            }
        }
        .refreshable { await model.load() }
    }

    @ViewBuilder
    private func section(_ title: String, _ metrics: [TrendMetric], _ series: [TrendMetric: TrendSeries]) -> some View {
        let cards = metrics.compactMap { series[$0] }
        if !cards.isEmpty {
            Eyebrow(title).padding(.top, 8)
            ForEach(cards, id: \.metric) { TrendCard(series: $0) }
        }
    }
}

struct TrendCard: View {
    let series: TrendSeries
    var compact = false

    private var color: Color { series.metric.lane.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(series.metric.title)
                    .font(.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(color)
                Spacer()
                Text(series.metric.format(series.current))
                    .font(DFont.metric)
                    .foregroundStyle(Palette.textPrimary)
                if !series.metric.unit.isEmpty {
                    Text(series.metric.unit).font(DFont.metricUnit).foregroundStyle(Palette.textSecondary)
                }
            }

            chart.frame(height: 64)

            RangeBar(scale: series.scale, usual: series.usual, current: series.current, color: color)

            HStack {
                Text(series.metric.axis(series.scale.lowerBound))
                Spacer()
                Text("USUAL \(series.metric.axis(series.usual.lowerBound))–\(series.metric.axis(series.usual.upperBound))")
                Spacer()
                Text(series.metric.axis(series.scale.upperBound))
            }
            .font(DFont.axis)
            .foregroundStyle(Palette.textMuted)

            Text(series.caption)
                .font(.scaled(size: 14))
                .foregroundStyle(Palette.textSecondary)
        }
        .glassCard(tint: color, radius: 24, padding: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(series.metric.title), \(series.metric.format(series.current)) \(series.metric.unit). Usual \(series.metric.format(series.usual.lowerBound)) to \(series.metric.format(series.usual.upperBound)). \(series.caption)")
    }

    @ViewBuilder
    private var chart: some View {
        let last = series.points.last
        if series.metric == .steps {
            Chart(series.points) { p in
                BarMark(x: .value("Day", p.day, unit: .day), y: .value("Steps", p.value))
                    .foregroundStyle(color.opacity(p.day == last?.day ? 1 : 0.55))
                    .clipShape(Capsule())
            }
            .chartYScale(domain: series.scale)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
        } else {
            Chart {
                ForEach(series.points) { p in
                    AreaMark(x: .value("Day", p.day), yStart: .value("Base", series.scale.lowerBound), yEnd: .value("Value", p.value))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Day", p.day), y: .value("Value", p.value))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)
                }
                if let last {
                    PointMark(x: .value("Day", last.day), y: .value("Value", last.value))
                        .foregroundStyle(Palette.textPrimary)
                        .symbolSize(40)
                }
            }
            .chartYScale(domain: series.scale)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
        }
    }
}

/// Personal range bar: track = scale, pill = usual band, dot = today.
struct RangeBar: View {
    let scale: ClosedRange<Double>
    let usual: ClosedRange<Double>
    let current: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = max(scale.upperBound - scale.lowerBound, 0.0001)
            let pos = { (v: Double) -> CGFloat in CGFloat(min(max((v - scale.lowerBound) / span, 0), 1)) * w }
            let bandStart = pos(usual.lowerBound), bandEnd = pos(usual.upperBound)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08)).frame(height: 2)
                Capsule().fill(Color.white.opacity(0.22))
                    .frame(width: max(bandEnd - bandStart, 8), height: 8)
                    .offset(x: bandStart)
                Rectangle().fill(Palette.textPrimary.opacity(0.8))
                    .frame(width: 1.5, height: 12)
                    .offset(x: (bandStart + bandEnd) / 2)
                Circle().fill(Palette.textPrimary)
                    .frame(width: 13, height: 13)
                    .shadow(color: color.opacity(0.9), radius: 6)
                    .offset(x: pos(current) - 6.5)
            }
            .frame(height: 16)
        }
        .frame(height: 16)
    }
}

struct SleepStagesCard: View {
    let nights: [(Date, NightSummary)]
    let history: [NightSummary]

    private struct StageBar: Identifiable {
        let id = UUID()
        let day: Date
        let stage: String
        let minutes: Double
    }

    private var bars: [StageBar] {
        nights.flatMap { day, n in
            [
                StageBar(day: day, stage: "Deep", minutes: n.deep / 60),
                StageBar(day: day, stage: "Core", minutes: n.core / 60),
                StageBar(day: day, stage: "REM", minutes: n.rem / 60),
                StageBar(day: day, stage: "Awake", minutes: n.awake / 60)
            ]
        }
    }

    var body: some View {
        let last = nights.last?.1
        let usualDeep = Stats.median(history.map(\.deep))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sleep stages").font(.scaled(size: 16, weight: .semibold)).foregroundStyle(Palette.sleep)
                Spacer()
                Text(last.map { Format.duration($0.deep) } ?? "—").font(DFont.metric).foregroundStyle(Palette.textPrimary)
                Text("deep").font(DFont.metricUnit).foregroundStyle(Palette.textSecondary)
            }
            Chart(bars) { bar in
                BarMark(x: .value("Night", bar.day, unit: .day), y: .value("Minutes", bar.minutes))
                    .foregroundStyle(by: .value("Stage", bar.stage))
            }
            .chartForegroundStyleScale([
                "Deep": Palette.sleep,
                "Core": Palette.sleep.opacity(0.45),
                "REM": Color(hex: 0xC3B4FF),
                "Awake": Color.white.opacity(0.25)
            ])
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 130)

            if let last, let usualDeep {
                Text("Deep sleep \(Format.duration(last.deep)) last night; your usual is \(Format.duration(usualDeep)).")
                    .font(.scaled(size: 14))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .glassCard(tint: Palette.sleep, radius: 24, padding: 16)
    }
}

struct SleepByDayTypeCard: View {
    let summaries: [DailySummary]
    let calendar: Calendar

    var body: some View {
        let weekday = Stats.mean(summaries.filter { !calendar.isDateInWeekend($0.day) }.compactMap { $0.night?.asleep })
        let weekend = Stats.mean(summaries.filter { calendar.isDateInWeekend($0.day) }.compactMap { $0.night?.asleep })
        let longest = max(weekday ?? 0, weekend ?? 0, 1)

        VStack(alignment: .leading, spacing: 12) {
            Text("Sleep by day type").font(.scaled(size: 16, weight: .semibold)).foregroundStyle(Palette.sleep)
            row("Weekdays", weekday, longest, bright: true)
            row("Weekends", weekend, longest, bright: false)
            Text("Average over \(summaries.count) days · nights ending on that day")
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
        }
        .glassCard(radius: 24, padding: 16)
    }

    private func row(_ label: String, _ value: TimeInterval?, _ longest: Double, bright: Bool) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.scaled(size: 14)).foregroundStyle(Palette.textSecondary).frame(width: 76, alignment: .leading)
            GeometryReader { geo in
                Capsule()
                    .fill(Palette.sleep.opacity(bright ? 0.9 : 0.35))
                    .frame(width: geo.size.width * CGFloat((value ?? 0) / longest), height: 10)
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            Text(value.map { Format.duration($0) } ?? "—")
                .font(.scaled(size: 14, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}

#Preview("Trends") {
    SamplePreview { _ in
        TrendsView()
    }
}

#Preview("Trend cards") {
    SamplePreview { model in
        let series = model.trends(window: 30)
        let nights = Array(model.summaries.suffix(14).compactMap { s in s.night.map { (s.day, $0) } })

        PreviewStack {
            if let first = series.first {
                TrendCard(series: first)
                TrendCard(series: first, compact: true)
            }
            RangeBar(scale: 45...70, usual: 52...56, current: 58, color: Palette.heart)
                .glassCard()
            SleepStagesCard(nights: nights, history: model.summaries.suffix(30).compactMap(\.night))
            SleepByDayTypeCard(summaries: Array(model.summaries.suffix(30)), calendar: model.calendar)
        }
    }
}
