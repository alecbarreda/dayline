import SwiftUI
import Observation
import UserNotifications

/// Where a tapped notification should take the user.
enum NotificationRoute: Equatable {
    case insight(String)
    case insights
}

@Observable
final class AppModel {
    enum Phase: Equatable {
        case idle, loading, ready
        case failed(String)
    }

    /// Sample mode can pretend it is early morning to show the early-day state.
    enum SampleClock: String, CaseIterable, Identifiable {
        case live, earlyMorning

        var id: String { rawValue }
        var title: String { self == .live ? "Now" : "7:15 AM" }
    }

    private enum Keys {
        static let onboarded = "hasOnboarded"
        static let sample = "useSampleData"
        static let notify = "notifyObservations"
        static let notifyAsked = "notificationPromptHandled"
        static let seen = "seenObservations"
        static let sampleSeen = "seenObservations.sample"
        static let sampleClock = "sampleClock"
    }

    static let historyDays = 90
    static let detailDays = 14

    var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: Keys.onboarded) }
    }
    var useSampleData: Bool {
        didSet { UserDefaults.standard.set(useSampleData, forKey: Keys.sample) }
    }
    /// The user's in-app choice; the system permission is tracked separately.
    var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: Keys.notify) }
    }
    var notificationPromptHandled: Bool {
        didSet { UserDefaults.standard.set(notificationPromptHandled, forKey: Keys.notifyAsked) }
    }
    var notificationStatus: UNAuthorizationStatus = .notDetermined
    var sampleClock: SampleClock = .live
    /// True when the user asked for Health but there wasn't enough history yet.
    var fellBackToSample = false

    var phase: Phase = .idle
    var now: Date = .now
    var loadedAt: Date = .distantPast
    var selectedDay: Date
    var summaries: [DailySummary] = []
    var recentDays: [DayRecord] = []
    var selectedRecord: DayRecord?
    var insights: [Insight] = []
    var seated: ClosedRange<Double>?
    var lastSync: Date?
    /// Set when a notification is tapped; the tab view consumes it.
    var route: NotificationRoute?

    private var reportedStatuses: [SourceKind: SourceStatus] = [:]
    /// In sample mode the user can switch sources off to see how Dayline degrades.
    var simulatedOff: Set<SourceKind> = []

    @ObservationIgnored private var source: WellnessSource?
    @ObservationIgnored private var health: HealthDataSource?
    @ObservationIgnored private var refreshOnReturn = false
    let calendar = Calendar.current

    init() {
        let defaults = UserDefaults.standard
        hasOnboarded = defaults.bool(forKey: Keys.onboarded)
        useSampleData = defaults.bool(forKey: Keys.sample)
        notificationsEnabled = defaults.bool(forKey: Keys.notify)
        notificationPromptHandled = defaults.bool(forKey: Keys.notifyAsked)
        sampleClock = defaults.string(forKey: Keys.sampleClock).flatMap { SampleClock(rawValue: $0) } ?? .live
        selectedDay = Calendar.current.startOfDay(for: .now)

        NotificationService.shared.onOpen = { [weak self] route in
            self?.route = route
        }
    }

    // MARK: Derived state

    var statuses: [SourceKind: SourceStatus] {
        var result = reportedStatuses
        for kind in simulatedOff { result[kind] = .declined }
        return result
    }

    func status(_ kind: SourceKind) -> SourceStatus {
        statuses[kind] ?? .noData
    }

    var enabledLanes: Set<Lane> {
        var lanes = Set(Lane.allCases)
        if status(.heartRate) == .declined { lanes.remove(.heart) }
        if status(.motion) == .declined { lanes.remove(.movement) }
        if status(.sound) == .declined { lanes.remove(.sound) }
        if status(.sleep) == .declined { lanes.remove(.sleep) }
        return lanes
    }

    var enabledSources: Set<SourceKind> {
        Set(SourceKind.allCases.filter { status($0) != .declined })
    }

    var today: Date { calendar.startOfDay(for: now) }
    var isViewingToday: Bool { calendar.isDate(selectedDay, inSameDayAs: now) }
    var canGoBack: Bool { (calendar.dateComponents([.day], from: selectedDay, to: today).day ?? 0) < Self.historyDays - 1 }

    var selectedSummary: DailySummary? {
        summaries.first { calendar.isDate($0.day, inSameDayAs: selectedDay) }
    }

    /// Observations with a ribbon marker on the selected day.
    var insightsForSelectedDay: [Insight] {
        insights.filter { insight in
            guard let marker = insight.marker else { return false }
            return calendar.isDate(marker.start, inSameDayAs: selectedDay)
        }
    }

    /// Everything Dayline observed for the selected day; for today this is the Insights tab's "Today" group.
    var observationsForSelectedDay: [Insight] {
        InsightEngine.observations(on: selectedDay, in: insights, now: now, calendar: calendar)
    }

    var weekObservationCount: Int {
        insights.filter { $0.group == .thisWeek }.count
    }

    var selectedProgress: DayProgress {
        InsightEngine.progress(record: selectedRecord, summary: selectedSummary, now: now, calendar: calendar)
    }

    var selectedContext: DayContext? {
        guard let record = selectedRecord else { return nil }
        return InsightEngine.dayContext(record, seated: seated, until: isViewingToday ? now : record.interval.end)
    }

    var weeklySummary: WeeklySummary? {
        WeeklyReport.make(summaries: summaries, recentDays: recentDays, insights: insights,
                          endingOn: selectedDay, now: now, calendar: calendar)
    }

    func trends(window: Int) -> [TrendSeries] {
        InsightEngine.trends(summaries: summaries, window: window, now: now, calendar: calendar, enabledSources: enabledSources)
    }

    /// Median of a value over the 30 days before the selected day.
    func usual(_ value: (DailySummary) -> Double?) -> Double? {
        let prior = summaries.filter { $0.day < selectedDay }.suffix(30)
        return Stats.median(prior.compactMap(value))
    }

    private func currentDate() -> Date {
        let real = Date.now
        guard useSampleData, sampleClock == .earlyMorning,
              let early = calendar.date(bySettingHour: 7, minute: 15, second: 0, of: real) else { return real }
        return min(real, early)
    }

    // MARK: Loading

    func load() async {
        phase = .loading
        now = currentDate()
        loadedAt = .now
        let src = makeSource()
        source = src

        do {
            let end = today
            let history = try await src.summaries(endingOn: end, count: Self.historyDays)
            var days: [DayRecord] = []
            for back in (0..<Self.detailDays).reversed() {
                guard let day = calendar.date(byAdding: .day, value: -back, to: end) else { continue }
                days.append(try await src.dayRecord(for: day))
            }
            let statuses = await src.statuses()

            if !src.isSample, days.reduce(0, { $0 + $1.hr.count }) < 100 {
                fellBackToSample = true
                useSampleData = true
                await load()
                return
            }

            summaries = history
            recentDays = days
            reportedStatuses = statuses
            lastSync = days.compactMap(\.latestSample).max()
            if selectedDay > end { selectedDay = end }
            recompute()
            await loadSelectedRecord()
            phase = .ready
            await refreshNotificationStatus()
            await announceNewObservations()
            if let health = src as? HealthDataSource {
                await health.startObserving { [weak self] in
                    Task { @MainActor in await self?.healthDidUpdate() }
                }
            }
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    static func message(for error: Error) -> String {
        let text = error.localizedDescription
        return text.isEmpty ? "Something went wrong reading your data. Pull down to try again." : text
    }

    /// HealthKit only wakes the app for background delivery when its observer queries are
    /// registered at launch, so this runs before any view appears.
    func resumeObservingIfNeeded() {
        guard hasOnboarded, !useSampleData, HealthDataSource.isAvailable else { return }
        let hs = healthSource()
        Task {
            await hs.startObserving { [weak self] in
                Task { @MainActor in await self?.healthDidUpdate() }
            }
        }
    }

    /// Called by HealthKit background delivery; coalesces bursts of updates.
    func healthDidUpdate() async {
        guard !useSampleData, phase != .loading, Date.now.timeIntervalSince(loadedAt) > 60 else { return }
        await load()
    }

    /// Reload when the app comes back after a while, or after the user visited Settings.
    func didBecomeActive() async {
        guard hasOnboarded, phase != .loading else { return }
        let stale = Date.now.timeIntervalSince(loadedAt) > 300
        if refreshOnReturn || stale {
            refreshOnReturn = false
            await load()
        } else {
            await refreshNotificationStatus()
        }
    }

    func recompute() {
        seated = InsightEngine.seatedRange(recentDays)
        insights = InsightEngine.insights(for: EngineInput(
            now: now,
            calendar: calendar,
            summaries: summaries,
            recentDays: recentDays,
            enabledLanes: enabledLanes
        ))
    }

    func moveDay(by delta: Int) async {
        guard let target = calendar.date(byAdding: .day, value: delta, to: selectedDay),
              target <= today,
              (calendar.dateComponents([.day], from: target, to: today).day ?? 0) < Self.historyDays else { return }
        selectedDay = target
        await loadSelectedRecord()
    }

    func goToToday() async {
        guard !isViewingToday else { return }
        selectedDay = today
        await loadSelectedRecord()
    }

    private func loadSelectedRecord() async {
        if let cached = recentDays.first(where: { calendar.isDate($0.day, inSameDayAs: selectedDay) }) {
            selectedRecord = cached
        } else {
            selectedRecord = try? await source?.dayRecord(for: selectedDay)
        }
    }

    private func makeSource() -> WellnessSource {
        if useSampleData || !HealthDataSource.isAvailable {
            return SampleDataSource(now: now, calendar: calendar)
        }
        return healthSource()
    }

    private func healthSource() -> HealthDataSource {
        if let health { return health }
        let created = HealthDataSource(calendar: calendar)
        health = created
        return created
    }

    // MARK: Notifications

    var notificationsAllowed: Bool {
        notificationStatus == .authorized || notificationStatus == .provisional
    }

    var notificationsBlocked: Bool { notificationStatus == .denied }

    func refreshNotificationStatus() async {
        notificationStatus = await NotificationService.shared.status()
    }

    /// Turns observation alerts on or off, asking for permission the first time.
    func setNotifications(_ on: Bool) async {
        notificationPromptHandled = true
        guard on else {
            notificationsEnabled = false
            return
        }
        if notificationStatus == .notDetermined {
            await NotificationService.shared.requestAuthorization()
            await refreshNotificationStatus()
        }
        notificationsEnabled = notificationsAllowed
    }

    /// Posts today's observations the user hasn't been told about yet. The first run
    /// only records what's already there, so opening the app never floods the user.
    /// Sample and Health data keep separate histories so switching modes never re-announces anything.
    private func announceNewObservations() async {
        let storeKey = useSampleData ? Keys.sampleSeen : Keys.seen
        let stored = UserDefaults.standard.stringArray(forKey: storeKey)
        let isFirstRun = stored == nil
        var seen = Set(stored ?? [])
        let fresh = ObservationTracker.unseen(insights, seen: seen, calendar: calendar)
        guard !fresh.isEmpty || isFirstRun else { return }

        for insight in fresh {
            seen.insert(ObservationTracker.key(for: insight, calendar: calendar))
        }
        UserDefaults.standard.set(ObservationTracker.pruned(seen, now: now), forKey: storeKey)

        if !isFirstRun, notificationsEnabled, notificationsAllowed, !fresh.isEmpty {
            await NotificationService.shared.announce(fresh)
        }
    }

    /// Sends the newest observation as a notification in 5 seconds, so it can be seen from the lock screen.
    func sendPreviewNotification() async -> Bool {
        guard let insight = insights.first else { return false }
        if notificationStatus == .notDetermined {
            await NotificationService.shared.requestAuthorization()
            await refreshNotificationStatus()
        }
        guard notificationsAllowed else { return false }
        await NotificationService.shared.announce([insight], delay: 5)
        return true
    }

    func insight(withID id: String) -> Insight? {
        insights.first { $0.id == id }
    }

    // MARK: Actions

    func connectHealth() async {
        if HealthDataSource.isAvailable {
            let hs = healthSource()
            try? await hs.requestAuthorization()
            await hs.requestMotionAccess()
            useSampleData = false
            fellBackToSample = false
        } else {
            useSampleData = true
            fellBackToSample = true
        }
        hasOnboarded = true
        await load()
    }

    func startWithSampleData() async {
        useSampleData = true
        fellBackToSample = false
        hasOnboarded = true
        await load()
    }

    func setSampleData(_ on: Bool) async {
        if !on, HealthDataSource.isAvailable {
            try? await healthSource().requestAuthorization()
        }
        useSampleData = on
        fellBackToSample = false
        simulatedOff = []
        await load()
    }

    /// 7:15 AM replays today from the morning: its observations start unannounced, so
    /// switching back to Now notifies about whatever appeared since.
    func setSampleClock(_ clock: SampleClock) async {
        sampleClock = clock
        if clock == .earlyMorning {
            UserDefaults.standard.removeObject(forKey: Keys.sampleSeen)
        }
        selectedDay = calendar.startOfDay(for: .now)
        await load()
    }

    func toggleSimulated(_ kind: SourceKind) {
        if simulatedOff.contains(kind) {
            simulatedOff.remove(kind)
        } else {
            simulatedOff.insert(kind)
        }
        recompute()
    }

    func resetOnboarding() {
        hasOnboarded = false
        simulatedOff = []
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        refreshOnReturn = true
        UIApplication.shared.open(url)
    }

    func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return openSettings() }
        refreshOnReturn = true
        UIApplication.shared.open(url)
    }

    /// Opens the Health app, where read access is managed; falls back to Dayline's page in Settings.
    func openHealthApp() {
        guard let url = URL(string: "x-apple-health://") else { return openSettings() }
        refreshOnReturn = true
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened { self?.openSettings() }
        }
    }
}
