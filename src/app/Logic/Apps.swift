import Foundation

// What the Apps tab shows.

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
                           duration: Fmt.duration(end - start), avg: Fmt.ms(s.summary?.avg),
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
