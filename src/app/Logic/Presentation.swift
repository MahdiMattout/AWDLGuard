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
    var target = ""

    init(status st: DaemonStatus?, now clock: Double) {
        guard let st else {
            pill = Styled("HELPER OFFLINE", .orange)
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
        target = st.target ?? ""
    }
}

struct HelperBanner: Equatable {
    var text: String
    var button: String?

    // nil when the helper is installed and current.
    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperBanner? {
        if fromDiskImage && state != .ready {
            return HelperBanner(text: "Drag AWDLGuard into your Applications folder, then open it from there to install the helper.")
        }
        switch state {
        case .notInstalled:
            return HelperBanner(text: "The AWDLGuard helper isn't installed. It runs in the background as root and keeps AWDL turned off.",
                                button: "Install Helper…")
        case .notRunning:
            return HelperBanner(text: "The helper is installed but not running.", button: "Restart Helper…")
        case .outdated:
            let v = daemonVersion.isEmpty ? "0.1" : daemonVersion
            return HelperBanner(text: "The helper (\(v)) doesn't match this app (\(appVersion)).", button: "Update Helper…")
        case .ready:
            return nil
        }
    }
}

// The alert shown once at launch when the helper isn't ready (nil when it is).
// `button` installs, restarts or updates the helper; without one the alert only has OK.
struct HelperPrompt: Equatable {
    var title: String
    var text: String
    var button: String?

    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperPrompt? {
        if state == .ready { return nil }
        if fromDiskImage {
            return HelperPrompt(title: "Move AWDLGuard to Applications",
                                text: "Drag AWDLGuard from the disk image into your Applications folder, then open it "
                                    + "from there. It will offer to install its helper.")
        }
        switch state {
        case .outdated:
            let v = daemonVersion.isEmpty ? "0.1" : daemonVersion
            return HelperPrompt(title: "Update the AWDLGuard helper?",
                                text: "The background helper (\(v)) doesn't match this version of the app "
                                    + "(\(appVersion)). Updating needs your administrator password.",
                                button: "Update Helper")
        case .notRunning:
            return HelperPrompt(title: "Restart the AWDLGuard helper?",
                                text: "The AWDLGuard helper is installed but not running, so AWDL isn't being kept off. "
                                    + "Restarting it needs your administrator password.",
                                button: "Restart Helper")
        case .notInstalled, .ready:
            return HelperPrompt(title: "Install the AWDLGuard helper?",
                                text: "AWDLGuard needs a small background helper that runs as root to keep AWDL "
                                    + "(awdl0) turned off. Installing it needs your administrator password.\n\n"
                                    + "While the helper runs, AirDrop, AirPlay to Mac, Sidecar and Universal Control "
                                    + "are unavailable. You can switch the guard off at any time.",
                                button: "Install Helper")
        }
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
            headline = Styled("Helper offline", .orange)
            subline = "The background helper isn't responding. Use the menu bar icon to install or update it."
            return
        }
        let guardOn = st.guardOn ?? false
        let up = st.awdl == "up"
        let phase = st.abtest?.phase ?? "idle"
        let today = st.blocksToday ?? 0
        let total = st.blocks ?? 0
        self.guardOn = guardOn
        guardEnabled = true

        if phase != "idle" {
            (shieldSymbol, shieldTone) = ("stopwatch.fill", .accent)
            headline = Styled("Measuring")
            // The helper reports what's left of the whole test; the allowed phase ends one phase length earlier.
            let remaining = Int64(st.abtest?.remaining ?? 0)
            let phaseLeft = phase == "allow" ? max(0, remaining - Int64(st.abtest?.seconds ?? 0)) : remaining
            subline = "A/B test running: AWDL is \(phase == "allow" ? "allowed" : "blocked") for this phase, \(Fmt.duration(phaseLeft)) left."
        } else if guardOn && !up {
            (shieldSymbol, shieldTone) = ("checkmark.shield.fill", .green)
            headline = Styled("Protected")
            subline = "AWDL is off. \(today) re-enable\(today == 1 ? "" : "s") blocked today, \(total) since the helper started \(Fmt.duration(st.uptime ?? 0)) ago."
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

// The Overview's "Ping saved" card: the latest A/B result's p95 difference.
struct SavedSummary {
    var value: Styled
    var detail: String

    init(results: [ABResult]?) {
        guard let r = results?.last else {
            value = Styled("—", .secondary)
            detail = "Not measured yet. Run an A/B test while your game or stream is open."
            return
        }
        let saved = (r.allow?.p95 ?? 0) - (r.block?.p95 ?? 0)
        value = saved >= 0.5 ? Styled(String(format: "%.0f ms", saved), .green) : Styled("~0 ms", .secondary)
        detail = "p95 \(Fmt.ms(r.allow?.p95)) → \(Fmt.ms(r.block?.p95)) · spikes \(Fmt.count(r.allow?.spikes)) → "
            + "\(Fmt.count(r.block?.spikes)) · \(Fmt.clock(r.t ?? 0))"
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
        let target = status?.target ?? "your ping target"
        caption = "Pinging \(target) once a second. p95: 95% of probes were at least this fast. A spike is a probe more than 30 ms "
            + "above the median; AWDL's channel hopping typically shows up as regular spikes. The shaded band reaches the "
            + "p95 of each minute, red bars are lost probes and orange dots mark minutes with spikes."
    }
}

// MARK: - Ping Saved tab

struct PingSavedControls {
    var runHidden: Bool
    var runEnabled: Bool
    var cancelHidden: Bool
    var lengthEnabled: Bool
    var progressHidden: Bool
    var progress: Double
    var phase: String

    // Points at the helper notice the dashboard shows above the tabs.
    static let helperTooOld = "This helper is too old for A/B tests: see the notice above to update it."

    init(status: DaemonStatus?) {
        let online = status != nil
        // Helpers older than 0.2 can't run A/B tests; their STATUS has no "abtest".
        let canTest = status?.abtest != nil
        let phaseName = status?.abtest?.phase ?? "idle"
        let running = phaseName != "idle"
        runHidden = running
        runEnabled = online && canTest
        cancelHidden = !running
        lengthEnabled = online && canTest && !running
        progressHidden = !running
        progress = 0
        if running {
            let total = 2.0 * (status?.abtest?.seconds ?? 0)
            let left = status?.abtest?.remaining ?? 0
            progress = total > 0 ? (total - left) / total : 0
            phase = "\(phaseName == "allow" ? "Phase 1 of 2: AWDL allowed" : "Phase 2 of 2: AWDL blocked") · \(Fmt.duration(Int64(left))) left"
        } else {
            phase = online ? "" : "Helper offline"
        }
        if let err = nonEmpty(status?.commandError) { phase = err }
        // Instead of the old helper's "unknown command", say what to do.
        if online && !canTest { phase = Self.helperTooOld }
    }
}

// Spots the end of an A/B test in successive STATUS replies, so the app fetches
// its result whether or not the dashboard was on screen at that moment.
struct TestEndWatcher {
    private var last: String?

    // True once per test: for the first idle status after one showing a test running.
    mutating func ended(phase: String?) -> Bool {
        defer { last = phase }
        return (last ?? "idle") != "idle" && phase == "idle"
    }
}

struct PingSavedResults {
    struct Metric {
        enum Kind { case ms, percent, count }
        var title: String
        var kind: Kind
        var value: (LatencySummary) -> Double?
    }

    struct MetricRow {
        var title: String
        var allowed: String
        var blocked: String
        var saved: Styled
    }

    struct HistoryRow: Identifiable {
        var id: Int
        var when: String
        var length: String
        var allowedP95: String
        var blockedP95: String
        var saved: Styled
        var spikes: String
    }

    static let metricList: [Metric] = [
        Metric(title: "Average", kind: .ms) { $0.avg },
        Metric(title: "Median", kind: .ms) { $0.p50 },
        Metric(title: "p95", kind: .ms) { $0.p95 },
        Metric(title: "Max", kind: .ms) { $0.max },
        Metric(title: "Jitter", kind: .ms) { $0.jitter },
        Metric(title: "Packet loss", kind: .percent) { $0.loss },
        Metric(title: "Spikes", kind: .count) { $0.spikes.map(Double.init) },
    ]

    var metrics: [MetricRow]
    var headline: String
    var rows: [HistoryRow]

    private static func value(_ m: Metric, _ s: LatencySummary?) -> String {
        guard let s, let v = m.value(s) else { return "—" }
        switch m.kind {
        case .ms: return Fmt.ms(v)
        case .percent: return Fmt.percent(v, decimals: 1)
        case .count: return String(Int(v))
        }
    }

    // allowed - blocked: positive means blocking AWDL helped.
    private static func saved(_ m: Metric, _ a: LatencySummary?, _ b: LatencySummary?) -> Styled {
        guard let x = a.flatMap(m.value), let y = b.flatMap(m.value), m.kind == .count || (x >= 0 && y >= 0) else {
            return Styled("—", .secondary)
        }
        let d = x - y
        let noise = m.kind == .percent ? 0.05 : 0.5
        let tone: Tone = d >= noise ? .green : d <= -noise ? .orange : .secondary  // as Fmt.saved rounds: 0.5 ms is "1 ms less"
        switch m.kind {
        case .ms:
            return Styled(Fmt.saved(d), tone)
        case .percent:
            return Styled(abs(d) < noise ? "no change" : String(format: "%.1f pts %@", abs(d), d > 0 ? "less" : "more"), tone)
        case .count:
            return Styled(abs(d) < noise ? "no change" : String(format: "%.0f %@", abs(d), d > 0 ? "fewer" : "more"), tone)
        }
    }

    init(results: [ABResult]?) {
        let latest = results?.last
        let a = latest?.allow, b = latest?.block
        metrics = Self.metricList.map { m in
            latest == nil
                ? MetricRow(title: m.title, allowed: "—", blocked: "—", saved: Styled("—", .secondary))
                : MetricRow(title: m.title, allowed: Self.value(m, a), blocked: Self.value(m, b), saved: Self.saved(m, a, b))
        }

        if latest == nil {
            headline = "No test yet. Pick a length and press Run Test."
        } else if (a?.n ?? 0) - (a?.lost ?? 0) < 2 || (b?.n ?? 0) - (b?.lost ?? 0) < 2 {
            headline = "The last test didn't collect enough probes. Check the ping target and try again."
        } else {
            let p95 = (a?.p95 ?? 0) - (b?.p95 ?? 0)
            let spikes = (a?.spikes ?? 0) - (b?.spikes ?? 0)
            let plural = spikes == 1 ? "" : "s"
            if p95 >= 1 {
                headline = String(format: "Blocking AWDL cut your p95 ping by %.0f ms", p95)
                    + (spikes > 0 ? " and removed \(spikes) spike\(plural)" : "") + "."
            } else if spikes > 0 {
                headline = "Blocking AWDL removed \(spikes) latency spike\(plural); p95 stayed about the same."
            } else {
                headline = "No measurable difference this time. AWDL may have been idle; try again while gaming or streaming."
            }
        }

        rows = (results ?? []).enumerated().reversed().map { i, r in
            let d = (r.allow?.p95 ?? 0) - (r.block?.p95 ?? 0)
            return HistoryRow(id: i, when: Fmt.clock(r.t ?? 0), length: Fmt.duration(r.seconds ?? 0),
                              allowedP95: Fmt.ms(r.allow?.p95), blockedP95: Fmt.ms(r.block?.p95),
                              saved: Styled(Fmt.saved(d), d >= 0.5 ? .green : d <= -0.5 ? .orange : .secondary),
                              spikes: "\(Fmt.count(r.allow?.spikes)) → \(Fmt.count(r.block?.spikes))")
        }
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
        case "startup": return "AWDL was on when the helper started; switched it off"
        case "guard enabled": return "Block AWDL was switched on"
        case "A/B test": return "A/B test: blocked phase started"
        default: return reason.hasPrefix("A/B test") ? "\(reason): switched AWDL off" : reason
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

// A command's error (bad target, a test already running…) comes back once, in
// that command's reply; the once-a-second STATUS has none. Open at login
// errors come from the app itself. Each stays until the next try, instead of
// vanishing at the next STATUS.
struct Notices {
    private(set) var command: String?
    private(set) var app: String?
    private var commandName = ""  // first word of the command that failed, e.g. "TARGET"

    // The reply to `name` (nil: no reply). Replaces the previous command's error.
    mutating func replied(to reply: DaemonStatus?, command name: String = "") {
        command = nonEmpty(reply?.commandError)
        commandName = String(name.split(separator: " ").first ?? "")
    }

    // Result of turning Open at login on or off.
    mutating func loginChanged(error: String?) { app = error }

    // A STATUS as the screens should see it: with the last command's error, or only
    // if that command starts with `onlyFrom` (Ping Saved shows just the A/B test's errors).
    func applied(to status: DaemonStatus?, onlyFrom prefix: String? = nil) -> DaemonStatus? {
        guard var st = status else { return nil }
        // A command's own reply carries its error too; replied(to:) has already recorded it.
        st.commandError = prefix == nil || commandName == prefix ? command : nil
        return st
    }
}
