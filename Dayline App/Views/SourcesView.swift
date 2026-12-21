import SwiftUI

struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false
    @State private var showAccess = false
    @State private var previewMessage: String?

    var body: some View {
        ScreenScaffold(title: "Sources") {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "checkmark.shield")
                    .font(.scaled(size: 20, weight: .medium))
                    .foregroundStyle(Palette.movement)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.movement.opacity(0.12)))
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Stays on this iPhone").font(.scaled(size: 18, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                    Text("All analysis runs on-device. Nothing is uploaded. No location access.")
                        .font(.scaled(size: 15)).foregroundStyle(Palette.textSecondary)
                }
            }
            .glassCard(radius: 24)

            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(model.useSampleData ? "Sample data" : "Apple Health").padding(.bottom, 8)
                ForEach(Array(SourceKind.allCases.enumerated()), id: \.element) { index, kind in
                    SourceRow(kind: kind, status: model.status(kind), isSample: model.useSampleData) {
                        handleTap(kind)
                    }
                    if index < SourceKind.allCases.count - 1 {
                        Divider().overlay(Palette.hairline)
                    }
                }
            }
            .glassCard(radius: 24)

            Text(model.useSampleData
                 ? "In sample mode you can switch a source off to see how Dayline handles a declined permission."
                 : "Dayline reads new samples when Health has them and never keeps the motion sensors running.")
                .font(DFont.caption)
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, 4)

            accessCard
            notificationsCard
            dataCard
        }
        .sheet(isPresented: $showAccess) { PermissionsSheet() }
        .task { await model.refreshNotificationStatus() }
    }

    private var accessCard: some View {
        Button { showAccess = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.scaled(size: 18, weight: .medium))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Manage or revoke access").font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                    Text("Health, Motion & Fitness and notifications")
                        .font(DFont.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(radius: 24)
        .accessibilityHint("Shows where to change each permission")
    }

    private func sendPreview() async {
        let sent = await model.sendPreviewNotification()
        if sent {
            previewMessage = "Sent. Lock your phone or leave Dayline; it arrives in about 5 seconds."
        } else if model.insights.isEmpty {
            previewMessage = "There's no observation to preview yet."
        } else {
            previewMessage = "Notifications aren't allowed for Dayline."
        }
    }

    private var notificationsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Notifications")
            Toggle(isOn: Binding(
                get: { model.notificationsEnabled && model.notificationsAllowed },
                set: { on in Task { await model.setNotifications(on) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New observations").font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                    Text("A notification when Dayline notices something new today.")
                        .font(DFont.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .tint(Palette.movement)
            .disabled(model.notificationsBlocked)

            if model.notificationsBlocked {
                Text("Notifications are off for Dayline in Settings.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.sound)
                Button("Open notification settings") { model.openNotificationSettings() }
                    .buttonStyle(PillButtonStyle())
            } else {
                Divider().overlay(Palette.hairline)
                Button("Send a preview") {
                    Task { await sendPreview() }
                }
                .font(.scaled(size: 15, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                if let previewMessage {
                    Text(previewMessage)
                        .font(DFont.caption)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .glassCard(radius: 24)
    }

    private var dataCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Data")
            Toggle(isOn: Binding(
                get: { model.useSampleData },
                set: { on in Task { await model.setSampleData(on) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use sample data").font(.scaled(size: 16, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                    Text("Two weeks of generated Watch data for demos and the simulator.")
                        .font(DFont.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .tint(Palette.movement)
            .disabled(!HealthDataSource.isAvailable)

            if model.useSampleData {
                Divider().overlay(Palette.hairline)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sample time of day").font(DFont.bodyEmphasis).foregroundStyle(Palette.textPrimary)
                    GlassSegmented(
                        options: AppModel.SampleClock.allCases.map { ($0, $0.title) },
                        selection: Binding<AppModel.SampleClock>(
                            get: { model.sampleClock },
                            set: { (clock: AppModel.SampleClock) -> Void in
                                Task { @MainActor () -> Void in await model.setSampleClock(clock) }
                            }
                        )
                    )
                    Text("Replays today at 7:15 AM to show how Dayline looks before there's enough data.")
                        .font(DFont.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().overlay(Palette.hairline)

            Button("Show welcome again") { confirmReset = true }
                .font(.scaled(size: 15, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .confirmationDialog("Show the welcome screen again?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Show welcome") { model.resetOnboarding() }
                }
        }
        .glassCard(radius: 24)
    }

    private func handleTap(_ kind: SourceKind) {
        if model.useSampleData {
            model.toggleSimulated(kind)
        } else {
            model.openSettings()
        }
    }
}

struct SourceRow: View {
    let kind: SourceKind
    let status: SourceStatus
    let isSample: Bool
    let onAction: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(kind.badge)
                .font(.scaled(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(kind.lane.color)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 11).fill(kind.lane.color.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(kind.lane.color.opacity(0.7), lineWidth: 1.2))

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.scaled(size: 16, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                Text(note).font(.scaled(size: 14)).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var note: String {
        switch status {
        case .declined: kind.declinedNote
        case .noData: kind == .headphones ? "Waiting for your Watch." : "No data yet. Check access in Settings if this persists."
        case .unavailable: "Not available on this device."
        case .on: kind.purpose
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch status {
        case .on:
            Button(action: onAction) {
                HStack(spacing: 5) {
                    LaneDot(color: Palette.movement, size: 7)
                    Text("On").font(.scaled(size: 15, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!isSample)
            .accessibilityHint(isSample ? "Switches this sample source off" : "")
        case .declined:
            Button("Allow", action: onAction).buttonStyle(PillButtonStyle(prominent: false))
        case .noData:
            Text("No data yet").font(.scaled(size: 14)).foregroundStyle(Palette.textSecondary)
        case .unavailable:
            Text("Unavailable").font(.scaled(size: 14)).foregroundStyle(Palette.textSecondary)
        }
    }
}

#Preview("Sources") {
    SamplePreview { _ in
        SourcesView()
    }
}

#Preview("Source rows") {
    SamplePreview { _ in
        PreviewStack {
            SourceRow(kind: .heartRate, status: .on, isSample: false) {}
            SourceRow(kind: .sound, status: .declined, isSample: false) {}
            SourceRow(kind: .headphones, status: .noData, isSample: false) {}
            SourceRow(kind: .sleep, status: .on, isSample: true) {}
        }
    }
}
