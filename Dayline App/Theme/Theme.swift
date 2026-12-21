import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Design tokens from the Dayline design system.
/// Secondary text was lifted from #9AA4B0 to #BAC2CC after feedback that small
/// gray text on the dark background was hard to read (≈ 10:1 contrast on bg/base).
enum Palette {
    static let base = Color(hex: 0x06080C)
    static let textPrimary = Color(hex: 0xF2F5F7)
    static let textSecondary = Color(hex: 0xBAC2CC)
    static let textMuted = Color(hex: 0xA3ADB9)
    static let movement = Color(hex: 0x3CF0B0)
    static let heart = Color(hex: 0xFF5C7A)
    static let sleep = Color(hex: 0x8AA8FF)
    static let sound = Color(hex: 0xFFC44D)
    static let sheet = Color(hex: 0x12161C)
    static let hairline = Color.white.opacity(0.14)
    static let glassTop = Color.white.opacity(0.12)
    static let glassBottom = Color.white.opacity(0.04)
}

/// Type scale. Minimum sizes were raised (caption 12 → 13, eyebrow 11 → 12) for legibility.
/// Sizes follow Dynamic Type; the ribbon's axis labels stay fixed so the lanes keep their geometry.
enum DFont {
    static var largeTitle: Font { .scaled(size: 36, weight: .bold) }
    static var sheetTitle: Font { .scaled(size: 28, weight: .bold) }
    static var cardTitle: Font { .scaled(size: 19, weight: .semibold) }
    static var body: Font { .scaled(size: 16) }
    static var bodyEmphasis: Font { .scaled(size: 16, weight: .semibold) }
    static var metric: Font { .scaled(size: 28) }
    static var metricUnit: Font { .scaled(size: 15) }
    static var label: Font { .scaled(size: 15, weight: .medium) }
    static var caption: Font { .scaled(size: 13) }
    static var eyebrow: Font { .scaled(size: 12, weight: .semibold, design: .monospaced) }
    static let axis = Font.system(size: 11, weight: .medium, design: .monospaced)
}

extension Font {
    /// The design-system size, scaled with the user's text size up to accessibility L.
    static func scaled(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: UIFontMetrics.default.scaledValue(for: size, compatibleWith: cappedTraits), weight: weight, design: design)
    }

    private static var cappedTraits: UITraitCollection {
        let current = UIApplication.shared.preferredContentSizeCategory
        let cap = UIContentSizeCategory.accessibilityLarge
        return UITraitCollection(preferredContentSizeCategory: current > cap ? cap : current)
    }
}

struct Eyebrow: View {
    let text: String
    var color: Color = Palette.textMuted

    init(_ text: String, color: Color = Palette.textMuted) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(DFont.eyebrow)
            .tracking(1.6)
            .foregroundStyle(color)
    }
}

struct GlassCard: ViewModifier {
    var tint: Color?
    var radius: CGFloat
    var padding: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: [Palette.glassTop, Palette.glassBottom], startPoint: .top, endPoint: .bottom))
                    if let tint {
                        shape.fill(RadialGradient(colors: [tint.opacity(0.20), .clear], center: .topTrailing, startRadius: 0, endRadius: 280))
                    }
                }
            }
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

extension View {
    func glassCard(tint: Color? = nil, radius: CGFloat = 22, padding: CGFloat = 16) -> some View {
        modifier(GlassCard(tint: tint, radius: radius, padding: padding))
    }
}

/// Dark base with soft lane-colored glows, as in the mockups.
struct AmbientBackground: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Palette.base
                glow(Palette.movement, x: w * 0.05, y: h * 0.05, size: w * 1.0, opacity: 0.20)
                glow(Palette.heart, x: w * 0.95, y: h * 0.28, size: w * 0.9, opacity: 0.15)
                glow(Palette.sleep, x: w * 0.15, y: h * 0.55, size: w * 0.9, opacity: 0.13)
                glow(Palette.sound, x: w * 0.9, y: h * 0.85, size: w * 0.8, opacity: 0.09)
            }
        }
        .ignoresSafeArea()
    }

    private func glow(_ color: Color, x: CGFloat, y: CGFloat, size: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(color.opacity(opacity))
            .frame(width: size, height: size)
            .blur(radius: size * 0.3)
            .position(x: x, y: y)
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(prominent ? .scaled(size: 17, weight: .semibold) : .scaled(size: 14, weight: .semibold))
            .foregroundStyle(prominent ? Color.black : Palette.textPrimary)
            .padding(.horizontal, prominent ? 24 : 14)
            .padding(.vertical, prominent ? 16 : 8)
            .frame(maxWidth: prominent ? .infinity : nil)
            .background {
                Capsule().fill(prominent ? AnyShapeStyle(Color(hex: 0xEDEFF2)) : AnyShapeStyle(Color.white.opacity(0.10)))
            }
            .overlay(Capsule().strokeBorder(prominent ? .clear : Palette.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct CircleIconButton: View {
    let systemImage: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.scaled(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? Palette.textPrimary : Palette.textMuted.opacity(0.5))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(enabled ? 0.08 : 0.03)))
                .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
        }
        .disabled(!enabled)
    }
}

struct LaneDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

/// Segmented control matching the glass "All / Inferred / Measured / Patterns" design.
struct GlassSegmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, label in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = value }
                } label: {
                    Text(label)
                        .font(.scaled(size: 14, weight: selection == value ? .semibold : .medium))
                        .foregroundStyle(selection == value ? Palette.textPrimary : Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selection == value {
                                Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

extension Text {
    /// Renders `**bold**` markdown in insight copy with bold runs in the primary color.
    static func markdown(_ string: String, base: Color = Palette.textSecondary) -> Text {
        var attributed = (try? AttributedString(markdown: string)) ?? AttributedString(string)
        attributed.foregroundColor = base
        for run in attributed.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            attributed[run.range].foregroundColor = Palette.textPrimary
        }
        return Text(attributed)
    }
}

#Preview("Theme") {
    @Previewable @State var window = 30

    PreviewStack {
        Eyebrow("Inferred · 14:10")
        Text("Glass card")
            .font(DFont.cardTitle)
            .foregroundStyle(Palette.textPrimary)
            .glassCard()
        Text("Tinted glass card")
            .font(DFont.cardTitle)
            .foregroundStyle(Palette.textPrimary)
            .glassCard(tint: Palette.heart)
        HStack(spacing: 12) {
            ForEach(Lane.allCases) { LaneDot(color: $0.color, size: 10) }
            Spacer()
            CircleIconButton(systemImage: "chevron.left") {}
            CircleIconButton(systemImage: "chevron.right", enabled: false) {}
            CircleIconButton(systemImage: "xmark") {}
        }
        GlassSegmented(options: [(14, "14 days"), (30, "30 days"), (90, "90 days")], selection: $window)
        Button("Continue to Health access") {}
            .buttonStyle(PillButtonStyle(prominent: true))
        Button("See why") {}
            .buttonStyle(PillButtonStyle())
    }
}
