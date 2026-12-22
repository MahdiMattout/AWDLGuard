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

struct PanelInfo {
    var pill = Styled("…", .secondary)
    var guardOn = false
    var guardEnabled = false
    var awdl = Styled("—")
    var blocks = "—"
    var uptime = "—"
    var now = "—", avg = "—", jitter = "—", max = "—"
    var loss = Styled("—")
    var error: String?

    init(status st: DaemonStatus?, now clock: Double) {
        guard let st else {
            pill = Styled("NOT RUNNING", .orange)
            return
        }
        let guardOn = st.guardOn ?? false
        self.guardOn = guardOn
        guardEnabled = true
        if !guardOn { pill = Styled("OFF", .secondary) }
        else if st.awdl == "up" { pill = Styled("AWDL ACTIVE", .orange) }
        else { pill = Styled("PROTECTED", .green) }

        switch st.awdl {
        case "up": awdl = Styled("Up", guardOn ? .orange : .label)
        case "down": awdl = Styled("Down", .green)
        default: awdl = Styled("Not present", .secondary)
        }

        let lastBlock = st.lastBlock ?? 0
        let count = st.blocks ?? 0
        blocks = lastBlock > 0 ? "\(count) · last \(Fmt.ago(clock - lastBlock))" : "\(count)"
        uptime = Fmt.uptime(st.uptime ?? 0)

        now = Fmt.ms(st.stats?.last ?? 0)
        avg = Fmt.ms(st.stats?.avg ?? 0)
        jitter = Fmt.ms(st.stats?.jitter ?? 0)
        max = Fmt.ms(st.stats?.max ?? 0)
        let l = st.stats?.loss ?? 0
        loss = Styled(Fmt.percent(l, decimals: 0), l > 0 ? .red : .label)

        error = nonEmpty(st.commandError) ?? nonEmpty(st.error)
    }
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

// MARK: - Overview tab

struct OverviewInfo {
    var shieldSymbol = "shield"
    var shieldTone = Tone.secondary
    var headline = Styled("—")
    var subline = ""
    var guardOn = false
    var guardEnabled = false
    var now = "—", avg = "—", p95 = "—", jitter = "—"
    var loss = Styled("—")
    var games = Styled("—")

    init(status st: DaemonStatus?) {
        guard let st else {
            shieldSymbol = "exclamationmark.triangle.fill"
            shieldTone = .orange
            headline = Styled("Not running", .orange)
            subline = "AWDLGuard's background service isn't responding. Click the menu bar icon to repair it."
            return
        }
        let guardOn = st.guardOn ?? false
        let up = st.awdl == "up"
        let today = st.blocksToday ?? 0
        let total = st.blocks ?? 0
        self.guardOn = guardOn
        guardEnabled = true

        if guardOn && !up {
            (shieldSymbol, shieldTone) = ("checkmark.shield.fill", .green)
            headline = Styled("Protected")
            subline = "AWDL is off. \(today) re-enable\(today == 1 ? "" : "s") blocked today, \(total) since AWDLGuard started \(Fmt.duration(st.uptime ?? 0)) ago."
        } else if guardOn {
            (shieldSymbol, shieldTone) = ("exclamationmark.shield.fill", .orange)
            headline = Styled("AWDL active", .orange)
            subline = nonEmpty(st.error) ?? "AWDL is on and will be switched off at the next check."
        } else {
            (shieldSymbol, shieldTone) = ("shield.slash", .secondary)
            headline = Styled("Guard off")
            subline = "AWDL is allowed. AirDrop, Sidecar and Universal Control work normally."
        }

        now = Fmt.ms(st.stats?.last)
        avg = Fmt.ms(st.summary?.avg)
        p95 = Fmt.ms(st.summary?.p95)
        jitter = Fmt.ms(st.summary?.jitter)
        let l = st.summary?.loss
        loss = Styled(Fmt.percent(l, decimals: 0), (l ?? 0) > 0 ? .red : .label)

        let names = st.games ?? []
        games = names.isEmpty ? Styled("Nothing detected right now.", .secondary) : Styled(names.joined(separator: "\n"))
    }
}

// MARK: - Latency tab

enum LatencyRange: Int, CaseIterable {
    case twoMinutes = 0, hour, day

    var label: String { ["2 minutes", "1 hour", "24 hours"][rawValue] }
    var span: Double { [120, 3600, 86400][rawValue] }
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
        let l = summary.map { $0.loss ?? 0 } ?? -1
        loss = Styled(Fmt.percent(l, decimals: 1), l > 0 ? .red : .label)
        spikes = summary.map { Fmt.count($0.spikes) } ?? "—"
        let target = status?.target ?? "an internet server"
        caption = "Pinging \(target) once a second. p95: 95% of probes were at least this fast. A spike is a probe more than 30 ms "
            + "above the median; AWDL's channel hopping typically shows up as regular spikes. The shaded band reaches the "
            + "p95 of each minute, red bars are lost probes and orange dots mark minutes with spikes."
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
        var pidText: String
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
                          kind: Styled(kind, kind == "Background" ? .secondary : .label), pidText: String(r.pid),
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
