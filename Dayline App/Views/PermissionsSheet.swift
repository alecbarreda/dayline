import SwiftUI
import UserNotifications

/// Where each permission lives and how to turn it off. iOS keeps these switches in
/// Settings and the Health app, so Dayline links there instead of changing them itself.
struct PermissionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Eyebrow("Manage access")
                    Spacer()
                    CircleIconButton(systemImage: "xmark") { dismiss() }
                        .accessibilityLabel("Close")
                }
                Text("Change or revoke access")
                    .font(DFont.sheetTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Apple keeps these switches in Settings and the Health app, so only you can change them. Dayline re-checks its access when you come back.")
                    .font(DFont.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if model.useSampleData {
                    Text("You're viewing sample data. These settings apply to your real Health data.")
                        .font(DFont.caption)
                        .foregroundStyle(Palette.textSecondary)
                        .glassCard(tint: Palette.sound, radius: 16, padding: 12)
                }

                PermissionCard(
                    icon: "heart.text.square",
                    color: Palette.heart,
                    title: "Apple Health",
                    status: healthStatus,
                    steps: [
                        "Open the Health app.",
                        "Tap your profile picture, then Apps.",
                        "Choose Dayline and switch off the types you want to revoke, or Turn Off All."
                    ],
                    note: "Also under Settings › Health › Data Access & Devices › Dayline. Apple doesn't tell apps when read access is turned off, so a revoked type shows as \u{201C}No data\u{201D} in Sources.",
                    action: ("Open Health", { model.openHealthApp() })
                )

                PermissionCard(
                    icon: "figure.walk.motion",
                    color: Palette.movement,
                    title: "Motion & Fitness",
                    status: label(for: model.status(.motion)),
                    steps: [
                        "Open Dayline's page in Settings.",
                        "Switch off Motion & Fitness."
                    ],
                    note: "Without motion, heart readings can't be matched to what you were doing, so the context card and activation insights are hidden.",
                    action: ("Open Dayline Settings", { model.openSettings() })
                )

                PermissionCard(
                    icon: "bell.badge",
                    color: Palette.sound,
                    title: "Notifications",
                    status: notificationStatus,
                    steps: [
                        "Open Dayline's notification settings.",
                        "Switch off Allow Notifications."
                    ],
                    note: "To pause alerts without changing the system setting, use the switch in Sources.",
                    action: ("Open Notification Settings", { model.openNotificationSettings() })
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Palette.sheet.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }

    private var healthStatus: String {
        let health = SourceKind.allCases.filter { $0 != .motion }
        if health.allSatisfy({ model.status($0) == .unavailable }) { return "Not available on this device" }
        let on = health.filter { model.status($0) == .on }.count
        return "\(on) of \(health.count) types sending data"
    }

    private var notificationStatus: String {
        switch model.notificationStatus {
        case .authorized, .provisional, .ephemeral: model.notificationsEnabled ? "Allowed · on in Dayline" : "Allowed · paused in Dayline"
        case .denied: "Off in Settings"
        default: "Not asked yet"
        }
    }

    private func label(for status: SourceStatus) -> String {
        switch status {
        case .on: "Allowed"
        case .declined: "Off"
        case .noData: "Not asked yet"
        case .unavailable: "Not available on this device"
        }
    }
}

private struct PermissionCard: View {
    let icon: String
    let color: Color
    let title: String
    let status: String
    let steps: [String]
    let note: String
    let action: (String, () -> Void)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.scaled(size: 18, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11).fill(color.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                    Text(status).font(DFont.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)")
                            .font(DFont.eyebrow)
                            .foregroundStyle(color)
                            .frame(width: 16, alignment: .leading)
                        Text(step)
                            .font(DFont.body)
                            .foregroundStyle(Palette.textPrimary.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            Text(note)
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action.0, action: action.1)
                .buttonStyle(PillButtonStyle())
        }
        .glassCard(tint: color, radius: 24)
    }
}

#Preview {
    SamplePreview { _ in
        PermissionsSheet()
    }
}
