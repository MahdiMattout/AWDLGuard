import Foundation

// Semantic colours; the UI maps them to system colours.
enum Tone: String {
    case label, secondary, green, orange, red
}

struct Styled: Equatable {
    var text: String
    var tone: Tone

    init(_ text: String, _ tone: Tone = .label) {
        self.text = text
        self.tone = tone
    }
}

// nil for a missing or an empty text.
func nonEmpty(_ s: String?) -> String? { (s ?? "").isEmpty ? nil : s }

enum Fmt {
    // "12 ms", "3.4 ms"; "—" when missing or negative.
    static func ms(_ v: Double?) -> String {
        guard let v, v >= 0 else { return "—" }
        // One decimal below 10 ms, unless it rounds up to "10.0" (9.96): then "10 ms" like 10 itself.
        let oneDecimal = String(format: "%.1f", v)
        return v < 10 && oneDecimal != "10.0" ? "\(oneDecimal) ms" : String(format: "%.0f ms", v)
    }

    // Whole seconds from 0 up; safe for any number (Int64() crashes on huge ones).
    private static func wholeSeconds(_ secs: Double) -> Int64 {
        secs.isFinite ? Int64(Swift.min(Swift.max(secs, 0), 1e15)) : 0
    }

    // Whole units, rounded down: 59.6 s is "59s ago", 90 s is "1m ago".
    static func ago(_ secs: Double) -> String {
        let s = wholeSeconds(secs)
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86400 { return "\(s / 3600)h ago" }
        return "\(s / 86400)d ago"
    }

    // "1h 05m", "4m 10s", "12s".
    static func duration(_ secs: Double) -> String {
        let s = wholeSeconds(secs)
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

    // "14:05" (in the user's locale).
    static func time(_ epoch: Double) -> String { today.string(from: Date(timeIntervalSince1970: epoch)) }

    // "14:05" today, "Dec 19, 14:05" otherwise (in the user's locale).
    static func clock(_ epoch: Double) -> String {
        let d = Date(timeIntervalSince1970: epoch)
        return Calendar.current.isDateInToday(d) ? time(epoch) : other.string(from: d)
    }

    // "2%" / "0.5%"; above zero but rounding to zero, "<1%" / "<0.1%", so a few lost
    // probes don't read as none. "—" when missing or negative.
    static func percent(_ v: Double?, decimals: Int) -> String {
        guard let v, v >= 0 else { return "—" }
        let text = String(format: "%.\(decimals)f", v)
        if v > 0 && Double(text) == 0 { return "<" + String(format: "%.\(decimals)f", pow(10, -Double(decimals))) + "%" }
        return text + "%"
    }

    // Lost pings, coloured by how much they hurt: a stray one in an hour isn't worth a colour.
    static func loss(_ v: Double?, decimals: Int) -> Styled {
        let share = v ?? 0
        return Styled(percent(v, decimals: decimals), share >= 2 ? .red : share >= 0.5 ? .orange : .label)
    }

    // "1 spike", "3 spikes".
    static func plural(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    static func rate(_ bps: Double) -> String {
        if bps < 1 { return "—" }
        // Switch units where the rounded value would reach 1000.
        if bps < 999.5 { return String(format: "%.0f B/s", bps) }
        if bps < 999_950 { return String(format: "%.1f KB/s", bps / 1000) }
        return String(format: "%.1f MB/s", bps / 1000 / 1000)
    }

    // A count from the daemon; "—" if the reply left it out.
    static func count<T: BinaryInteger>(_ v: T?) -> String {
        v.map { String($0) } ?? "—"
    }
}
