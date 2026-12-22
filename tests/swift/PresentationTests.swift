import Foundation

// Fixture replies with times made absolute (negative = seconds before now), and
// the golden file, with clock times written as "<clock>".
final class Fixtures {
    let now = Date().timeIntervalSince1970
    private(set) var replies: [String: Any] = [:]
    let golden: [String: Any]
    private var clocks: Set<String> = []

    init(replies path: String, golden goldenPath: String) {
        let raw = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))
        golden = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: goldenPath))) as! [String: Any]
        replies = absolutize(raw, key: nil) as! [String: Any]
    }

    private func absolutize(_ v: Any, key: String?) -> Any {
        if let d = v as? [String: Any] {
            return Dictionary(uniqueKeysWithValues: d.map { ($0.key, absolutize($0.value, key: $0.key)) })
        }
        if let a = v as? [Any] { return a.map { absolutize($0, key: nil) } }
        if let n = v as? NSNumber, let key, ["last_block", "t", "start", "end"].contains(key), n.doubleValue < 0 {
            let t = now + n.doubleValue
            clocks.insert(Fmt.clock(t))
            return NSNumber(value: t)
        }
        return v
    }

    func names(_ group: String) -> [String] { ((replies[group] as? [String: Any]) ?? [:]).keys.sorted() }

    func decode<T: Decodable>(_ type: T.Type, _ group: String, _ name: String) -> T? {
        guard let v = (replies[group] as? [String: Any])?[name], !(v is NSNull) else { return nil }
        return Reply.decode(T.self, from: try! JSONSerialization.data(withJSONObject: v))
    }

    // Longest first, so "14:05" can't be replaced inside "Yesterday at 14:05".
    func clean(_ s: String) -> String {
        clocks.sorted { $0.count > $1.count }.reduce(s) { $0.replacingOccurrences(of: $1, with: "<clock>") }
    }

    func golden(_ path: String...) -> Any? {
        var v: Any? = golden
        for p in path { v = (v as? [String: Any])?[p] }
        return v
    }
}

private func styled(_ s: Styled, _ fx: Fixtures) -> [Any] { [fx.clean(s.text), s.tone.rawValue] }

// Compares every field of a golden dictionary, and that no field is missing.
private func compare(_ t: Tests, _ got: [String: Any?], _ want: Any?, _ what: String) {
    guard let want = want as? [String: Any] else { return t.check(false, "\(what): no golden entry") }
    t.expect(Set(got.keys), Set(want.keys.filter { $0 != "_icon" }), "\(what) fields")
    for (k, v) in got { t.golden(v, want[k], "\(what).\(k)") }
}

func registerFormatTests(_ t: Tests) {
    t.add("milliseconds") {
        t.expect(Fmt.ms(nil), "—"); t.expect(Fmt.ms(-1), "—"); t.expect(Fmt.ms(0), "0.0 ms")
        t.expect(Fmt.ms(9.94), "9.9 ms"); t.expect(Fmt.ms(10), "10 ms"); t.expect(Fmt.ms(13.5), "14 ms")
    }
    t.add("saved") {
        t.expect(Fmt.saved(0.4), "no change"); t.expect(Fmt.saved(-0.49), "no change")
        t.expect(Fmt.saved(12.6), "13 ms less"); t.expect(Fmt.saved(-3.2), "3 ms more")
    }
    t.add("ago") {
        t.expect(Fmt.ago(-5), "0s ago"); t.expect(Fmt.ago(59.4), "59s ago"); t.expect(Fmt.ago(60), "1m ago")
        t.expect(Fmt.ago(3600), "1h ago"); t.expect(Fmt.ago(86400), "1d ago")
    }
    t.add("duration") {
        t.expect(Fmt.duration(-3), "0s"); t.expect(Fmt.duration(59), "59s"); t.expect(Fmt.duration(60), "1m 00s")
        t.expect(Fmt.duration(3661), "1h 01m"); t.expect(Fmt.duration(86400), "24h 00m")
    }
    t.add("rate") {
        t.expect(Fmt.rate(0.5), "—"); t.expect(Fmt.rate(1), "1 B/s"); t.expect(Fmt.rate(999), "999 B/s")
        t.expect(Fmt.rate(1000), "1.0 KB/s"); t.expect(Fmt.rate(1_000_000), "1.0 MB/s")
    }
    t.add("issue_31_numbers_dont_round_past_their_unit") {
        t.expect(Fmt.ago(59.6), "59s ago"); t.expect(Fmt.ago(90), "1m ago"); t.expect(Fmt.ago(3599), "59m ago")
        t.expect(Fmt.ago(86399), "23h ago"); t.expect(Fmt.ago(.nan), "0s ago")
        t.expect(Fmt.ms(9.96), "10 ms"); t.expect(Fmt.ms(9.949), "9.9 ms")
        t.expect(Fmt.saved(0.5), "1 ms less"); t.expect(Fmt.saved(-0.5), "1 ms more")
        t.expect(Fmt.rate(999.6), "1.0 KB/s"); t.expect(Fmt.rate(999_960), "1.0 MB/s")
    }
    t.add("issue_34_tiny_loss_is_not_shown_as_zero") {
        t.expect(Fmt.percent(nil, decimals: 1), "—"); t.expect(Fmt.percent(-1, decimals: 1), "—")
        t.expect(Fmt.percent(0, decimals: 0), "0%"); t.expect(Fmt.percent(0, decimals: 1), "0.0%")
        t.expect(Fmt.percent(0.3, decimals: 0), "<1%"); t.expect(Fmt.percent(0.03, decimals: 1), "<0.1%")
        t.expect(Fmt.percent(0.6, decimals: 0), "1%"); t.expect(Fmt.percent(12.34, decimals: 1), "12.3%")
        // One lost probe in the last hour, on the Latency tab.
        let hour = Reply.decode(HistoryReply.self, from: Data(#"{"ok": true, "last_hour": {"n": 3600, "lost": 1, "loss": 0.03}}"#.utf8))
        let loss = LatencyInfo(range: .hour, status: nil, history: hour).loss
        t.expect(loss.text, "<0.1%")
        t.expect(loss.tone, .red)
    }
    t.add("clock_shows_time_only_today") {
        let now = Date().timeIntervalSince1970
        t.check(!Fmt.clock(now).isEmpty, "clock is empty")
        t.check(Fmt.clock(now - 3 * 86400).count > Fmt.clock(now).count, "an older clock should include the date")
    }
}

func registerBridgeTests(_ t: Tests) {
    t.add("request_returns_nil_without_daemon") {
        setenv("AWDLGUARD_SOCKET", "/tmp/awdlg-no-such-daemon.sock", 1)
        t.check(Core.request("STATUS") == nil, "expected no reply")
    }
    t.add("helper_state_comes_from_the_core") {
        t.expect(Core.helperState(reachable: true, daemonVersion: "0.3.0", appVersion: "0.3.0", plistInstalled: true), .ready)
        t.expect(Core.helperState(reachable: true, daemonVersion: "0.2.0", appVersion: "0.3.0", plistInstalled: true), .outdated)
        t.expect(Core.helperState(reachable: false, daemonVersion: "", appVersion: "0.3.0", plistInstalled: true), .notRunning)
        t.expect(Core.helperState(reachable: false, daemonVersion: "", appVersion: "0.3.0", plistInstalled: false), .notInstalled)
    }
    t.add("helper_script_command_and_quoting") {
        t.expect(Core.applescriptQuote("a\"b\\c"), "\"a\\\"b\\\\c\"")
        let cmd = Core.helperShellCommand(bundle: "/Applications/AWDL Guard.app", script: "install-helper.sh")
        t.check(cmd.contains("/Applications/AWDL Guard.app/Contents/Resources/helper/install-helper.sh"), cmd)
        t.check(Core.runningFromDiskImage("/Volumes/AWDLGuard/AWDLGuard.app"), "DMG path")
        t.check(!Core.runningFromDiskImage("/Applications/AWDLGuard.app"), "Applications path")
    }
    t.add("game_kinds_and_process_names") {
        t.expect(Core.gameKind(forProcess: "RobloxPlayer"), "game")
        t.expect(Core.gameKind(forProcess: "GeForceNOW"), "streaming")
        t.expect(Core.gameKind(forProcess: "Finder"), nil)
        t.expect(Core.processName(pid: getpid()), "app_tests")
        t.expect(Core.processName(pid: 0), nil)
    }
}

func registerGoldenTests(_ t: Tests, _ fx: Fixtures) {
    let statusNames = fx.names("status") + ["offline"]
    let status = { (name: String) in fx.decode(DaemonStatus.self, "status", name) }

    t.add("status_replies_decode") {
        for name in fx.names("status") { t.check(status(name) != nil, "status \(name) did not decode") }
        t.expect(status("protected")?.summary?.p95, 30.2)
        t.expect(status("measuring_allow")?.abtest?.phase, "allow")
    }

    t.add("menu_bar_panel_matches_golden") {
        for name in statusNames {
            let p = PanelInfo(status: status(name), now: fx.now)
            compare(t, [
                "pill": styled(p.pill, fx), "guard_on": p.guardOn, "guard_enabled": p.guardEnabled,
                "awdl": styled(p.awdl, fx), "blocks": fx.clean(p.blocks), "uptime": p.uptime, "now": p.now,
                "avg": p.avg, "jitter": p.jitter, "max": p.max, "loss": styled(p.loss, fx), "error": p.error,
                "target": p.target,
            ], fx.golden("panel", name), "panel.\(name)")
        }
    }

    t.add("helper_banner_matches_golden") {
        let states: [String: HelperState] = ["not_installed": .notInstalled, "not_running": .notRunning,
                                             "outdated": .outdated, "ready": .ready]
        let appVersion = fx.golden("app_version") as? String ?? ""
        for (name, state) in states {
            for version in ["", "0.2.0"] {
                let b = HelperBanner.make(state: state, daemonVersion: version, appVersion: appVersion, fromDiskImage: false)
                let got: Any? = b.map { ["text": $0.text, "button": $0.button ?? NSNull()] as [String: Any] }
                t.golden(got, fx.golden("banner", "\(name)|\(version)"), "banner.\(name)|\(version)")
            }
        }
        t.check(HelperBanner.make(state: .notInstalled, daemonVersion: "", appVersion: "1", fromDiskImage: true)?.button == nil,
                "no install button while running from the disk image")
    }

    t.add("status_item_matches_golden") {
        let item = { (name: String) -> [String] in let s = StatusItemInfo(status: status(name)); return [s.symbol, s.title] }
        t.expect(item("offline"), ["exclamationmark.triangle", ""])
        t.expect(item("protected"), ["antenna.radiowaves.left.and.right.slash", " 12 ms"])
        t.expect(item("active_error"), ["antenna.radiowaves.left.and.right", " lost"])
        t.expect(item("active_nosummary"), ["antenna.radiowaves.left.and.right", ""])
        t.expect(item("off"), ["antenna.radiowaves.left.and.right", " 25 ms"])
    }

    t.add("overview_matches_golden") {
        for name in statusNames {
            let o = OverviewInfo(status: status(name))
            compare(t, [
                "shield_tone": o.shieldTone.rawValue, "headline": styled(o.headline, fx), "subline": fx.clean(o.subline),
                "guard_on": o.guardOn, "guard_enabled": o.guardEnabled, "now": o.now, "avg": o.avg, "p95": o.p95,
                "jitter": o.jitter, "loss": styled(o.loss, fx), "games": styled(o.games, fx),
            ], fx.golden("overview", name), "overview.\(name)")
        }
        let symbol = { (name: String) in OverviewInfo(status: status(name)).shieldSymbol }
        t.expect(symbol("offline"), "exclamationmark.triangle.fill")
        t.expect(symbol("protected"), "checkmark.shield.fill")
        t.expect(symbol("active_error"), "exclamationmark.shield.fill")
        t.expect(symbol("off"), "shield.slash")
        t.expect(symbol("measuring_block"), "stopwatch.fill")
        for name in fx.names("results") {
            let s = SavedSummary(results: fx.decode([ABResult].self, "results", name))
            compare(t, ["value": styled(s.value, fx), "detail": fx.clean(s.detail)],
                    fx.golden("overview_results", name), "overview_results.\(name)")
        }
    }

    t.add("latency_matches_golden") {
        for name in ["protected", "active_error", "offline"] {
            let st = status(name)
            let history = st == nil ? nil : fx.decode(HistoryReply.self, "history", "some")
            for mode in 0..<3 {
                let l = LatencyInfo(range: LatencyRange(rawValue: mode)!, status: st, history: history)
                compare(t, [
                    "title": l.title, "avg": l.avg, "p50": l.p50, "p95": l.p95, "max": l.max, "jitter": l.jitter,
                    "loss": styled(l.loss, fx), "spikes": l.spikes, "caption": l.caption,
                ], fx.golden("latency", name, "\(mode)"), "latency.\(name).\(mode)")
            }
        }
    }

    t.add("ping_saved_matches_golden") {
        for name in statusNames {
            let p = PingSavedControls(status: status(name))
            compare(t, [
                "run_hidden": p.runHidden, "run_enabled": p.runEnabled, "cancel_hidden": p.cancelHidden,
                "length_enabled": p.lengthEnabled, "progress_hidden": p.progressHidden, "progress": p.progress,
                "phase": p.phase,
            ], fx.golden("pingsaved_status", name), "pingsaved_status.\(name)")
        }
        for name in fx.names("results") {
            let r = PingSavedResults(results: fx.decode([ABResult].self, "results", name))
            let cells: [Any] = r.metrics.map { [$0.allowed, $0.blocked, styled($0.saved, fx)] }
            let rows: [Any] = r.rows.map {
                ["when": fx.clean($0.when), "len": $0.length, "a95": $0.allowedP95, "b95": $0.blockedP95,
                 "saved": $0.saved.text, "_color.saved": $0.saved.tone.rawValue, "spikes": $0.spikes]
            }
            compare(t, ["cells": cells, "headline": r.headline, "rows": rows],
                    fx.golden("pingsaved_results", name), "pingsaved_results.\(name)")
        }
        t.expect(PingSavedResults(results: nil).metrics.map(\.title),
                 ["Average", "Median", "p95", "Max", "Jitter", "Packet loss", "Spikes"])
    }

    t.add("apps_match_golden") {
        for name in statusNames {
            t.golden(styled(AppsInfo.features(status: status(name)), fx), fx.golden("apps_status", name), "apps_status.\(name)")
        }
        for name in fx.names("games") {
            let rows: [Any] = AppsInfo.gameRows(fx.decode(GamesReply.self, "games", name), now: fx.now).map {
                ["name": $0.name, "kind": $0.kind, "start": fx.clean($0.start.text), "_color.start": $0.start.tone.rawValue,
                 "dur": $0.duration, "avg": $0.avg, "p95": $0.p95, "spikes": $0.spikes, "blocks": $0.blocks]
            }
            let want = (fx.golden("apps_games", name) as? [[String: Any]])?.map { $0.filter { $0.key != "_icon" } }
            t.golden(rows, want, "apps_games.\(name)")
        }
        let lookup = { (pid: Int32, process: String) in
            ProcessLookup(fullName: Core.processName(pid: pid), appName: nil, isRegularApp: false,
                          gameKind: Core.gameKind(forProcess: Core.processName(pid: pid) ?? process))
        }
        for name in fx.names("net") + ["failed"] {
            let input = name == "failed" ? nil : fx.decode([NetUsageRow].self, "net", name)
            let n = AppsInfo.netRows(input, lookup: lookup)
            let rows: [Any] = n.rows.map {
                ["app": $0.app, "kind": $0.kind.text, "_color.kind": $0.kind.tone.rawValue, "pid": $0.pidText,
                 "down": $0.down, "up": $0.up]
            }
            let want = fx.golden("apps_net", name) as? [String: Any]
            t.golden(n.emptyText, want?["empty_text"], "apps_net.\(name).empty_text")
            t.golden(rows, (want?["rows"] as? [[String: Any]])?.map { $0.filter { $0.key != "_icon" } }, "apps_net.\(name).rows")
        }
    }

    t.add("activity_matches_golden") {
        for name in fx.names("events") + ["offline"] {
            let a = ActivityInfo(events: name == "offline" ? nil : fx.decode(EventsReply.self, "events", name), now: fx.now)
            let rows: [Any] = a.rows.map { ["time": fx.clean($0.time), "what": $0.what] }
            compare(t, ["today": a.today, "total": a.total, "last": a.last, "rows": rows],
                    fx.golden("activity", name), "activity.\(name)")
        }
    }
}

// Bugs found after the move to Swift, one test (or more) per GitHub issue.
func registerRegressionTests(_ t: Tests) {
    // STATUS from a helper older than 0.2 (no version, no abtest), as seen in the wild.
    let oldHelper: [String: Any] = [
        "ok": true, "guard": true, "awdl": "down", "blocks": 8, "last_block": 1797797876, "uptime": 25747,
        "target": "1.1.1.1", "error": "", "command_error": "",
        "stats": ["last": 30.57, "avg": 23.56, "min": 16.05, "max": 34.99, "jitter": 5.04, "loss": 0.0],
        "samples": [24.79, 22.99, 25.88],
    ]
    // That reply with some fields added or replaced, decoded as the app does.
    func status(_ fields: [String: Any] = [:]) -> DaemonStatus? {
        let json = oldHelper.merging(fields) { $1 }
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { Reply.decode(DaemonStatus.self, from: $0) }
    }

    t.add("issue_11_run_test_needs_a_helper_with_ab_tests") {
        let tooOld = "AWDLGuard has to finish updating before it can run A/B tests: see the notice above."
        guard let old = status() else { return t.check(false, "old helper STATUS did not decode") }
        let p = PingSavedControls(status: old)
        t.expect(p.runEnabled, false)
        t.expect(p.lengthEnabled, false)
        t.expect(p.runHidden, false)
        t.expect(p.cancelHidden, true)
        t.expect(p.phase, tooOld)

        // Its reply to ABTEST START: the raw "unknown command" is replaced by what to do.
        let rejected = status(["command_error": "unknown command"])
        t.expect(rejected?.commandError, "unknown command")
        t.expect(PingSavedControls(status: rejected).phase, tooOld)

        // A helper that has A/B tests keeps Run Test enabled.
        let current = status(["version": "0.4.0", "abtest": ["phase": "idle", "remaining": 0, "seconds": 0]])
        t.expect(PingSavedControls(status: current).runEnabled, true)
        t.expect(PingSavedControls(status: current).phase, "")
    }

    t.add("issue_16_errors_stay_until_the_next_try") {
        let polled = status()  // a once-a-second STATUS: no command_error
        let badTarget = status(["command_error": "invalid host name"])
        var notices = Notices()
        notices.replied(to: badTarget)
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, "invalid host name")
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, "invalid host name")
        let withTests = { (error: String) in
            status(["command_error": error, "abtest": ["phase": "allow", "remaining": 50, "seconds": 30]])
        }
        var abNotices = Notices()
        abNotices.replied(to: withTests("a test is already running"))
        t.expect(PingSavedControls(status: abNotices.applied(to: withTests(""))).phase, "a test is already running")
        t.check(notices.applied(to: nil) == nil, "an offline helper has no status")

        notices.replied(to: polled)  // the next command succeeded
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, nil)

        notices.replied(to: nil)  // no reply at all: nothing to keep
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, nil)

        // Open at login errors come from the app, not the helper, and stay until the next try.
        notices.loginChanged(error: "Open at login: Operation not permitted")
        notices.replied(to: polled)
        t.expect(notices.app, "Open at login: Operation not permitted")
        notices.loginChanged(error: nil)
        t.expect(notices.app, nil)
    }

    // The package installs everything, so whatever is broken gets the same single fix.
    t.add("issue_17_55_launch_prompt_says_what_is_wrong_and_offers_repair") {
        let prompt = { (state: HelperState, version: String, elsewhere: Bool) in
            HelperPrompt.make(state: state, daemonVersion: version, appVersion: "0.4.0", fromDiskImage: elsewhere) }
        let password = " Repairing it needs your administrator password."
        t.expect(prompt(.notInstalled, "", false)?.text, "AWDLGuard isn't fully installed, so AWDL isn't being blocked." + password)
        t.expect(prompt(.notRunning, "", false)?.text,
                 "AWDLGuard's background service has stopped, so AWDL isn't being blocked." + password)
        t.expect(prompt(.outdated, "", false)?.text,
                 "AWDLGuard didn't finish updating: its background service is version 0.1, the app is 0.4.0." + password)
        t.expect(prompt(.outdated, "0.3.0", false)?.text,
                 "AWDLGuard didn't finish updating: its background service is version 0.3.0, the app is 0.4.0." + password)
        for state in [HelperState.notInstalled, .notRunning, .outdated] {
            t.expect(prompt(state, "", false)?.title, "Repair AWDLGuard?")
            t.expect(prompt(state, "", false)?.button, "Repair")
        }

        let elsewhere = prompt(.notRunning, "", true)
        t.expect(elsewhere?.title, "Install AWDLGuard first")
        t.expect(elsewhere?.text, "Install AWDLGuard with its installer package, then open it from Applications.")
        t.check(elsewhere?.button == nil, "only OK while running from a disk image")
        t.check(prompt(.ready, "0.4.0", false) == nil && prompt(.ready, "0.4.0", true) == nil, "no prompt when ready")
    }

    t.add("issue_55_only_the_first_copy_keeps_running") {
        let at = { (s: Double) in Date(timeIntervalSince1970: s) }
        let first = RunningCopy(pid: 900, launched: at(100)), second = RunningCopy(pid: 20, launched: at(115))
        t.expect(second.older(among: [first]), first)
        t.check(first.older(among: [second]) == nil, "the first copy stays")
        t.check(first.older(among: []) == nil, "a single copy stays")
        // Without a launch time (started from a terminal), or at the same time, the lower pid stays.
        let a = RunningCopy(pid: 10, launched: nil), b = RunningCopy(pid: 11, launched: at(5))
        t.expect(b.older(among: [a]), a)
        t.check(a.older(among: [b]) == nil, "exactly one of the two stays")
        t.check(RunningCopy(pid: 1, launched: at(5)).older(among: [RunningCopy(pid: 2, launched: at(5))]) == nil, "same time")
        t.expect(RunningCopy(pid: 30, launched: at(9)).older(among: [second, first, b]), b)
    }

    t.add("issue_37_ab_test_end_is_seen_once") {
        var watcher = TestEndWatcher()
        t.expect(watcher.ended(phase: "idle"), false)
        t.expect(watcher.ended(phase: "allow"), false)
        t.expect(watcher.ended(phase: "block"), false)
        t.expect(watcher.ended(phase: "idle"), true)  // fetch the new result now
        t.expect(watcher.ended(phase: "idle"), false)
        t.expect(watcher.ended(phase: "block"), false)
        t.expect(watcher.ended(phase: nil), false)  // the helper went away mid-test: no result to fetch
        t.expect(watcher.ended(phase: "idle"), false)
    }

    t.add("issue_42_ping_saved_shows_only_ab_test_errors") {
        let idle: [String: Any] = ["version": "0.4.0", "abtest": ["phase": "idle", "remaining": 0, "seconds": 0]]
        let polled = status(idle)
        var notices = Notices()
        notices.replied(to: status(idle.merging(["command_error": "invalid host name"]) { $1 }), command: "TARGET bad host")
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, "invalid host name")
        t.expect(PingSavedControls(status: notices.applied(to: polled, onlyFrom: "ABTEST")).phase, "")

        notices.replied(to: status(idle.merging(["command_error": "test length must be 2-300 seconds"]) { $1 }),
                        command: "ABTEST START 1")
        t.expect(PingSavedControls(status: notices.applied(to: polled, onlyFrom: "ABTEST")).phase,
                 "test length must be 2-300 seconds")
        t.expect(PanelInfo(status: notices.applied(to: polled), now: 0).error, "test length must be 2-300 seconds")
    }
}
