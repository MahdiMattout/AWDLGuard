import Foundation

// What the menu bar panel and the Overview say for each kind of daemon reply.
func registerScreenTests(_ t: Tests, _ fx: Fixtures) {
    let status = { (name: String) in fx.decode(DaemonStatus.self, "status", name) }
    let summary = { (n: Int, lost: Int, spikes: Int, jitter: Double) in
        LatencySummary(n: n, lost: lost, avg: 12, p50: 11, p95: 14, max: 60, jitter: jitter,
                       loss: 100 * Double(lost) / Double(n), spikes: spikes)
    }

    t.add("protection_says_whether_awdl_is_blocked") {
        let info = { (name: String) in ProtectionInfo(status: status(name)) }
        for name in ["protected", "protected_games"] {
            t.expect(info(name).title, "Protected")
            t.expect(info(name).detail, "AWDL is off, so it can't disturb your connection.")
            t.expect(info(name).symbol, "checkmark.shield.fill")
            t.expect(info(name).tone, .green)
            t.check(info(name).guardOn && info(name).canSwitch, "\(name): the switch is on")
        }
        t.expect(info("missing").title, "Protected")
        t.expect(info("missing").detail, "This Mac isn't using AWDL.")

        for name in ["active_error", "active_nosummary"] {
            t.expect(info(name).title, "AWDL is on")
            t.expect(info(name).detail, "AWDLGuard will switch it off at its next check.")
            t.expect(info(name).symbol, "exclamationmark.shield.fill")
            t.expect(info(name).tone, .orange)
            t.check(info(name).guardOn && info(name).canSwitch, "\(name): the switch is on")
        }

        for name in ["off", "off_down"] {
            t.expect(info(name).title, "Blocking is off")
            t.expect(info(name).detail, "AirDrop, Sidecar and Universal Control work normally.")
            t.expect(info(name).symbol, "shield.slash")
            t.expect(info(name).tone, .secondary)
            t.check(!info(name).guardOn && info(name).canSwitch, "\(name): the switch is off")
        }

        t.expect(info("offline").title, "Not protected")
        t.expect(info("offline").symbol, "exclamationmark.triangle.fill")
        t.expect(info("offline").tone, .orange)
        t.check(!info("offline").guardOn && !info("offline").canSwitch, "nothing to switch without the service")
    }

    t.add("problems_are_shown_with_the_protection_status") {
        t.expect(ProtectionInfo(status: status("active_error")).problem, "ioctl SIOCSIFFLAGS failed: Operation not permitted")
        t.expect(ProtectionInfo(status: status("missing")).problem, "bad target name")
        t.expect(ProtectionInfo(status: status("protected")).problem, nil)
        t.expect(ProtectionInfo(status: nil).problem, nil)
    }

    t.add("connection_verdict_follows_lost_pings_spikes_and_jitter") {
        let verdict = { (s: LatencySummary?) -> [String] in
            let c = ConnectionInfo(summary: s, last: 12)
            return [c.title, c.tone.rawValue, c.detail]
        }
        t.expect(verdict(summary(120, 0, 0, 1)), ["Steady", "green", "No lost pings or spikes in the last 2 minutes."])
        t.expect(verdict(summary(120, 1, 0, 1)), ["Steady", "green", "1 lost ping in the last 2 minutes."])
        t.expect(verdict(summary(120, 0, 1, 1)), ["Steady", "green", "1 spike in the last 2 minutes."])
        t.expect(verdict(summary(120, 1, 2, 1)), ["Mostly steady", "orange", "1 lost ping and 2 spikes in the last 2 minutes."])
        t.expect(verdict(summary(120, 3, 2, 1)), ["Unstable", "red", "3 lost pings and 2 spikes in the last 2 minutes."])
        // Even without spikes, a ping that jumps around isn't steady.
        t.expect(verdict(summary(120, 0, 0, 10)), ["Mostly steady", "orange", "Your ping changes by about 10 ms every second."])
        t.expect(verdict(summary(120, 0, 0, 20)), ["Unstable", "red", "Your ping changes by about 20 ms every second."])
        t.expect(verdict(summary(120, 120, 0, -1)), ["No connection", "red", "No ping got an answer in the last 2 minutes."])
        // Too early to tell.
        for early in [nil, summary(19, 0, 0, 1), summary(2, 2, 0, -1)] {
            t.expect(verdict(early), ["Measuring…", "secondary", "This takes a few seconds."])
        }
    }

    t.add("connection_numbers_cover_the_last_two_minutes") {
        let c = ConnectionInfo(status: status("protected")!)
        t.expect(c.now, Styled("12 ms"))
        t.expect([c.average, c.slowest, c.jitter], ["9.9 ms", "30 ms", "1.2 ms"])
        t.expect(c.loss, Styled("0%"))
        // A lost ping is not "no value": say so. Before the first ping there's nothing to say.
        t.expect(ConnectionInfo(status: status("active_error")!).now, Styled("Lost", .red))
        let none = ConnectionInfo(status: status("active_nosummary")!)
        t.expect(none.now, Styled("—"))
        t.expect([none.average, none.slowest, none.jitter, none.loss.text], ["—", "—", "—", "—"])
    }

    t.add("latency_caption_names_the_server") {
        let caption = { (st: DaemonStatus?) in LatencyInfo(range: .hour, status: st, history: nil).caption }
        let rest = ", measured once a second. AWDL typically shows up as spikes at regular intervals."
        t.expect(caption(status("protected_games")), "Your ping to 8.8.8.8" + rest)
        t.expect(caption(nil), "Your ping to an internet server" + rest)
    }

    t.add("loss_is_coloured_by_how_bad_it_is") {
        t.expect(Fmt.loss(nil, decimals: 0), Styled("—"))
        t.expect(Fmt.loss(0, decimals: 0), Styled("0%"))
        t.expect(Fmt.loss(0.03, decimals: 1), Styled("<0.1%"))
        t.expect(Fmt.loss(0.83, decimals: 0), Styled("1%", .orange))  // one ping in 2 minutes
        t.expect(Fmt.loss(2, decimals: 0), Styled("2%", .red))
        t.expect(Fmt.loss(100, decimals: 0), Styled("100%", .red))
    }

    t.add("blocked_counts_today_and_since_the_start") {
        let info = { (name: String) in BlockedInfo(status: status(name)!, now: fx.now) }
        t.expect(info("protected").title, "Once today, 2m ago")
        t.expect(info("protected").detail, "3 since AWDLGuard started 1h 02m ago.")
        t.expect(info("protected").short, "1 · last 2m ago")
        t.expect(info("protected_games").title, "2 times today")
        t.expect(info("missing").title, "Not today")
        let often = Reply.decode(DaemonStatus.self, from: Data(#"{"blocks": 42, "blocks_today": 17, "last_block": 40, "uptime": 9130}"#.utf8))!
        t.expect(BlockedInfo(status: often, now: 100).title, "17 times today, last 1m ago")
        t.expect(info("missing").detail, "None since AWDLGuard started 10s ago.")
        t.expect(info("missing").short, "0")
        // Just after midnight: the last one was yesterday.
        t.expect(info("active_nosummary").title, "Not today, last 2h ago")
        t.expect(info("active_nosummary").short, "0 · last 2h ago")
    }

    t.add("playing_now_shows_each_game_with_its_ping") {
        let games = fx.decode(GamesReply.self, "games", "some")
        let rows = PlayingInfo.rows(status: status("protected_games"), games: games, now: fx.now)
        t.expect(rows.map(\.name), ["GeForce NOW", "Parsec"])
        // Parsec just started: the session list, refreshed less often, doesn't have it yet.
        t.expect(rows.map(\.detail), ["1h 01m · 14 ms on average", "Just started"])
        t.expect(PlayingInfo.rows(status: status("protected"), games: games, now: fx.now).count, 0)
        t.expect(PlayingInfo.rows(status: nil, games: nil, now: fx.now).count, 0)

        let noPingYet = Reply.decode(GamesReply.self, from: Data(#"{"ok": true, "active": [{"name": "Parsec", "kind": "streaming", "start": 95, "summary": {"n": 0, "avg": -1}}]}"#.utf8))
        t.expect(PlayingInfo.rows(status: status("protected_games"), games: noPingYet, now: 100).map(\.detail), ["Just started", "5s"])
    }
}
