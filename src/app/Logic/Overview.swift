import Foundation

// What the Overview and the menu bar panel show. Pure functions of the replies, so
// tests/swift can pin them; the SwiftUI views only lay them out.

// Whether AWDL is being blocked, for the panel and the Overview.
struct ProtectionInfo {
    var symbol = "exclamationmark.triangle.fill"
    var tone = Tone.orange
    var title = "Not protected"
    var detail = ""
    var guardOn = false
    var canSwitch = false
    var problem: String?  // what the last command or the guard itself failed at

    init(status st: DaemonStatus?) {
        guard let st else { return }
        guardOn = st.guardOn ?? false
        canSwitch = true
        problem = nonEmpty(st.commandError) ?? nonEmpty(st.error)
        if !guardOn {
            (symbol, tone, title) = ("shield.slash", .secondary, "Blocking is off")
            detail = "AirDrop, Sidecar and Universal Control work normally."
        } else if st.awdl == "up" {
            (symbol, tone, title) = ("exclamationmark.shield.fill", .orange, "AWDL is on")
            detail = "AWDLGuard will switch it off at its next check."
        } else {
            (symbol, tone, title) = ("checkmark.shield.fill", .green, "Protected")
            detail = st.awdl == "down" ? "AWDL is off, so it can't disturb your connection." : "This Mac isn't using AWDL."
        }
    }
}

// How steady the connection has been over the last 2 minutes, in words and numbers.
struct ConnectionInfo {
    static let enoughPings = 20  // fewer say nothing yet

    var title = "Measuring…"
    var tone = Tone.secondary
    var detail = "This takes a few seconds."
    var now: Styled
    var average: String, slowest: String, jitter: String
    var loss: Styled

    init(status st: DaemonStatus) {
        self.init(summary: st.summary, last: st.stats?.last, anyPing: !(st.samples ?? []).isEmpty)
    }

    init(summary s: LatencySummary?, last: Double?, anyPing: Bool = true) {
        now = (last ?? 0) < 0 && anyPing ? Styled("Lost", .red) : Styled(Fmt.ms(last))
        average = Fmt.ms(s?.avg)
        slowest = Fmt.ms(s?.p95)
        jitter = Fmt.ms(s?.jitter)
        loss = Fmt.loss(s?.loss, decimals: 0)

        guard let s, let n = s.n, n >= Self.enoughPings else { return }
        let lost = s.lost ?? 0, spikes = s.spikes ?? 0, change = s.jitter ?? 0
        if lost == n {
            (title, tone, detail) = ("No connection", .red, "No ping got an answer in the last 2 minutes.")
            return
        }
        // 0: steady, 1: mostly, 2: unstable. The worse of the two decides, and explains.
        let byCount = lost + spikes >= 5 ? 2 : lost + spikes >= 2 ? 1 : 0
        let byJitter = change >= 20 ? 2 : change >= 10 ? 1 : 0
        (title, tone) = [("Steady", .green), ("Mostly steady", .orange), ("Unstable", .red)][max(byCount, byJitter)]
        if byJitter > byCount {
            detail = String(format: "Your ping changes by about %.0f ms every second.", change)
        } else {
            let what = [lost > 0 ? Fmt.plural(lost, "lost ping") : nil, spikes > 0 ? Fmt.plural(spikes, "spike") : nil]
                .compactMap { $0 }.joined(separator: " and ")
            detail = (what.isEmpty ? "No lost pings or spikes" : what) + " in the last 2 minutes."
        }
    }
}

// How often macOS tried to turn AWDL back on.
struct BlockedInfo {
    var title: String
    var detail: String
    var short: String  // for the panel

    init(status st: DaemonStatus, now: Double) {
        let today = st.blocksToday ?? 0, total = st.blocks ?? 0
        let last = (st.lastBlock ?? 0) > 0 ? Fmt.ago(now - (st.lastBlock ?? 0)) : nil
        let times = today == 0 ? "Not today" : today == 1 ? "Once today" : "\(today) times today"
        title = times + (last.map { today == 1 ? ", \($0)" : ", last \($0)" } ?? "")
        detail = "\(total == 0 ? "None" : "\(total)") since AWDLGuard started \(Fmt.duration(Double(st.uptime ?? 0))) ago."
        short = "\(today)" + (last.map { " · last \($0)" } ?? "")
    }
}

// The games and streaming apps running now.
enum PlayingInfo {
    struct Row: Identifiable {
        var name: String
        var detail: String
        var id: String { name }
    }

    // STATUS knows first that a game started; GAMES, asked less often, has its numbers.
    static func rows(status: DaemonStatus?, games: GamesReply?, now: Double) -> [Row] {
        (status?.games ?? []).map { name in
            guard let s = games?.active?.first(where: { $0.name == name }), let start = s.start else {
                return Row(name: name, detail: "Just started")
            }
            let average = Fmt.ms(s.summary?.avg)
            let time = Fmt.duration(now - start)
            return Row(name: name, detail: average == "—" ? time : "\(time) · \(average) on average")
        }
    }
}

// What the numbers mean, shown when pointing at them.
enum Explain {
    static let now = "The latest ping, measured once a second."
    static let average = "The average ping over this period."
    static let median = "Half of the pings were faster than this, half slower."
    static let slowest = "5% of the pings were slower than this (the p95)."
    static let max = "The slowest ping over this period."
    static let jitter = "How much the ping changes from one second to the next."
    static let loss = "Pings that never got an answer."
    static let spikes = "Pings more than 30 ms slower than usual. AWDL causes them at regular intervals."
}
