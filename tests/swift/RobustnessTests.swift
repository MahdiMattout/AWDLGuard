import Foundation

// Replies the app may meet that aren't what it expects, and inputs from other apps.
func registerRobustnessTests(_ t: Tests) {
    func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? { Reply.decode(type, from: Data(json.utf8)) }

    t.add("damaged_replies_count_as_no_reply") {
        for bad in ["", "not json", "{\"ok\":true", "[]", "null", #"{"samples": "none"}"#, #"{"blocks": "three"}"#] {
            t.check(decode(DaemonStatus.self, bad) == nil, "decoded \(bad)")
        }
        t.check(decode(HistoryReply.self, #"{"ok": true, "minutes": [{"n": 60}]}"#) == nil, "a minute without its time")
        t.check(decode(EventsReply.self, #"{"events": [{"reason": "startup"}]}"#) == nil, "an event without its time")
    }

    t.add("replies_from_newer_and_older_services_are_read") {
        // A newer service may add fields; an older one may lack some. Neither may blank the screens.
        let newer = decode(DaemonStatus.self, #"{"ok": true, "guard": true, "awdl": "down", "battery": {"level": 3}, "games": []}"#)
        t.expect(ProtectionInfo(status: newer).title, "Protected")
        let bare = decode(DaemonStatus.self, #"{"ok": true}"#)!
        t.expect(ProtectionInfo(status: bare).title, "Blocking is off")
        t.expect(ConnectionInfo(status: bare).title, "Measuring…")
        t.expect(ConnectionInfo(status: bare).now, Styled("—"))
        t.expect(BlockedInfo(status: bare, now: 100).short, "0")
        t.expect(PlayingInfo.rows(status: bare, games: nil, now: 100).count, 0)
        t.expect(ActivityInfo(events: decode(EventsReply.self, #"{"ok": true}"#), now: 100).last, "Never")
        t.expect(AppsInfo.gameRows(decode(GamesReply.self, #"{"ok": true, "sessions": [{}]}"#), now: 100).map(\.name), ["?"])
    }

    t.add("impossible_times_dont_crash_the_app") {
        let games = decode(GamesReply.self, #"{"ok": true, "active": [{"name": "Roblox", "start": -9e18}], "sessions": [{"name": "Steam", "start": 0, "end": 9223372036854775807}]}"#)
        t.expect(AppsInfo.gameRows(games, now: 9e18).count, 2)
        let status = decode(DaemonStatus.self, #"{"games": ["Roblox"]}"#)
        t.expect(PlayingInfo.rows(status: status, games: games, now: 9e18).count, 1)
    }

    t.add("menu_bar_icon_and_ping_follow_the_status") {
        let item = { (json: String) -> StatusItemInfo in StatusItemInfo(status: decode(DaemonStatus.self, json)) }
        // Blocking, but this Mac has no AWDL: still the "blocked" icon.
        t.check(item(#"{"guard": true, "awdl": "missing"}"#).symbol.hasSuffix(".slash"), "blocked without awdl0")
        t.check(!item(#"{"guard": true, "awdl": "up"}"#).symbol.hasSuffix(".slash"), "AWDL is on")
        t.check(!item(#"{"guard": false, "awdl": "down"}"#).symbol.hasSuffix(".slash"), "blocking is off")
        t.expect(item(#"{"stats": {"last": 7.6}, "samples": [7.6]}"#).title, " 8 ms")
        t.expect(item(#"{"stats": {"last": -1}, "samples": [-1]}"#).title, " lost")
        t.expect(item(#"{"stats": {"last": -1}, "samples": []}"#).title, "")
    }

    t.add("network_usage_names_each_app") {
        let rows = decode([NetUsageRow].self, #"[{"process": "GeForceNOWStrea", "pid": 7, "in": 2500000, "out": 900}, {"process": "Discord", "pid": 8, "in": 10, "out": 0}, {"process": "apsd", "pid": 9, "in": 0, "out": 0.4}]"#)
        let known: [Int32: ProcessLookup] = [
            7: ProcessLookup(fullName: "GeForceNOWStreamer", appName: "GeForce NOW", isRegularApp: true, gameKind: "streaming"),
            8: ProcessLookup(fullName: "Discord", appName: "Discord", isRegularApp: true, gameKind: nil),
            9: ProcessLookup(fullName: nil, appName: nil, isRegularApp: false, gameKind: nil),
        ]
        let out = AppsInfo.netRows(rows) { pid, _ in known[pid]! }.rows
        t.expect(out.map(\.app), ["GeForce NOW", "Discord", "apsd"])
        t.expect(out.map(\.process), ["GeForceNOWStreamer", "Discord", "apsd"])  // the full name, not nettop's 15 characters
        t.expect(out.map(\.kind), [Styled("Streaming"), Styled("App"), Styled("Background", .secondary)])
        t.expect(out.map(\.down), ["2.5 MB/s", "10 B/s", "—"])
        t.expect(out.map(\.up), ["900 B/s", "—", "—"])
    }

    t.add("every_history_range_has_a_handful_of_time_labels") {
        for range in [LatencyRange.hour, .day] {
            let n = ChartTime.ticks(from: 1_800_000_123 - range.span, to: 1_800_000_123, every: range.timeStep).count
            t.check((3...7).contains(n), "\(range): \(n) labels")
        }
    }
}
