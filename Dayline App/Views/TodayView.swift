import SwiftUI
import UserNotifications

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Binding var openInsight: Insight?
    let showInsights: () -> Void

    @State private var selectedTime: Date?
    @State private var openLane: Lane?
    @State private var showWeek = false

    init(openInsight: Binding<Insight?>, showInsights: @escaping () -> Void = {}) {
        _openInsight = openInsight
        self.showInsights = showInsights
    }

    var body: some View {
        ScreenScaffold(title: title, eyebrow: Format.dayHeader(model.selectedDay)) {
            HStack(spacing: 8) {
                if !model.isViewingToday {
                    Button("Today") {
                        Task { await model.goToToday() }
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Back to today")
                    .transition(.scale.combined(with: .opacity))
                }
                CircleIconButton(systemImage: "chevron.left", enabled: model.canGoBack) {
                    Task { await model.moveDay(by: -1) }
                }
                .accessibilityLabel("Previous day")
                CircleIconButton(systemImage: "chevron.right", enabled: !model.isViewingToday) {
                    Task { await model.moveDay(by: 1) }
                }
                .accessibilityLabel("Next day")
            }
            .animation(.snappy(duration: 0.25), value: model.isViewingToday)
        } content: {
            statusLine
            SampleDataBanner()

            switch model.phase {
            case .idle:
                LoadingCard()
            case .loading where model.summaries.isEmpty:
                LoadingCard()
            case .failed(let message):
                MessageCard(title: "Couldn't read Health", message: message, actionTitle: "Try again") {
                    Task { await model.load() }
                }
            default:
                if showNotificationPrompt { NotificationPromptCard() }
                dayContent
                WeeklyCard(summary: model.weeklySummary) { showWeek = true }
            }
        }
        .refreshable { await model.load() }
        .onChange(of: model.selectedDay) { selectedTime = nil }
        .sheet(item: $openLane) { lane in
            if let record = model.selectedRecord {
                LaneDetailSheet(
                    lane: lane,
                    record: record,
                    summary: model.selectedSummary,
                    end: model.isViewingToday ? model.now : record.interval.end,
                    seated: model.seated
                )
            }
        }
        .sheet(isPresented: $showWeek) {
            if let summary = model.weeklySummary {
                WeeklySummarySheet(summary: summary)
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var dayContent: some View {
        let progress = model.selectedProgress

        if !progress.hasAnyData && !model.isViewingToday {
            MessageCard(
                title: "No Watch data for this day",
                message: "Your Watch didn't record anything Dayline can use on \(model.selectedDay.formatted(.dateTime.weekday(.wide).month().day())). Wearing it through the day and night fills in the ribbon."
            )
        } else {
            if progress.isEarly {
                EarlyDayCard(progress: progress, hasSleep: model.selectedSummary?.night != nil)
            }
            tiles(early: progress.isEarly)
            if !progress.isEarly, let context = model.selectedContext {
                DayContextCard(context: context, enabledLanes: model.enabledLanes)
            }
            if let record = model.selectedRecord {
                DayRibbon(
                    record: record,
                    now: model.isViewingToday ? model.now : nil,
                    markers: model.insightsForSelectedDay,
                    enabledLanes: model.enabledLanes,
                    selectedTime: $selectedTime,
                    onSelect: { openInsight = $0 },
                    onLaneTap: { openLane = $0 }
                )
            } else {
                LoadingCard()
            }
            observations(early: progress.isEarly)
        }
    }

    @ViewBuilder
    private func observations(early: Bool) -> some View {
        let items = model.observationsForSelectedDay
        if !items.isEmpty {
            Eyebrow(model.isViewingToday ? "Today's observations" : "Observations").padding(.top, 4)
            ForEach(items) { insight in
                ObservationRow(insight: insight) { openInsight = insight }
            }
        } else if !early {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.isViewingToday ? "Nothing stands out yet today" : "Nothing stood out on this day")
                    .font(DFont.bodyEmphasis)
                    .foregroundStyle(Palette.textPrimary)
                Text("Dayline flags readings that differ from your own usual, and explains each one.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.isViewingToday, model.weekObservationCount > 0 {
                    Button("See \(model.weekObservationCount) from this week", action: showInsights)
                        .buttonStyle(PillButtonStyle())
                        .padding(.top, 2)
                }
            }
            .glassCard(radius: 20, padding: 14)
        }
    }

    private var showNotificationPrompt: Bool {
        model.isViewingToday && !model.notificationPromptHandled && model.notificationStatus == .notDetermined
    }

    private var title: String {
        let cal = model.calendar
        if cal.isDate(model.selectedDay, inSameDayAs: model.now) { return "Today" }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: model.today), cal.isDate(model.selectedDay, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return model.selectedDay.formatted(.dateTime.weekday(.wide))
    }

    /// Mirrors the Insights tab: "Today" and "This week" counts add up to what it lists.
    private var statusLine: some View {
        let count = model.observationsForSelectedDay.count
        let noun = count == 1 ? "observation" : "observations"
        var text = model.isViewingToday ? "\(count) \(noun) today" : "\(count) \(noun) this day"
        if model.isViewingToday, model.weekObservationCount > 0 {
            text += ", \(model.weekObservationCount) this week"
        }
        let sync = model.lastSync.map { (model.useSampleData ? "Updated " : "Watch synced ") + Format.time12($0) } ?? "Waiting for your Watch"

        return Button(action: showInsights) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                LaneDot(color: count > 0 ? Palette.movement : Palette.textMuted, size: 7)
                Text("\(text) · \(sync)")
                    .font(.scaled(size: 15))
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Insights")
    }

    private func tiles(early: Bool) -> some View {
        let s = model.selectedSummary
        let steps = s?.steps.flatMap { $0 > 0 ? $0 : nil }
        let loud = model.isViewingToday && early ? nil : s?.loudMinutes
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            MetricTile(lane: .sleep, label: "Sleep",
                       value: s?.night.map { Format.duration($0.asleep) } ?? "—", unit: nil,
                       note: sleepNote(s), off: !model.enabledLanes.contains(.sleep))
            MetricTile(lane: .movement, label: "Steps",
                       value: steps.map { Format.int($0) } ?? "—", unit: nil,
                       note: early ? "Not enough data yet" : stepsNote(steps), off: model.status(.steps) == .declined)
            MetricTile(lane: .heart, label: "Resting HR",
                       value: s?.restingHR.map { Format.int($0) } ?? "—", unit: s?.restingHR == nil ? nil : "bpm",
                       note: rhrNote(s), off: model.status(.restingHR) == .declined)
            MetricTile(lane: .sound, label: "Loud time",
                       value: loud.map { Format.int($0) } ?? "—", unit: loud == nil ? nil : "min",
                       note: early ? "Not enough data yet" : loudNote(loud), off: !model.enabledLanes.contains(.sound))
        }
    }

    private func sleepNote(_ s: DailySummary?) -> String {
        guard let asleep = s?.night?.asleep else { return "No sleep recorded" }
        guard let usual = model.usual({ $0.night?.asleep }) else { return "Building your usual" }
        let diff = asleep - usual
        if abs(diff) < 15 * 60 { return "About your usual" }
        return "\(Format.duration(abs(diff))) \(diff < 0 ? "under" : "over") usual"
    }

    private func stepsNote(_ steps: Double?) -> String {
        guard let steps else { return model.isViewingToday ? "No steps yet" : "No steps recorded" }
        guard let usual = model.usual({ $0.steps }) else { return "Building your usual" }
        if model.isViewingToday { return steps >= usual * 0.8 ? "Within usual" : "So far today" }
        if steps < usual * 0.8 { return "Below usual" }
        if steps > usual * 1.2 { return "Above usual" }
        return "Within usual"
    }

    private func rhrNote(_ s: DailySummary?) -> String {
        guard let rhr = s?.restingHR else { return "Not measured yet" }
        guard let usual = model.usual({ $0.restingHR }) else { return "Building your usual" }
        let diff = (rhr - usual).rounded()
        if diff == 0 { return "At your 30-day usual" }
        return "\(diff > 0 ? "+" : "−")\(Format.int(abs(diff))) vs 30-day usual"
    }

    private func loudNote(_ loud: Double?) -> String {
        guard let loud else { return "No sound data" }
        let prior = model.summaries.filter { $0.day < model.selectedDay }.suffix(30).compactMap(\.loudMinutes)
        guard let high = Stats.percentile(prior, 0.75) else { return "Building your usual" }
        let base = loud > high ? "Above usual" : "Within usual"
        return model.isViewingToday ? "\(base) so far" : base
    }
}

/// Shown instead of zeros while today has too little data to compare with the user's usual.
struct EarlyDayCard: View {
    let progress: DayProgress
    let hasSleep: Bool

    private var fraction: Double {
        min((progress.awakeFor ?? 0) / (InsightEngine.earlyDayHours * 3600), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sunrise.fill")
                    .foregroundStyle(Palette.sound)
                    .accessibilityHidden(true)
                Text("Not enough data yet")
                    .font(DFont.cardTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Text("It's early in your day. Steps, loud time and heart-rate context fill in as your Watch syncs, and Dayline starts comparing them with your usual after about \(Format.int(InsightEngine.earlyDayHours)) hours awake.")
                .font(DFont.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if hasSleep {
                Text("Last night's sleep and this morning's resting heart rate are ready below.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressView(value: fraction)
                .tint(Palette.movement)
                .accessibilityLabel("Day progress")
                .accessibilityValue("\(Format.int(fraction * 100)) percent")
            Text("\(progress.awakeFor.map { "Awake \(Format.duration($0))" } ?? "Waiting for your Watch") · \(progress.heartReadings) heart readings so far")
                .font(DFont.caption)
                .foregroundStyle(Palette.textMuted)
        }
        .glassCard(tint: Palette.sound, radius: 24)
    }
}

struct NotificationPromptCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(Palette.movement)
                    .accessibilityHidden(true)
                Text("Hear about new observations")
                    .font(DFont.cardTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Text("Dayline can send a notification when it notices something new today. Built on this iPhone; nothing is sent anywhere.")
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("Turn on") { Task { await model.setNotifications(true) } }
                    .buttonStyle(PillButtonStyle())
                Button("Not now") { model.notificationPromptHandled = true }
                    .font(.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .glassCard(tint: Palette.movement, radius: 22)
    }
}

/// Compact observation row used on Today and in the weekly summary.
struct ObservationRow: View {
    let insight: Insight
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .center, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(insight.lane.color)
                    .frame(width: 4)
                    .frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(insight.eyebrow)
                    Text(insight.title)
                        .font(DFont.bodyEmphasis)
                        .foregroundStyle(Palette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(tint: insight.lane.color, radius: 20, padding: 14)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the evidence")
    }
}

struct WeeklyCard: View {
    let summary: WeeklySummary?
    let onOpen: () -> Void

    var body: some View {
        if let summary {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Eyebrow("Week · \(summary.title)")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.scaled(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.textMuted)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        stat("Avg sleep", summary.averageSleep.map { Format.duration($0) } ?? "—", Palette.sleep)
                        stat("Avg steps", summary.averageSteps.map { Format.int($0) } ?? "—", Palette.movement)
                        stat("Observations", "\(summary.observations.count)", Palette.textPrimary)
                    }
                    if let first = summary.highlights.first {
                        Text(first)
                            .font(DFont.caption)
                            .foregroundStyle(Palette.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassCard(radius: 24)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Weekly summary, \(summary.title)")
            .accessibilityHint("Opens the full week")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("This week")
                Text("A weekly summary appears once Dayline has \(WeeklyReport.minimumDays) days of data.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
            .glassCard(radius: 24)
        }
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.scaled(size: 20, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 5) {
                LaneDot(color: color, size: 6)
                Text(label).font(DFont.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MetricTile: View {
    let lane: Lane
    let label: String
    let value: String
    let unit: String?
    let note: String
    var off = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                LaneDot(color: lane.color)
                Text(label).font(DFont.label).foregroundStyle(lane.color)
            }
            if off {
                Text("Off").font(DFont.metric).foregroundStyle(Palette.textMuted)
                Text("Source declined").font(DFont.caption).foregroundStyle(Palette.textSecondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value).font(DFont.metric).foregroundStyle(value == "—" ? Palette.textMuted : Palette.textPrimary)
                    if let unit { Text(unit).font(DFont.metricUnit).foregroundStyle(Palette.textSecondary) }
                }
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                Text(note).font(DFont.caption).foregroundStyle(Palette.textSecondary).lineLimit(2).minimumScaleFactor(0.85)
            }
        }
        .glassCard(radius: 20, padding: 14)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Today") {
    SamplePreview { _ in
        TodayView(openInsight: .constant(nil))
    }
}

#Preview("Today · early morning") {
    SamplePreview(clock: .earlyMorning) { _ in
        TodayView(openInsight: .constant(nil))
    }
}

#Preview("Today cards") {
    SamplePreview(clock: .earlyMorning) { model in
        PreviewStack {
            EarlyDayCard(progress: model.selectedProgress, hasSleep: model.selectedSummary?.night != nil)
            NotificationPromptCard()
            HStack(spacing: 12) {
                MetricTile(lane: .heart, label: "Resting HR", value: "58", unit: "bpm", note: "+4 over 30 days")
                MetricTile(lane: .sound, label: "Loud time", value: "—", unit: nil, note: "Source off", off: true)
            }
            ForEach(Array(model.insights.prefix(3))) { insight in
                ObservationRow(insight: insight) {}
            }
            WeeklyCard(summary: model.weeklySummary) {}
        }
    }
}
