import SwiftUI

/// 24-hour timeline with four lanes (movement, heart, sound, sleep) on one time axis.
struct DayRibbon: View {
    let record: DayRecord
    /// Present only when the day is today; nothing is drawn after it.
    let now: Date?
    let markers: [Insight]
    let enabledLanes: Set<Lane>
    /// The moment the user tapped on the timeline, if any.
    @Binding var selectedTime: Date?
    let onSelect: (Insight) -> Void
    let onLaneTap: (Lane) -> Void

    private let lanes: [Lane] = [.movement, .heart, .sound, .sleep]
    private let plotHeight: CGFloat = 700
    private let laneWidth: CGFloat = 34
    private let laneGap: CGFloat = 12
    private let axisWidth: CGFloat = 32
    private let inset: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selectedTime {
                RibbonReadout(snapshot: record.snapshot(at: selectedTime), enabledLanes: enabledLanes) {
                    withAnimation(.snappy(duration: 0.2)) { self.selectedTime = nil }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                Text("Tap the timeline to see a moment. Tap a lane name for its whole day.")
                    .font(DFont.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: laneGap) {
                ForEach(lanes) { lane in
                    let on = enabledLanes.contains(lane)
                    Button { onLaneTap(lane) } label: {
                        Text(lane.code)
                            .font(DFont.axis)
                            .foregroundStyle(on ? lane.color : Palette.textMuted)
                            .frame(width: laneWidth, height: 26)
                            .background(Capsule().fill(lane.color.opacity(on ? 0.14 : 0)))
                            .overlay(Capsule().strokeBorder(lane.color.opacity(on ? 0.45 : 0), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(!on)
                    .accessibilityLabel("\(lane.title) lane")
                    .accessibilityHint(on ? "Shows the whole day for \(lane.title.lowercased())" : "This source is off")
                }
            }
            .padding(.leading, axisWidth)

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        drawGrid(ctx, size)
                        for (i, lane) in lanes.enumerated() {
                            drawLane(lane, index: i, ctx)
                        }
                        drawNow(ctx, size)
                        drawSelection(ctx, size)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in select(atY: location.y) }
                    .accessibilityElement()
                    .accessibilityLabel("Timeline")
                    .accessibilityValue(selectedTime.map { RibbonReadout.describe(record.snapshot(at: $0), enabledLanes: enabledLanes) } ?? "No moment selected")
                    .accessibilityHint("Swipe up or down to move through the day in 15-minute steps")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: step(by: 15)
                        case .decrement: step(by: -15)
                        @unknown default: break
                        }
                    }

                    ForEach(markers) { insight in
                        if let interval = insight.marker {
                            let x0 = laneX(lanes.count) - laneGap / 2
                            let w = max(96, width - x0)
                            Button { onSelect(insight) } label: {
                                RibbonMarker(title: insight.sheetTitle, interval: interval, color: insight.lane.color)
                                    .frame(width: w, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .position(x: x0 + w / 2, y: y(interval.start) + 18)
                            .accessibilityLabel("\(insight.sheetTitle) at \(Format.time12(interval.start)). Opens evidence.")
                        }
                    }
                }
            }
            .frame(height: plotHeight + inset * 2)
        }
        .glassCard(radius: 26, padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Geometry

    private func laneX(_ index: Int) -> CGFloat {
        axisWidth + CGFloat(index) * (laneWidth + laneGap)
    }

    private func y(_ date: Date) -> CGFloat {
        let fraction = date.timeIntervalSince(record.day) / 86_400
        return inset + CGFloat(min(max(fraction, 0), 1)) * plotHeight
    }

    private var latest: Date {
        min(now ?? record.interval.end, record.interval.end.addingTimeInterval(-60))
    }

    private func date(atY yy: CGFloat) -> Date {
        let fraction = min(max((yy - inset) / plotHeight, 0), 1)
        let raw = record.day.addingTimeInterval(Double(fraction) * 86_400)
        let minute = (raw.timeIntervalSince1970 / 60).rounded() * 60
        return min(max(Date(timeIntervalSince1970: minute), record.day), latest)
    }

    private func select(atY yy: CGFloat) {
        withAnimation(.snappy(duration: 0.2)) {
            if let current = selectedTime, abs(y(current) - yy) < 10 {
                selectedTime = nil
            } else {
                selectedTime = date(atY: yy)
            }
        }
    }

    private func step(by minutes: Double) {
        let start = selectedTime ?? now ?? record.day.addingTimeInterval(12 * 3600)
        let next = start.addingTimeInterval(minutes * 60)
        selectedTime = min(max(next, record.day), latest)
    }

    private func visible(_ interval: DateInterval) -> DateInterval? {
        let end = min(record.interval.end, now ?? record.interval.end)
        guard end > record.day else { return nil }
        return interval.intersection(with: DateInterval(start: record.day, end: end))
    }

    // MARK: Drawing

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        for hour in stride(from: 0, through: 24, by: 3) {
            let yy = inset + CGFloat(hour) / 24 * plotHeight
            var line = Path()
            line.move(to: CGPoint(x: axisWidth - 4, y: yy))
            line.addLine(to: CGPoint(x: size.width, y: yy))
            ctx.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1)
            ctx.draw(
                Text(String(format: "%02d", hour)).font(DFont.axis).foregroundStyle(Palette.textMuted),
                at: CGPoint(x: 12, y: yy), anchor: .center
            )
        }
        for i in lanes.indices {
            let rect = CGRect(x: laneX(i), y: inset - 4, width: laneWidth, height: plotHeight + 8)
            let track = Path(roundedRect: rect, cornerRadius: laneWidth / 2)
            ctx.fill(track, with: .color(.white.opacity(0.045)))
            ctx.stroke(track, with: .color(.white.opacity(0.08)), lineWidth: 1)
        }
    }

    private func drawLane(_ lane: Lane, index: Int, _ ctx: GraphicsContext) {
        let x = laneX(index)
        guard enabledLanes.contains(lane) else {
            ctx.draw(
                Text("OFF").font(DFont.axis).foregroundStyle(Palette.textMuted),
                at: CGPoint(x: x + laneWidth / 2, y: inset + plotHeight / 2), anchor: .center
            )
            return
        }

        switch lane {
        case .movement:
            for seg in record.motion where seg.kind != .stationary && seg.kind != .unknown {
                guard let iv = visible(seg.interval) else { continue }
                let opacity: Double = switch seg.kind {
                case .running: 1
                case .cycling: 0.9
                case .walking: 0.7
                default: 0.3
                }
                let color = seg.kind == .automotive ? Color.white : lane.color
                let rect = CGRect(x: x + 6, y: y(iv.start), width: laneWidth - 12, height: max(4, y(iv.end) - y(iv.start)))
                ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color.opacity(opacity)))
            }
            for workout in record.workouts {
                guard let iv = visible(workout.interval) else { continue }
                let rect = CGRect(x: x + 2, y: y(iv.start) - 2, width: laneWidth - 4, height: max(8, y(iv.end) - y(iv.start) + 4))
                ctx.stroke(Path(roundedRect: rect, cornerRadius: 7), with: .color(lane.color), lineWidth: 1.5)
            }

        case .heart:
            let highlighted = markers.compactMap(\.marker)
            for sample in record.hr {
                if let now, sample.date > now { continue }
                let offset = CGFloat(min(max((sample.bpm - 70) / 60, -1), 1)) * (laneWidth / 2 - 5)
                let hot = highlighted.contains { $0.contains(sample.date) }
                let r: CGFloat = hot ? 2.6 : 1.5
                let center = CGPoint(x: x + laneWidth / 2 + offset, y: y(sample.date))
                ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                         with: .color(lane.color.opacity(hot ? 1 : 0.8)))
            }

        case .sound:
            for sample in record.sound {
                guard let iv = visible(sample.interval) else { continue }
                let level = min(max((sample.dBA - 40) / 50, 0.12), 1)
                let w = CGFloat(level) * (laneWidth - 10)
                let mid = y(iv.start) + (y(iv.end) - y(iv.start)) / 2
                let rect = CGRect(x: x + (laneWidth - w) / 2, y: mid - 1.5, width: w, height: 3)
                let opacity = sample.dBA >= InsightEngine.loudThreshold ? 1 : 0.25 + 0.5 * level
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(lane.color.opacity(opacity)))
            }

        case .sleep:
            for seg in record.sleep {
                guard let iv = visible(seg.interval) else { continue }
                let opacity: Double = switch seg.stage {
                case .deep: 1
                case .rem: 0.7
                case .core, .unspecified: 0.42
                case .awake: 0.12
                }
                let rect = CGRect(x: x + 5, y: y(iv.start), width: laneWidth - 10, height: max(3, y(iv.end) - y(iv.start) - 1))
                ctx.fill(Path(roundedRect: rect, cornerRadius: 7), with: .color(lane.color.opacity(opacity)))
            }
        }
    }

    private func drawNow(_ ctx: GraphicsContext, _ size: CGSize) {
        guard let now else { return }
        let yy = y(now)
        var glow = Path()
        glow.move(to: CGPoint(x: axisWidth - 2, y: yy))
        glow.addLine(to: CGPoint(x: size.width, y: yy))
        ctx.stroke(glow, with: .color(.white.opacity(0.18)), lineWidth: 6)
        ctx.stroke(glow, with: .color(.white), lineWidth: 2)
        ctx.draw(
            Text("NOW").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Palette.textPrimary),
            at: CGPoint(x: 13, y: yy), anchor: .center
        )
    }

    private func drawSelection(_ ctx: GraphicsContext, _ size: CGSize) {
        guard let selectedTime else { return }
        let yy = y(selectedTime)
        var line = Path()
        line.move(to: CGPoint(x: axisWidth - 2, y: yy))
        line.addLine(to: CGPoint(x: laneX(lanes.count) - laneGap / 2, y: yy))
        ctx.stroke(line, with: .color(Palette.sound.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        let dot = CGRect(x: axisWidth - 7, y: yy - 4, width: 8, height: 8)
        ctx.fill(Path(ellipseIn: dot), with: .color(Palette.sound))
    }

    private var accessibilitySummary: String {
        var parts = ["Day ribbon"]
        if let now { parts.append("up to \(Format.time12(now))") }
        parts.append("\(record.hr.count) heart-rate readings")
        let moving = record.motion.filter { $0.kind == .walking || $0.kind.isExercise }.reduce(0) { $0 + $1.interval.duration }
        parts.append("\(Format.duration(moving)) on the move")
        if !markers.isEmpty { parts.append("\(markers.count) observations marked") }
        return parts.joined(separator: ", ")
    }
}

struct RibbonMarker: View {
    let title: String
    let interval: DateInterval
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "diamond.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.top, 3)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(Format.clock(interval.start)) · \(Format.int(interval.duration / 60)) MIN")
                .font(DFont.axis)
                .foregroundStyle(Palette.textSecondary)
                .padding(.leading, 15)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.sheet.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.6), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// What every lane recorded at the tapped moment.
struct RibbonReadout: View {
    let snapshot: MomentSnapshot
    let enabledLanes: Set<Lane>
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("At \(Format.time12(snapshot.date))", color: Palette.sound)
                Spacer()
                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.scaled(size: 12, weight: .bold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear selected moment")
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                ForEach(Lane.allCases) { lane in
                    cell(lane)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.sound.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.describe(snapshot, enabledLanes: enabledLanes))
    }

    private func cell(_ lane: Lane) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            LaneDot(color: enabledLanes.contains(lane) ? lane.color : Palette.textMuted, size: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(lane.title).font(DFont.caption).foregroundStyle(Palette.textSecondary)
                Text(Self.value(lane, snapshot, enabledLanes: enabledLanes))
                    .font(.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    static func value(_ lane: Lane, _ s: MomentSnapshot, enabledLanes: Set<Lane>) -> String {
        guard enabledLanes.contains(lane) else { return "Off" }
        switch lane {
        case .movement:
            if let workout = s.workout { return workout }
            return s.motion?.label ?? "No data"
        case .heart:
            guard let hr = s.heartRate else { return "No reading" }
            let gap = abs(hr.date.timeIntervalSince(s.date))
            return gap > 120 ? "\(Format.int(hr.bpm)) bpm at \(Format.clock(hr.date))" : "\(Format.int(hr.bpm)) bpm"
        case .sound:
            var parts: [String] = []
            if let level = s.sound { parts.append("\(Format.int(level)) dBA") }
            if let phones = s.headphones { parts.append("\(Format.int(phones)) dBA headphones") }
            return parts.isEmpty ? "No reading" : parts.joined(separator: ", ")
        case .sleep:
            if let stage = s.sleep { return stage == .awake ? "Awake in bed" : stage.label }
            return s.isEmpty ? "No data" : "Awake"
        }
    }

    static func describe(_ s: MomentSnapshot, enabledLanes: Set<Lane>) -> String {
        let lanes = Lane.allCases.map { "\($0.title): \(value($0, s, enabledLanes: enabledLanes))" }
        return "At \(Format.time12(s.date)). " + lanes.joined(separator: ". ")
    }
}

#Preview("Day ribbon") {
    @Previewable @State var selectedTime: Date? = nil

    SamplePreview { model in
        PreviewStack {
            if let record = model.selectedRecord {
                DayRibbon(record: record,
                          now: model.now,
                          markers: model.insightsForSelectedDay,
                          enabledLanes: model.enabledLanes,
                          selectedTime: $selectedTime,
                          onSelect: { _ in },
                          onLaneTap: { _ in })
            }
        }
    }
}

#Preview("Marker & readout") {
    SamplePreview { model in
        PreviewStack {
            RibbonMarker(title: "Unexplained activation",
                         interval: DateInterval(start: model.now.addingTimeInterval(-3600), duration: 480),
                         color: Palette.heart)
            if let record = model.selectedRecord {
                RibbonReadout(snapshot: record.snapshot(at: model.now.addingTimeInterval(-3600)),
                              enabledLanes: model.enabledLanes) {}
            }
        }
    }
}
