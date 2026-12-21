import SwiftUI

enum AppTab: Hashable {
    case today, insights, trends, sources
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if model.hasOnboarded {
                MainTabView()
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: model.hasOnboarded)
        .task {
            if model.hasOnboarded, model.phase == .idle { await model.load() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await model.didBecomeActive() }
        }
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = .today
    @State private var openInsight: Insight?

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "calendar", value: AppTab.today) {
                TodayView(openInsight: $openInsight) { tab = .insights }
            }
            Tab("Insights", systemImage: "text.bubble", value: AppTab.insights) {
                InsightsView(openInsight: $openInsight)
            }
            Tab("Trends", systemImage: "chart.xyaxis.line", value: AppTab.trends) {
                TrendsView()
            }
            Tab("Sources", systemImage: "checkmark.shield", value: AppTab.sources) {
                SourcesView()
            }
        }
        .sheet(item: $openInsight) { insight in
            EvidenceSheet(insight: insight)
        }
        .onAppear {
            applyLaunchArguments()
            handle(model.route)
        }
        .onChange(of: model.insights.count) {
            applyLaunchArguments()
            handle(model.route)
        }
        .onChange(of: model.phase) { handle(model.route) }
        .onChange(of: model.route) { _, route in handle(route) }
    }

    /// Opens what a tapped notification points to, once the data it refers to has loaded.
    private func handle(_ route: NotificationRoute?) {
        guard let route else { return }
        switch route {
        case .insights:
            tab = .insights
            model.route = nil
        case .insight(let id):
            if let insight = model.insight(withID: id) {
                tab = .insights
                openInsight = insight
                model.route = nil
            } else if model.phase == .ready {
                tab = .insights
                model.route = nil
            }
        }
    }

    /// `-startTab trends` / `-openEvidence short-sleep` jump straight to a screen (demos and screenshots).
    private func applyLaunchArguments() {
        let defaults = UserDefaults.standard
        switch defaults.string(forKey: "startTab") {
        case "insights": tab = .insights
        case "trends": tab = .trends
        case "sources": tab = .sources
        default: break
        }
        if openInsight == nil, let prefix = defaults.string(forKey: "openEvidence") {
            openInsight = model.insights.first { $0.id.hasPrefix(prefix) }
        }
    }
}

/// Common scaffold: ambient background, large title, scrolling content.
struct ScreenScaffold<Content: View, Trailing: View>: View {
    let title: String
    var eyebrow: String?
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let eyebrow { Eyebrow(eyebrow) }
                        HStack(alignment: .center) {
                            Text(title)
                                .font(DFont.largeTitle)
                                .foregroundStyle(Palette.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            trailing()
                        }
                    }
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }
}

extension ScreenScaffold where Trailing == EmptyView {
    init(title: String, eyebrow: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.eyebrow = eyebrow
        self.trailing = { EmptyView() }
        self.content = content
    }
}

struct LoadingCard: View {
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Palette.textSecondary)
            Text("Reading your Health data…")
                .font(DFont.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .glassCard()
    }
}

struct MessageCard: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(DFont.cardTitle).foregroundStyle(Palette.textPrimary)
            Text(message).font(DFont.body).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PillButtonStyle())
                    .padding(.top, 4)
            }
        }
        .glassCard()
    }
}

struct SampleDataBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.useSampleData {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Palette.sound)
                    .padding(.top, 2)
                Text(model.fellBackToSample
                     ? "Not enough Health history yet, so Dayline is showing sample data. Switch in Sources once your Watch has synced a few days."
                     : "Showing sample data. Switch to your Health data in Sources.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .glassCard(tint: Palette.sound, radius: 16, padding: 12)
        }
    }
}

#Preview {
    RootView()
        .environment(AppModel())
        .preferredColorScheme(.dark)
}

#Preview("Main tabs") {
    SamplePreview { _ in
        MainTabView()
    }
}

#Preview("Scaffold & cards") {
    SamplePreview { _ in
        ScreenScaffold(title: "Today", eyebrow: "Thu · Dec 3") {
            SampleDataBanner()
            LoadingCard()
            MessageCard(title: "Not enough history yet",
                        message: "Trends need at least three days of data for each measure.",
                        actionTitle: "Use sample data",
                        action: {})
        }
    }
}
