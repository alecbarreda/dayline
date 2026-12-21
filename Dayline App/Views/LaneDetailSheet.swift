import SwiftUI
import Charts

/// One lane of the ribbon across the whole day: a chart, the day's numbers and the moments that stood out.
struct LaneDetailSheet: View {
    let lane: Lane
    let record: DayRecord
    let summary: DailySummary?
    /// Now for today, otherwise the end of the day.
    let end: Date
    let seated: ClosedRange<Double>?
    @Environment(\.dismiss) private var dismiss

    private var dayRange: ClosedRange<Date> { record.day...record.interval.end }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Eyebrow("\(lane.code) · \(Format.dayHeader(record.day))", color: lane.color)
                    Spacer()
                    CircleIconButton(systemImage: "xmark") { dismiss() }
                        .accessibilityLabel("Close")
                }
                Text(lane.title)
                    .font(DFont.sheetTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(lane.blurb)
                    .font(DFont.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background {
            ZStack {
                Palette.sheet
                RadialGradient(colors: [lane.color.opacity(0.14), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }

    @ViewBuilder
    private var content: some View {
        switch lane {
        case .heart: heart
        case .movement: movement
        case .sound: sound
        case .sleep: sleep
        }
    }

    // MARK: Heart

    @ViewBuilder
    private var heart: some View {
        if let stats = DayStats.heart(record, seated: seated, until: end) {
            chartCard("Heart rate through the day") {
                Chart {
                    if let seated {
                        RectangleMark(xStart: .value("Start", record.day), xEnd: .value("End", record.interval.end),
                                      yStart: .value("Low", seated.lowerBound), yEnd: .value("High", seated.upperBound))
                            .foregroundStyle(Color.white.opacity(0.08))
                    }
                    ForEach(record.hr.filter { $0.date <= end }, id: \.self) { sample in
                        PointMark(x: .value("Time", sample.date), y: .value("bpm", sample.bpm))
                            .symbolSize(10)
                            .foregroundStyle(Palette.heart)
                    }
                }
                .chartXScale(domain: dayRange)
                .chartXAxis { timeAxis(every: 6) }
                .chartYAxis { numberAxis }
            }
            if seated != nil {
                Text("The shaded band is your seated range: where your heart rate usually sits while you're still and awake.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            measured(heartRows(stats))
        } else {
            empty
        }
    }

    // MARK: Movement

    @ViewBuilder
    private var movement: some View {
        let stats = DayStats.movement(record, until: end)
        let segments = record.motion.filter { $0.kind != .unknown && $0.interval.start < end }
        if segments.isEmpty && summary?.steps == nil {
            empty
        } else {
            if !segments.isEmpty {
                chartCard("What you were doing") {
                    Chart(segments, id: \.self) { seg in
                        RectangleMark(xStart: .value("Start", seg.interval.start), xEnd: .value("End", min(seg.interval.end, end)),
                                      y: .value("Activity", seg.kind.label), height: 14)
                            .foregroundStyle(seg.kind == .stationary ? Color.white.opacity(0.18) : Palette.movement.opacity(seg.kind.isExercise ? 1 : 0.7))
                            .clipShape(Capsule())
                    }
                    .chartXScale(domain: dayRange)
                    .chartXAxis { timeAxis(every: 6) }
                    .chartYAxis { categoryAxis }
                }
            }
            measured(movementRows(stats))
            if record.motionFromWatch {
                Text("Your iPhone wasn't with you for most of this day, so activity is estimated from your Watch's steps and workouts.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !stats.workouts.isEmpty {
                list("Workouts", stats.workouts.map { w in
                    ("\(w.name)", "\(Format.clock(w.interval.start))–\(Format.clock(w.interval.end)) · \(Format.duration(w.interval.duration))")
                })
            }
        }
    }

    // MARK: Sound

    @ViewBuilder
    private var sound: some View {
        if let stats = DayStats.sound(record, until: end) {
            let samples = record.sound.filter { $0.interval.start < end }
            chartCard("Sound level through the day") {
                Chart {
                    ForEach(samples, id: \.self) { s in
                        RuleMark(x: .value("Time", s.interval.start),
                                 yStart: .value("Floor", 30), yEnd: .value("dBA", s.dBA))
                            .foregroundStyle(Palette.sound.opacity(s.dBA >= InsightEngine.loudThreshold ? 1 : 0.4))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    RuleMark(y: .value("Loud", InsightEngine.loudThreshold))
                        .foregroundStyle(Palette.textSecondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .chartXScale(domain: dayRange)
                .chartYScale(domain: 30...100)
                .chartXAxis { timeAxis(every: 6) }
                .chartYAxis { numberAxis }
            }
            Text("The dashed line is \(Format.int(InsightEngine.loudThreshold)) dBA. Your Watch measures level only; it never records audio.")
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            measured([
                MeasuredRow(label: "Average level (LAeq)", value: "\(Format.int(stats.average)) dBA"),
                MeasuredRow(label: "Loudest reading", value: "\(Format.int(stats.peak)) dBA"),
                MeasuredRow(label: "Time above \(Format.int(InsightEngine.loudThreshold)) dBA", value: "\(Format.int(stats.loudMinutes)) min"),
                MeasuredRow(label: "Loud headphone listening", value: "\(Format.int(stats.headphoneLoudMinutes)) min")
            ])
            if !stats.loudStretches.isEmpty {
                list("Loud stretches", stats.loudStretches.map { iv in
                    ("\(Format.clock(iv.start))–\(Format.clock(iv.end))", Format.duration(iv.duration))
                })
            }
        } else {
            empty
        }
    }

    // MARK: Sleep

    @ViewBuilder
    private var sleep: some View {
        let night = summary?.night
        let segments = record.sleep.sorted { $0.interval.start < $1.interval.start }
        if let night, let first = segments.first, let last = segments.last {
            chartCard("Sleep stages") {
                Chart(segments, id: \.self) { seg in
                    RectangleMark(xStart: .value("Start", seg.interval.start), xEnd: .value("End", seg.interval.end),
                                  y: .value("Stage", seg.stage.label), height: 16)
                        .foregroundStyle(Palette.sleep.opacity(stageOpacity(seg.stage)))
                }
                .chartXScale(domain: first.interval.start...max(last.interval.end, first.interval.start.addingTimeInterval(3600)))
                .chartXAxis { timeAxis(every: 2) }
                .chartYAxis { categoryAxis }
            }
            measured([
                MeasuredRow(label: "Asleep", value: Format.duration(night.asleep)),
                MeasuredRow(label: "Bedtime", value: Format.time12(night.bedtime)),
                MeasuredRow(label: "Woke", value: Format.time12(night.wake)),
                MeasuredRow(label: "Deep", value: Format.duration(night.deep)),
                MeasuredRow(label: "Core", value: Format.duration(night.core)),
                MeasuredRow(label: "REM", value: Format.duration(night.rem)),
                MeasuredRow(label: "Awake in bed", value: Format.duration(night.awake))
            ])
        } else {
            MessageCard(title: "No main sleep for this day",
                        message: "Dayline shows the night that ended on this day. Naps under three hours aren't counted as main sleep.")
        }
    }

    // MARK: Rows

    private func heartRows(_ stats: HeartDayStats) -> [MeasuredRow] {
        var rows = [
            MeasuredRow(label: "Range", value: "\(Format.int(stats.low))–\(Format.int(stats.high)) bpm"),
            MeasuredRow(label: "Average", value: "\(Format.int(stats.average)) bpm"),
            MeasuredRow(label: "Readings", value: Format.int(Double(stats.readings)))
        ]
        if let rhr = summary?.restingHR { rows.append(MeasuredRow(label: "Resting heart rate", value: "\(Format.int(rhr)) bpm")) }
        if let hrv = summary?.hrv { rows.append(MeasuredRow(label: "HRV", value: "\(Format.int(hrv)) ms")) }
        if let above = stats.aboveSeated {
            rows.append(MeasuredRow(label: "Awake above seated range", value: "\(Format.int(above / 60)) min"))
        }
        return rows
    }

    private func movementRows(_ stats: MovementDayStats) -> [MeasuredRow] {
        var rows: [MeasuredRow] = []
        if let steps = summary?.steps { rows.append(MeasuredRow(label: "Steps", value: Format.int(steps))) }
        if let miles = summary?.distance { rows.append(MeasuredRow(label: "Distance", value: String(format: "%.1f mi", miles))) }
        if let flights = summary?.flights { rows.append(MeasuredRow(label: "Flights climbed", value: Format.int(flights))) }
        rows.append(MeasuredRow(label: "On the move", value: Format.duration(stats.onTheMove)))
        for kind in [MotionKind.walking, .running, .cycling, .automotive, .stationary] {
            if let time = stats.time[kind], time >= 60 {
                rows.append(MeasuredRow(label: kind == .stationary ? "Still while awake" : kind.label, value: Format.duration(time)))
            }
        }
        return rows
    }

    // MARK: Building blocks

    private var empty: some View {
        MessageCard(title: "No \(lane.title.lowercased()) data", message: "Nothing was recorded for this lane on this day.")
    }

    private func stageOpacity(_ stage: SleepStage) -> Double {
        switch stage {
        case .deep: 1
        case .rem: 0.7
        case .core, .unspecified: 0.45
        case .awake: 0.15
        }
    }

    private func timeAxis(every hours: Int) -> some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: hours)) { value in
            AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
            AxisValueLabel {
                if let date = value.as(Date.self) {
                    Text(Format.clock(date)).font(DFont.axis).foregroundStyle(Palette.textMuted)
                }
            }
        }
    }

    private var numberAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(Format.int(number)).font(DFont.axis).foregroundStyle(Palette.textMuted)
                }
            }
        }
    }

    private var categoryAxis: some AxisContent {
        AxisMarks { value in
            AxisValueLabel {
                if let label = value.as(String.self) {
                    Text(label).font(DFont.axis).foregroundStyle(Palette.textMuted)
                }
            }
        }
    }

    private func chartCard<C: View>(_ title: String, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(title)
            chart().frame(height: 180)
        }
        .glassCard(tint: lane.color, radius: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) chart. The numbers are listed below.")
    }

    private func measured(_ rows: [MeasuredRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow("Measured").padding(.bottom, 6)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack {
                    Text(row.label).foregroundStyle(Palette.textPrimary.opacity(0.92))
                    Spacer()
                    Text(row.value).fontWeight(.semibold).foregroundStyle(Palette.textPrimary)
                }
                .font(DFont.body)
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
                if index < rows.count - 1 { Divider().overlay(Palette.hairline) }
            }
        }
        .glassCard(radius: 24)
    }

    private func list(_ title: String, _ items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    LaneDot(color: lane.color, size: 7)
                    Text(item.0).font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                    Spacer()
                    Text(item.1).font(DFont.body).foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .glassCard(radius: 24)
    }
}

#Preview("Movement") { laneDetailPreview(.movement) }
#Preview("Heart") { laneDetailPreview(.heart) }
#Preview("Sound") { laneDetailPreview(.sound) }
#Preview("Sleep") { laneDetailPreview(.sleep) }

private func laneDetailPreview(_ lane: Lane) -> some View {
    SamplePreview { model in
        if let record = model.selectedRecord {
            LaneDetailSheet(lane: lane,
                            record: record,
                            summary: model.selectedSummary,
                            end: model.now,
                            seated: model.seated)
        }
    }
}
