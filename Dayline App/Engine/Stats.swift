import Foundation

enum Stats {
    /// Linear-interpolated percentile, p in 0...1.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = min(max(p, 0), 1) * Double(sorted.count - 1)
        let lo = Int(rank.rounded(.down))
        let hi = Int(rank.rounded(.up))
        let t = rank - Double(lo)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * t
    }

    static func median(_ values: [Double]) -> Double? {
        percentile(values, 0.5)
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func standardDeviation(_ values: [Double]) -> Double? {
        guard values.count >= 2, let m = mean(values) else { return nil }
        let variance = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count - 1)
        return variance.squareRoot()
    }
}

enum Format {
    static func int(_ value: Double) -> String {
        value.rounded().formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
    }

    /// 20400 → "5h 40m"
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int((seconds / 60).rounded())
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(String(format: "%02d", m))m"
    }

    static func hoursShort(_ hours: Double) -> String {
        "\(Int(hours.rounded()))H"
    }

    /// Minutes relative to midnight → "00:30" / "23:50"
    static func clock(minutes: Double) -> String {
        var m = Int(minutes.rounded())
        m = ((m % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// Minutes relative to midnight → "12:30 AM"
    static func clock12(minutes: Double) -> String {
        var m = Int(minutes.rounded())
        m = ((m % 1440) + 1440) % 1440
        let h = m / 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return String(format: "%d:%02d %@", h12, m % 60, h < 12 ? "AM" : "PM")
    }

    static func clock(_ date: Date) -> String {
        hm.string(from: date)
    }

    static func time12(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func dayHeader(_ date: Date) -> String {
        dayHeaderFormatter.string(from: date).uppercased()
    }

    static func weekday(_ date: Date) -> String {
        weekdayFormatter.string(from: date).uppercased()
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date).uppercased()
    }

    private static let hm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE · MMM d"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()
}
