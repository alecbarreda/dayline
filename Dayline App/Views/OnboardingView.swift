import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    laneIllustration
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)

                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow("Dayline")
                        Text("Your day, read in context.")
                            .font(.scaled(size: 36, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                        Text("Dayline lines up what your Apple Watch already records, so a reading means something.")
                            .font(.scaled(size: 17))
                            .foregroundStyle(Palette.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Lane.allCases) { lane in
                            HStack(alignment: .top, spacing: 12) {
                                LaneDot(color: lane.color, size: 8).padding(.top, 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(lane.title).font(.scaled(size: 17, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                                    Text(lane.blurb).font(.scaled(size: 15)).foregroundStyle(Palette.textSecondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }

                    VStack(spacing: 12) {
                        Button {
                            Task {
                                working = true
                                await model.connectHealth()
                                working = false
                            }
                        } label: {
                            HStack {
                                if working { ProgressView().tint(.black) }
                                Text("Continue to Health access")
                            }
                        }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(working)

                        Button("Explore with sample data") {
                            Task { await model.startWithSampleData() }
                        }
                        .font(.scaled(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .disabled(working)

                        Text("Everything stays on this iPhone. You choose each data type.")
                            .font(DFont.caption)
                            .foregroundStyle(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear { glow = !reduceMotion }
    }

    private var laneIllustration: some View {
        let lanes: [(Lane, CGFloat, CGFloat)] = [
            (.movement, 0.10, 0.36), (.heart, 0.40, 0.55), (.sound, 0.60, 0.20), (.sleep, 0.05, 0.48)
        ]
        return HStack(spacing: 14) {
            ForEach(lanes, id: \.0) { lane, offset, length in
                GeometryReader { geo in
                    let h = geo.size.height
                    ZStack(alignment: .top) {
                        Capsule().fill(Color.white.opacity(0.06))
                            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                        Capsule()
                            .fill(lane.color)
                            .frame(width: geo.size.width - 16, height: lane == .sound ? geo.size.width - 16 : h * length)
                            .shadow(color: lane.color.opacity(glow ? 0.8 : 0.3), radius: glow ? 18 : 8)
                            .offset(y: h * offset + 8)
                    }
                }
                .frame(width: 56, height: 220)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 2).repeatForever(autoreverses: true), value: glow)
        .accessibilityHidden(true)
    }
}

#Preview {
    SamplePreview(onboarded: false) { _ in
        OnboardingView()
    }
}
