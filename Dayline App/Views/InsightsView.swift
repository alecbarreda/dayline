import SwiftUI

struct InsightsView: View {
    enum Filter: Hashable {
        case all
        case kind(Insight.Kind)
    }

    @Environment(AppModel.self) private var model
    @Binding var openInsight: Insight?
    @State private var filter: Filter = .all

    private var filtered: [Insight] {
        switch filter {
        case .all: model.insights
        case .kind(let kind): model.insights.filter { $0.kind == kind }
        }
    }

    var body: some View {
        ScreenScaffold(title: "Insights") {
            GlassSegmented(options: [
                (Filter.all, "All"),
                (.kind(.inferred), "Inferred"),
                (.kind(.measured), "Measured"),
                (.kind(.pattern), "Patterns")
            ], selection: $filter)

            SampleDataBanner()

            if model.phase == .loading && model.insights.isEmpty {
                LoadingCard()
            } else if filtered.isEmpty {
                MessageCard(
                    title: "Nothing to explain yet",
                    message: model.insights.isEmpty
                        ? "Dayline needs about a week of Watch data to learn your usual. Observations appear here once something stands out."
                        : "No observations of this type right now."
                )
            } else {
                ForEach(Insight.Group.allCases, id: \.self) { group in
                    let items = filtered.filter { $0.group == group }
                    if !items.isEmpty {
                        Eyebrow(group.rawValue).padding(.top, 4)
                        ForEach(items) { insight in
                            InsightCard(insight: insight) { openInsight = insight }
                        }
                    }
                }
            }
        }
        .refreshable { await model.load() }
    }
}

struct InsightCard: View {
    let insight: Insight
    let onSeeWhy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "diamond.fill").font(.scaled(size: 9)).foregroundStyle(Palette.textPrimary)
                Eyebrow(insight.eyebrow)
            }
            Text(insight.title)
                .font(DFont.cardTitle)
                .foregroundStyle(Palette.textPrimary)
            Text.markdown(insight.summary)
                .font(DFont.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .center) {
                Text(insight.footnote)
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 8)
                Button("See why", action: onSeeWhy)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityHint("Opens the evidence for \(insight.title)")
            }
            .padding(.top, 4)
        }
        .glassCard(tint: insight.lane.color, radius: 24, padding: 16)
    }
}

#Preview("Insights") {
    SamplePreview { _ in
        InsightsView(openInsight: .constant(nil))
    }
}

#Preview("Insight card") {
    SamplePreview { model in
        PreviewStack {
            ForEach(Array(model.insights.prefix(2))) { insight in
                InsightCard(insight: insight) {}
            }
        }
    }
}
