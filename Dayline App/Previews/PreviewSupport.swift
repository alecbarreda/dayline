import SwiftUI

/// Loads Dayline's sample data, then hands the ready model to the preview.
struct SamplePreview<Content: View>: View {
    var clock: AppModel.SampleClock = .live
    var onboarded = true
    @ViewBuilder let content: (AppModel) -> Content

    @State private var model: AppModel? = nil

    var body: some View {
        ZStack {
            if let model {
                content(model)
                    .environment(model)
            } else {
                AmbientBackground()
                ProgressView().tint(Palette.textSecondary)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Palette.textPrimary)
        .task {
            guard model == nil else { return }
            let sample = AppModel()
            sample.hasOnboarded = onboarded
            sample.useSampleData = true
            sample.sampleClock = clock
            await sample.load()
            model = sample
        }
    }
}

/// Dark background and a scrolling column, for previewing smaller components.
struct PreviewStack<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    content()
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Finds a sample insight with the given kind of evidence.
struct InsightPreview<Content: View>: View {
    let evidence: Evidence.Kind
    @ViewBuilder let content: (Insight) -> Content

    init(_ evidence: Evidence.Kind, @ViewBuilder content: @escaping (Insight) -> Content) {
        self.evidence = evidence
        self.content = content
    }

    var body: some View {
        SamplePreview { model in
            if let insight = model.insights.first(where: { $0.evidence.kind == evidence }) {
                content(insight)
            } else {
                PreviewStack {
                    MessageCard(title: "No sample insight",
                                message: "The sample data didn't produce \(String(describing: evidence)) evidence today.")
                }
            }
        }
    }
}

extension Evidence {
    enum Kind {
        case activation, shortSleep, loudEvenings, bedtime, recurring, recovery
        case sleepActivity, trend, daySeries, workout, comparison
    }

    var kind: Kind {
        switch self {
        case .activation: .activation
        case .shortSleep: .shortSleep
        case .loudEvenings: .loudEvenings
        case .bedtime: .bedtime
        case .recurring: .recurring
        case .recovery: .recovery
        case .sleepActivity: .sleepActivity
        case .trend: .trend
        case .daySeries: .daySeries
        case .workout: .workout
        case .comparison: .comparison
        }
    }
}
