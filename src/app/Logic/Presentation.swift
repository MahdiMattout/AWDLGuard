import Foundation

// What each screen shows for the daemon's replies. Pure functions of the
// replies, so tests/swift can pin them; the SwiftUI views only lay them out.
// `status == nil` means the helper (daemon) could not be reached.

private func nonEmpty(_ s: String?) -> String? { (s ?? "").isEmpty ? nil : s }

// MARK: - Menu bar

struct StatusItemInfo {
    var symbol: String
    var title: String

    init(status st: DaemonStatus?) {
        guard let st else {
            symbol = "exclamationmark.triangle"
            title = ""
            return
        }
        let guardOn = st.guardOn ?? false
        symbol = guardOn && st.awdl != "up" ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right"
        let last = st.stats?.last ?? 0
        if last >= 0 { title = String(format: " %.0f ms", last) }
        else { title = (st.samples?.count ?? 0) > 0 ? " lost" : "" }
    }
}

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
        detail = "\(total == 0 ? "None" : "\(total)") since AWDLGuard started \(Fmt.duration(st.uptime ?? 0)) ago."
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
            let time = Fmt.duration(Int64(now - start))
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

// The notice shown while the background service (the helper) isn't in order. The
// package installs it together with the app, so users only ever see "repair".
struct HelperBanner: Equatable {
    var text: String
    var button: String?

    // nil when the helper is installed and current.
    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperBanner? {
        if state == .ready { return nil }
        if fromDiskImage {
            return HelperBanner(text: "Install AWDLGuard with its installer package, then open it from Applications.")
        }
        let text: String
        switch state {
        case .notInstalled, .ready:
            text = "AWDLGuard isn't fully installed, so AWDL isn't being blocked."
        case .notRunning:
            text = "AWDLGuard's background service has stopped, so AWDL isn't being blocked."
        case .outdated:
            text = "AWDLGuard didn't finish updating: its background service is version "
                + "\(daemonVersion.isEmpty ? "0.1" : daemonVersion), the app is \(appVersion)."
        }
        return HelperBanner(text: text, button: "Repair…")
    }
}

// The same notice as an alert, shown once at launch (nil when all is well).
// Without a `button` the alert only has OK.
struct HelperPrompt: Equatable {
    var title: String
    var text: String
    var button: String?

    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperPrompt? {
        guard let banner = HelperBanner.make(state: state, daemonVersion: daemonVersion, appVersion: appVersion,
                                             fromDiskImage: fromDiskImage) else { return nil }
        if banner.button == nil { return HelperPrompt(title: "Install AWDLGuard first", text: banner.text) }
        return HelperPrompt(title: "Repair AWDLGuard?",
                            text: banner.text + " Repairing it needs your administrator password.", button: "Repair")
    }
}

// A running copy of AWDLGuard. Opened twice, only the copy started first stays.
struct RunningCopy: Equatable {
    var pid: Int32
    var launched: Date?  // nil if it wasn't started by Finder, Spotlight, `open`…

    // The copy that was here before this one, or nil if this one stays.
    func older(among others: [RunningCopy]) -> RunningCopy? {
        others.filter { $0.isOlder(than: self) }.min { $0.isOlder(than: $1) }
    }

    private func isOlder(than other: RunningCopy) -> Bool {
        if let a = launched, let b = other.launched, a != b { return a < b }
        return pid < other.pid
    }
}

// MARK: - Latency tab

enum LatencyRange: Int, CaseIterable {
    case twoMinutes = 0, hour, day

    var label: String { ["2 minutes", "1 hour", "24 hours"][rawValue] }
    var span: Double { [120, 3600, 86400][rawValue] }
    var timeStep: Double { [60, 900, 14400][rawValue] }  // between the chart's time labels
}

struct LatencyInfo {
    var title: String
    var avg: String, p50: String, p95: String, max: String, jitter: String
    var loss: Styled
    var spikes: String
    var caption: String

    init(range: LatencyRange, status: DaemonStatus?, history: HistoryReply?) {
        let summary: LatencySummary?
        switch range {
        case .twoMinutes:
            title = "Last 2 minutes"
            summary = status?.summary
        case .hour:
            title = "Last hour, per minute"
            summary = history?.lastHour
        case .day:
            title = "Last 24 hours, per minute"
            summary = history?.lastDay
        }
        avg = Fmt.ms(summary?.avg)
        p50 = Fmt.ms(summary?.p50)
        p95 = Fmt.ms(summary?.p95)
        max = Fmt.ms(summary?.max)
        jitter = Fmt.ms(summary?.jitter)
        loss = Fmt.loss(summary.map { $0.loss ?? 0 }, decimals: 1)
        spikes = summary.map { Fmt.count($0.spikes) } ?? "—"
        let target = status?.target ?? "an internet server"
        caption = "Your ping to \(target), measured once a second. AWDL typically shows up as spikes at regular intervals."
    }
}

// MARK: - Apps tab

// What the system knows about a process in a nettop sample.
struct ProcessLookup {
    var fullName: String?    // proc_name; nettop cuts names at 15 characters
    var appName: String?     // NSRunningApplication's localized name
    var isRegularApp: Bool   // has a Dock icon
    var gameKind: String?    // from the core's list of known games
}

enum AppsInfo {
    struct GameRow: Identifiable {
        var id: Int
        var active: Bool
        var name: String
        var kind: String
        var start: Styled
        var duration: String
        var avg: String
        var p95: String
        var spikes: String
        var blocks: String
    }

    struct NetRow: Identifiable {
        var id: Int
        var pid: Int32
        var process: String
        var app: String
        var kind: Styled
        var down: String
        var up: String
    }

    static let features: [(symbol: String, name: String)] = [
        ("dot.radiowaves.left.and.right", "AirDrop"), ("airplayvideo", "AirPlay to Mac"), ("ipad.landscape", "Sidecar"),
        ("keyboard", "Universal Control"), ("web.camera", "Continuity Camera"), ("iphone", "iPhone Mirroring"),
    ]

    static let gamesEmptyText = "No games or streaming apps seen yet. GeForce NOW, League of Legends, TFT, Steam, Roblox, "
        + "Moonlight, Parsec and others are detected automatically."

    static func kindTitle(_ kind: String?) -> String {
        switch kind {
        case "streaming": return "Streaming"
        case "launcher": return "Launcher"
        default: return "Game"
        }
    }

    // Whether the Apple features that need AWDL can work right now.
    static func features(status: DaemonStatus?) -> Styled {
        switch status?.awdl {
        case "down": return Styled("Paused while AWDL is blocked · switch Block AWDL off when you need them", .orange)
        case "up": return Styled("Available right now", .green)
        default: return Styled("", .secondary)
        }
    }

    // Running sessions first, then finished ones, newest first.
    static func gameRows(_ games: GamesReply?, now: Double) -> [GameRow] {
        let all = (games?.active ?? []).map { ($0, true) } + (games?.sessions ?? []).reversed().map { ($0, false) }
        return all.enumerated().map { i, item in
            let (s, active) = item
            let start = s.start ?? 0
            let end = active ? now : (s.end ?? 0)
            return GameRow(id: i, active: active, name: s.name ?? "?", kind: kindTitle(s.kind ?? "game"),
                           start: active ? Styled("\(Fmt.clock(start)) · playing", .green) : Styled(Fmt.clock(start)),
                           duration: Fmt.duration(Int64(end - start)), avg: Fmt.ms(s.summary?.avg),
                           p95: Fmt.ms(s.summary?.p95), spikes: s.summary?.spikes.map(String.init) ?? "—",
                           blocks: String(s.blocks ?? 0))
        }
    }

    // rows == nil means nettop failed.
    static func netRows(_ rows: [NetUsageRow]?, lookup: (Int32, String) -> ProcessLookup) -> (emptyText: String, rows: [NetRow]) {
        guard let rows else { return ("Couldn't read network usage (nettop failed).", []) }
        let out = rows.enumerated().map { i, r -> NetRow in
            let info = lookup(r.pid, r.process)
            let process = info.fullName ?? r.process
            let kind = info.gameKind.map(kindTitle) ?? (info.isRegularApp ? "App" : "Background")
            return NetRow(id: i, pid: r.pid, process: process, app: info.appName ?? process,
                          kind: Styled(kind, kind == "Background" ? .secondary : .label),
                          down: Fmt.rate(r.in), up: Fmt.rate(r.out))
        }
        return ("No network traffic right now.", out)
    }
}

// MARK: - Activity tab

struct ActivityInfo {
    struct Row: Identifiable {
        var id: Int
        var time: String
        var what: String
    }

    var today = "—", total = "—", last = "—"
    var rows: [Row] = []

    static func describe(_ reason: String) -> String {
        switch reason {
        case "interface event": return "Something turned AWDL on; switched it off right away"
        case "periodic check": return "Found AWDL on during the 2-second check; switched it off"
        case "startup": return "AWDL was on when AWDLGuard started; switched it off"
        case "guard enabled": return "Block AWDL was switched on"
        default: return reason
        }
    }

    init(events: EventsReply?, now: Double) {
        guard let events else { return }
        today = Fmt.count(events.today)
        total = Fmt.count(events.total)
        let list = events.events ?? []
        last = list.last.map { Fmt.ago(now - $0.t) } ?? "Never"
        rows = list.enumerated().reversed().map { i, e in Row(id: i, time: Fmt.clock(e.t), what: Self.describe(e.reason ?? "")) }
    }
}

// MARK: - Errors that must outlive the next poll

// A command's error (say, a bad target) comes back once, in that command's reply;
// the once-a-second STATUS has none. Open at login errors come from the app itself.
// Each stays until the next try, instead of vanishing at the next STATUS.
struct Notices {
    private(set) var command: String?
    private(set) var app: String?

    // A command's reply (nil: no reply). Replaces the previous command's error.
    mutating func replied(to reply: DaemonStatus?) { command = nonEmpty(reply?.commandError) }

    // Result of turning Open at login on or off.
    mutating func loginChanged(error: String?) { app = error }

    // A STATUS as the screens should see it: with the last command's error.
    func applied(to status: DaemonStatus?) -> DaemonStatus? {
        guard var st = status else { return nil }
        st.commandError = command
        return st
    }
}
