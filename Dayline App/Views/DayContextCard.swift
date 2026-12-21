import SwiftUI

/// The day's movement broken down by context, and heart-rate rises read against
/// what the user was doing at the time.
struct DayContextCard: View {
    let context: DayContext
    let enabledLanes: Set<Lane>

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Day in context")

            if enabledLanes.contains(.movement) {
                HStack(alignment: .top, spacing: 0) {
                    stat("On the move", context.active)
                    stat("Exercise", context.exercise)
                    stat("In a vehicle", context.vehicle)
                    stat("Longest still", context.longestStill?.duration ?? 0)
                }
            }

            if enabledLanes.isSuperset(of: [.heart, .movement]) {
                Divider().overlay(Palette.hairline)
                Text("Heart rate above your seated range")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                VStack(spacing: 10) {
                    row(Palette.movement, "Moving or just after", "Physical activation", context.physicalActivation)
                    row(Palette.heart, "Still, 5+ minutes", "Possible mental or emotional arousal", context.sustainedStillRises)
                    row(Palette.heart.opacity(0.55), "Still, brief", "Unexplained activation", context.briefStillRises)
                    if enabledLanes.contains(.sound) {
                        row(Palette.sound, "Still, in a loud place", "Linked to noise", context.loudRises)
                    }
                }
            } else {
                Text("Heart readings need both the heart and motion sources to be read in context.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .glassCard(radius: 24)
    }

    private func stat(_ label: String, _ value: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value < 60 ? "0m" : Format.duration(value))
                .font(.scaled(size: 18, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
            Text(label)
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ color: Color, _ context: String, _ reading: String, _ value: TimeInterval) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            LaneDot(color: color, size: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(reading).font(.scaled(size: 15, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                Text(context).font(DFont.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            Text("\(Format.int(value / 60)) min")
                .font(.scaled(size: 15, weight: .semibold))
                .foregroundStyle(value >= 60 ? Palette.textPrimary : Palette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    SamplePreview { model in
        PreviewStack {
            if let context = model.selectedContext {
                DayContextCard(context: context, enabledLanes: model.enabledLanes)
            }
        }
    }
}
