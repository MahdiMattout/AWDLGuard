import Foundation

// Semantic colours; the UI maps them to system colours.
enum Tone: String {
    case label, secondary, tertiary, green, orange, red, accent
}

struct Styled: Equatable {
    var text: String
    var tone: Tone

    init(_ text: String, _ tone: Tone = .label) {
        self.text = text
        self.tone = tone
    }
}

enum Fmt {
    // "12 ms", "3.4 ms"; "—" when missing or negative.
    static func ms(_ v: Double?) -> String {
        guard let v, v >= 0 else { return "—" }
        return String(format: v < 10 ? "%.1f ms" : "%.0f ms", v)
    }

    // "38 ms less" / "4 ms more" / "no change" (positive = blocking helped).
    static func saved(_ ms: Double) -> String {
        if abs(ms) < 0.5 { return "no change" }
        return String(format: "%.0f ms %@", abs(ms), ms > 0 ? "less" : "more")
    }

    static func ago(_ secs: Double) -> String {
        if secs < 60 { return String(format: "%.0fs ago", Swift.max(secs, 0)) }
        if secs < 3600 { return String(format: "%.0fm ago", secs / 60) }
        if secs < 86400 { return String(format: "%.0fh ago", secs / 3600) }
        return String(format: "%.0fd ago", secs / 86400)
    }

    // "1h 05m", "4m 10s", "12s".
    static func duration(_ secs: Int64) -> String {
        let s = Swift.max(secs, 0)
        if s >= 3600 { return String(format: "%lldh %02lldm", s / 3600, (s / 60) % 60) }
        if s >= 60 { return String(format: "%lldm %02llds", s / 60, s % 60) }
        return String(format: "%llds", s)
    }

    private static let today: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let other: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    // "14:05" today, "Dec 19, 14:05" otherwise (in the user's locale).
    static func clock(_ epoch: Double) -> String {
        let d = Date(timeIntervalSince1970: epoch)
        return Calendar.current.isDateInToday(d) ? today.string(from: d) : other.string(from: d)
    }

    static func rate(_ bps: Double) -> String {
        if bps < 1 { return "—" }
        if bps < 1000 { return String(format: "%.0f B/s", bps) }
        if bps < 1000 * 1000 { return String(format: "%.1f KB/s", bps / 1000) }
        return String(format: "%.1f MB/s", bps / 1000 / 1000)
    }

    static func uptime(_ secs: Int64) -> String {
        String(format: "%lldh %02lldm %02llds", secs / 3600, (secs / 60) % 60, secs % 60)
    }

    // A count from the daemon; "—" if the reply left it out.
    static func count<T: BinaryInteger>(_ v: T?) -> String {
        v.map { String($0) } ?? "—"
    }
}
