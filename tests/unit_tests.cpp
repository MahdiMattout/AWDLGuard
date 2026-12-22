// Unit tests for the C++ core. No root and no network needed (pings go to 127.0.0.1).

#include "awdl.hpp"
#include "config.hpp"
#include "events.hpp"
#include "files.hpp"
#include "games.hpp"
#include "helper.hpp"
#include "history.hpp"
#include "ipc.hpp"
#include "json.hpp"
#include "netusage.hpp"
#include "pinger.hpp"
#include "procs.hpp"
#include "replies.hpp"
#include "stats.hpp"
#include "test.hpp"

#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <limits>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

namespace {

bool near(double a, double b) { return std::fabs(a - b) < 1e-9; }

awdl::Config parse(const std::string& text, awdl::Config base = {}) {
    std::istringstream in(text);
    return awdl::parse_config(in, base);
}

}  // namespace

// ---- valid_host -------------------------------------------------------------

TEST(valid_host_accepts_ips_and_names) {
    CHECK(awdl::valid_host("1.1.1.1"));
    CHECK(awdl::valid_host("example.com"));
    CHECK(awdl::valid_host("my-host.local"));
    CHECK(awdl::valid_host("localhost"));
    CHECK(awdl::valid_host(std::string(253, 'a')));
}

TEST(valid_host_rejects_bad_input) {
    CHECK(!awdl::valid_host(""));
    CHECK(!awdl::valid_host(std::string(254, 'a')));
    CHECK(!awdl::valid_host("bad host"));
    CHECK(!awdl::valid_host("::1"));
    CHECK(!awdl::valid_host("a;b"));
    CHECK(!awdl::valid_host("a/b"));
    CHECK(!awdl::valid_host("a\nb"));
}

// ---- config -----------------------------------------------------------------

TEST(config_defaults_when_empty) {
    const auto c = parse("");
    CHECK(c.guard == true);
    CHECK(c.target == "1.1.1.1");
}

TEST(config_reads_guard_and_target) {
    const auto c = parse("guard=0\ntarget=8.8.8.8\n");
    CHECK(c.guard == false);
    CHECK(c.target == "8.8.8.8");
}

TEST(config_guard_is_on_only_for_1) {
    CHECK(parse("guard=1").guard == true);
    CHECK(parse("guard=0").guard == false);
    CHECK(parse("guard=yes").guard == false);
    CHECK(parse("guard=").guard == false);
}

TEST(config_ignores_junk_unknown_keys_and_invalid_targets) {
    const auto c = parse("hello\nfoo=bar\ntarget=bad host\n=\n");
    CHECK(c.guard == true);
    CHECK(c.target == "1.1.1.1");
}

TEST(config_later_lines_win_and_base_is_kept) {
    awdl::Config base;
    base.guard = false;
    base.target = "base.example";
    CHECK(parse("", base).target == "base.example");
    CHECK(parse("", base).guard == false);
    CHECK(parse("target=a.example\ntarget=b.example\n", base).target == "b.example");
}

TEST(config_serialize_round_trips) {
    awdl::Config c;
    c.guard = false;
    c.target = "localhost";
    CHECK(awdl::serialize_config(c) == "guard=0\ntarget=localhost\n");
    const auto back = parse(awdl::serialize_config(c));
    CHECK(back.guard == c.guard);
    CHECK(back.target == c.target);
}

// ---- json_escape ------------------------------------------------------------

TEST(json_escape_escapes_and_drops_control_chars) {
    CHECK(awdl::json_escape("plain") == "plain");
    CHECK(awdl::json_escape("a\"b") == "a\\\"b");
    CHECK(awdl::json_escape("a\\b") == "a\\\\b");
    CHECK(awdl::json_escape("a\nb") == "a\\nb");
    CHECK(awdl::json_escape("a\tb\x01") == "ab");
}

// ---- compute_stats ----------------------------------------------------------

TEST(stats_empty_is_all_unknown) {
    const auto s = awdl::compute_stats({}, 60);
    CHECK(s.last == -1);
    CHECK(s.avg == -1);
    CHECK(s.min == -1);
    CHECK(s.max == -1);
    CHECK(s.jitter == -1);
    CHECK(s.loss == -1);
}

TEST(stats_basic_values) {
    const auto s = awdl::compute_stats({10, 20, 30}, 60);
    CHECK(near(s.last, 30));
    CHECK(near(s.avg, 20));
    CHECK(near(s.min, 10));
    CHECK(near(s.max, 30));
    CHECK(near(s.jitter, 10));
    CHECK(near(s.loss, 0));
}

TEST(stats_all_lost) {
    const auto s = awdl::compute_stats({-1, -1}, 60);
    CHECK(s.last == -1);
    CHECK(s.avg == -1);
    CHECK(s.jitter == -1);
    CHECK(near(s.loss, 100));
}

TEST(stats_lost_probe_breaks_jitter_chain) {
    const auto s = awdl::compute_stats({10, -1, 30}, 60);
    CHECK(s.jitter == -1);  // 10 and 30 are not adjacent successes
    CHECK(near(s.avg, 20));
    CHECK(near(s.loss, 100.0 / 3));
    const auto t = awdl::compute_stats({10, 12, -1, 30, 34}, 60);
    CHECK(near(t.jitter, 3));  // (|12-10| + |34-30|) / 2
}

TEST(stats_window_limits_everything_but_last) {
    const auto s = awdl::compute_stats({500, 10, 20}, 2);
    CHECK(near(s.avg, 15));
    CHECK(near(s.max, 20));
    CHECK(near(s.loss, 0));
    const auto t = awdl::compute_stats({10, 20, -1}, 60);
    CHECK(t.last == -1);  // newest probe was lost
    CHECK(near(t.avg, 15));
}

// ---- interface control ------------------------------------------------------

TEST(is_up_reports_loopback_up_and_missing_interface) {
    CHECK(awdl::is_up("lo0") == 1);
    CHECK(awdl::is_up("nosuchif99") == -1);
}

TEST(set_up_fails_for_missing_interface) {
    std::string err;
    CHECK(!awdl::set_up("nosuchif99", false, &err));
    CHECK(!err.empty());
}

TEST(set_up_is_noop_when_state_already_matches) {
    std::string err;
    CHECK(awdl::set_up("lo0", true, &err));  // already up: no ioctl, no root needed
}

TEST(set_up_needs_root_to_change_state) {
    if (::geteuid() == 0) SKIP("running as root; would take lo0 down");
    std::string err;
    CHECK(!awdl::set_up("lo0", false, &err));
    CHECK(!err.empty());
    CHECK(awdl::is_up("lo0") == 1);
}

TEST(interface_watcher_opens_without_root) {
    awdl::InterfaceWatcher w;
    std::string err;
    CHECK(w.open(&err));
    w.poll_once(0, [](unsigned, int) {});
}

// ---- pinger -----------------------------------------------------------------

TEST(pinger_without_target_returns_lost) {
    Pinger p;
    CHECK(!p.has_target());
    CHECK(p.ping_once(100) < 0);
}

TEST(pinger_rejects_unresolvable_host) {
    Pinger p;
    std::string err;
    CHECK(!p.set_target("does-not-exist.invalid", &err));
    CHECK(!err.empty());
    CHECK(!p.has_target());
}

TEST(pinger_pings_loopback) {
    Pinger p;
    REQUIRE(p.set_target("127.0.0.1"));
    double best = -1;
    for (int i = 0; i < 3 && best < 0; ++i) best = p.ping_once(1000);
    CHECK(best >= 0);
    CHECK(best < 1000);
}

// #53: a ping in flight when the Mac slept was timed across the sleep.
TEST(pinger_drops_a_ping_the_mac_slept_through) {
    using namespace std::chrono_literals;
    int reads = 0, sleep_at = 0;
    const auto clock = [&] {
        PingTime t = PingTime::now();
        if (++reads > sleep_at) t.total += 17min;
        return t;
    };
    const auto ping = [&](int sleep_after_reads, int timeout_ms) {
        Pinger p(clock);
        REQUIRE(p.set_target("127.0.0.1"));
        reads = 0;
        sleep_at = sleep_after_reads;
        CHECK(p.ping_once(timeout_ms) == Pinger::kSlept);
    };
    ping(1, 1000);  // before waiting for the reply
    ping(2, 1000);  // while waiting for it
    ping(1, 0);     // no reply in time
}

TEST(ping_clocks_run_together_while_awake) {
    const PingTime a = PingTime::now();
    ::usleep(20'000);
    const PingTime b = PingTime::now();
    CHECK(b.awake - a.awake >= std::chrono::milliseconds(20));
    CHECK(b.total - a.total >= std::chrono::milliseconds(20));
}

// ---- ipc --------------------------------------------------------------------

TEST(ipc_socket_path_honours_env) {
    ::unsetenv("AWDLGUARD_SOCKET");
    CHECK(ipc::socket_path() == ipc::kDefaultSocketPath);
    ::setenv("AWDLGUARD_SOCKET", "/tmp/x.sock", 1);
    CHECK(ipc::socket_path() == "/tmp/x.sock");
    ::unsetenv("AWDLGUARD_SOCKET");
}

TEST(ipc_request_returns_nullopt_when_unreachable) {
    CHECK(!ipc::request("STATUS", "/tmp/awdlguard-no-such.sock", 200).has_value());
    CHECK(!ipc::request("STATUS", "/tmp/" + std::string(200, 'x'), 200).has_value());
}

// ---- helper (installer) -----------------------------------------------------

TEST(helper_state_ready_only_when_versions_match) {
    using awdl::HelperState;
    CHECK(awdl::helper_state(true, "0.2.0", "0.2.0", true) == HelperState::Ready);
    CHECK(awdl::helper_state(true, "0.1.0", "0.2.0", true) == HelperState::Outdated);
    CHECK(awdl::helper_state(true, "", "0.2.0", true) == HelperState::Outdated);  // pre-0.2 daemons send no version
    CHECK(awdl::helper_state(true, "0.3.0", "0.2.0", true) == HelperState::Outdated);
}

TEST(helper_state_when_daemon_unreachable) {
    using awdl::HelperState;
    CHECK(awdl::helper_state(false, "", "0.2.0", true) == HelperState::NotRunning);
    CHECK(awdl::helper_state(false, "", "0.2.0", false) == HelperState::NotInstalled);
}

TEST(applescript_quote_escapes_quotes_and_backslashes) {
    CHECK(awdl::applescript_quote("/Applications/AWDLGuard.app") == "\"/Applications/AWDLGuard.app\"");
    CHECK(awdl::applescript_quote("a\"b") == "\"a\\\"b\"");
    CHECK(awdl::applescript_quote("a\\b") == "\"a\\\\b\"");
    CHECK(awdl::applescript_quote("it's") == "\"it's\"");
}

TEST(install_command_runs_bundled_script_on_bundle) {
    const std::string cmd = awdl::helper_shell_command("/Applications/My Apps/AWDLGuard.app", "install-helper.sh");
    CHECK(cmd ==
          "/bin/bash '/Applications/My Apps/AWDLGuard.app/Contents/Resources/helper/install-helper.sh' "
          "'/Applications/My Apps/AWDLGuard.app'");
    // Single quotes in a path must not break out of the shell quoting.
    CHECK(awdl::helper_shell_command("/tmp/it's.app", "x.sh") ==
          "/bin/bash '/tmp/it'\\''s.app/Contents/Resources/helper/x.sh' '/tmp/it'\\''s.app'");
}

TEST(running_from_disk_image_is_detected) {
    CHECK(awdl::running_from_disk_image("/Volumes/AWDLGuard/AWDLGuard.app"));
    CHECK(awdl::running_from_disk_image(
        "/private/var/folders/x/AppTranslocation/ABC/d/AWDLGuard.app"));
    CHECK(!awdl::running_from_disk_image("/Applications/AWDLGuard.app"));
    CHECK(!awdl::running_from_disk_image("/Users/me/Desktop/AWDLGuard/build/AWDLGuard.app"));
}

// ---- summarize / percentile -------------------------------------------------

TEST(percentile_uses_nearest_rank) {
    CHECK(awdl::percentile({}, 50) == -1);
    CHECK(near(awdl::percentile({30, 10, 20}, 50), 20));
    std::vector<double> v;
    for (int i = 1; i <= 100; ++i) v.push_back(i);
    CHECK(near(awdl::percentile(v, 95), 95));
    CHECK(near(awdl::percentile(v, 100), 100));
    CHECK(near(awdl::percentile(v, 0), 1));
}

TEST(summarize_counts_spikes_above_median_plus_30ms) {
    // median 20 -> spike threshold 50; 51 and 90 are spikes, 50 is not; -1 is lost.
    const auto s = awdl::summarize({20, 20, 20, 50, 51, 90, -1, 20, 20});
    CHECK(s.n == 9);
    CHECK(s.lost == 1);
    CHECK(near(s.p50, 20));
    CHECK(near(s.max, 90));
    CHECK(s.spikes == 2);
    CHECK(near(s.loss, 100.0 / 9));
}

TEST(summarize_without_samples_is_unknown) {
    const auto e = awdl::summarize({});
    CHECK(e.n == 0);
    CHECK(e.avg == -1);
    CHECK(e.p95 == -1);
    CHECK(e.loss == -1);
    CHECK(e.spikes == 0);
}

// ---- minute history ---------------------------------------------------------

TEST(history_groups_samples_by_minute) {
    awdl::MinuteHistory h(1440);
    h.add(10, 6000);   // minute 6000
    h.add(20, 6059);   // same minute
    h.add(-1, 6060);   // next minute, lost
    h.add(40, 6125);   // minute 6120
    const auto b = h.buckets();
    REQUIRE(b.size() == 3);
    CHECK(b[0].start == 6000);
    CHECK(b[0].summary.n == 2);
    CHECK(near(b[0].summary.avg, 15));
    CHECK(b[1].start == 6060);
    CHECK(near(b[1].summary.loss, 100));
    CHECK(b[2].start == 6120);
}

TEST(history_drops_minutes_older_than_capacity) {
    awdl::MinuteHistory h(3);
    for (int m = 0; m < 5; ++m) h.add(m, 60 * m);
    const auto b = h.buckets();
    REQUIRE(b.size() == 3);
    CHECK(b.front().start == 120);
    CHECK(b.back().start == 240);
}

TEST(history_summary_since_covers_raw_samples_of_recent_minutes) {
    awdl::MinuteHistory h(1440);
    h.add(500, 0);  // an old minute, outside the window
    for (int i = 0; i < 19; ++i) h.add(10, 60 + i);
    h.add(90, 125);  // one slow probe in the newest minute
    h.add(-1, 126);
    const auto s = h.summary_since(90);  // rounds down to minute 60
    CHECK(s.n == 21);
    CHECK(s.lost == 1);
    CHECK(near(s.max, 90));
    CHECK(near(s.p50, 10));
    CHECK(near(s.p95, 10));  // exact over raw samples, not an average of minute p95s
    CHECK(s.spikes == 1);
    CHECK(h.summary_since(1000).n == 0);
}

// ---- event log ----------------------------------------------------------------

TEST(event_log_caps_entries_but_keeps_total) {
    awdl::EventLog log(3);
    for (int i = 0; i < 5; ++i) log.add(1000 + i, "interface event");
    CHECK(log.total() == 5);
    REQUIRE(log.events().size() == 3);
    CHECK(log.events().front().t == 1002);
    CHECK(log.events().back().t == 1004);
    CHECK(log.count_since(1003) == 2);
}

// Issue #34: one lost probe in a day is 0.0012% loss; two decimals sent it as 0.
TEST(summary_json_keeps_tiny_loss) {
    awdl::LatencySummary s;
    s.n = 86400;
    s.lost = 1;
    s.loss = 100.0 / 86400.0;
    CHECK(awdl::to_json(s).find("\"loss\":0.0012,") != std::string::npos);
}

// ---- games ----------------------------------------------------------------------

TEST(games_are_recognised_by_process_name) {
    CHECK(awdl::game_for_process("GeForceNOW").value_or("") == "GeForce NOW");
    CHECK(awdl::game_for_process("GeForceNOWStreamer").value_or("") == "GeForce NOW");
    CHECK(awdl::game_for_process("LeagueofLegends").value_or("") == "League of Legends");
    CHECK(awdl::game_for_process("LeagueClient").value_or("") == "League of Legends");
    CHECK(awdl::game_for_process("TFTClient-Mac-Shipping").value_or("") == "Teamfight Tactics");
    CHECK(awdl::game_for_process("steam_osx").value_or("") == "Steam");
    CHECK(awdl::game_for_process("RobloxPlayer").value_or("") == "Roblox");
    CHECK(!awdl::game_for_process("Finder").has_value());
    CHECK(!awdl::game_for_process("geforcenow").has_value());  // exact match
}

// GeForce NOW's container process can keep running for days after the app quits.
TEST(issue_49_geforce_now_container_alone_is_not_playing) {
    CHECK(!awdl::game_for_process("GeForceNOWContainer").has_value());
    CHECK(awdl::games_running({"GeForceNOWContainer", "Finder"}).empty());
}

TEST(games_running_is_unique_and_sorted) {
    const auto g = awdl::games_running({"LeagueClient", "Finder", "LeagueofLegends", "RobloxPlayer"});
    REQUIRE(g.size() == 2);
    CHECK(g[0] == "League of Legends");
    CHECK(g[1] == "Roblox");
}

TEST(session_tracker_starts_and_ends_sessions) {
    awdl::SessionTracker tr(2);
    tr.update({"Roblox"}, 100);
    REQUIRE(tr.active().size() == 1);
    CHECK(tr.active()[0].start == 100);
    tr.add_sample(20);
    tr.add_sample(80);
    tr.add_block();
    tr.update({"Roblox", "Steam"}, 110);
    CHECK(tr.active().size() == 2);
    tr.add_sample(30);  // goes to both
    tr.update({"Steam"}, 120);
    REQUIRE(tr.finished().size() == 1);
    const auto& s = tr.finished().back();
    CHECK(s.name == "Roblox");
    CHECK(s.end == 120);
    CHECK(s.blocks == 1);
    CHECK(s.summary.n == 3);
    tr.update({}, 130);
    tr.update({"Roblox"}, 140);
    tr.update({}, 150);
    CHECK(tr.finished().size() == 2);  // capped
    CHECK(tr.finished().front().name == "Steam");
}

TEST(session_round_trips_through_text) {
    awdl::GameSession s;
    s.name = "League of Legends";
    s.start = 100;
    s.end = 200;
    s.blocks = 3;
    s.summary = awdl::summarize({20, 25, 90});
    const auto back = awdl::parse_session(awdl::serialize_session(s));
    REQUIRE(back.has_value());
    CHECK(back->name == "League of Legends");
    CHECK(back->start == 100);
    CHECK(back->end == 200);
    CHECK(back->blocks == 3);
    CHECK(back->summary.n == 3);
    CHECK(!awdl::parse_session("1 2").has_value());
}

TEST(process_list_includes_this_process) {
    // Not a count: without macOS's own programs (#49) a bare CI runner lists only a few.
    const auto names = awdl::running_process_names();
    CHECK(std::find(names.begin(), names.end(), "unit_tests") != names.end());
}

// Apple's Siri/Spotlight service is called parsecd, like Parsec's: macOS's own programs are never games.
TEST(issue_49_macos_programs_are_not_games) {
    CHECK(awdl::is_macos_program("/System/Library/PrivateFrameworks/CoreParsec.framework/parsecd"));
    CHECK(awdl::is_macos_program("/usr/libexec/trustd"));
    CHECK(awdl::is_macos_program("/usr/sbin/mDNSResponder"));
    CHECK(awdl::is_macos_program("/bin/sleep"));
    CHECK(awdl::is_macos_program("/sbin/launchd"));
    CHECK(!awdl::is_macos_program("/Applications/Parsec.app/Contents/MacOS/parsecd"));
    CHECK(!awdl::is_macos_program("/Applications/GeForceNOW.app/Contents/MacOS/GeForceNOW"));
    CHECK(!awdl::is_macos_program("/usr/local/libexec/awdlguardd"));
    CHECK(!awdl::is_macos_program("/System/Volumes/Data/Applications/Steam.app/Contents/MacOS/steam_osx"));
    CHECK(!awdl::is_macos_program("/opt/homebrew/bin/moonlight"));
    CHECK(!awdl::is_macos_program(""));

    // While /bin/sleep runs it isn't listed; this program, which isn't macOS's, is. Don't
    // use a temporary copy of a program here: deleting it while macOS is still checking its
    // signature crashes syspolicyd, and after a few crashes no program on the Mac can start.
    char path[] = "/bin/sleep", arg[] = "30";
    char* argv[] = {path, arg, nullptr};
    pid_t pid = 0;
    REQUIRE(::posix_spawn(&pid, path, nullptr, nullptr, argv, environ) == 0);
    const auto names = awdl::running_process_names();
    ::kill(pid, SIGKILL);
    ::waitpid(pid, nullptr, 0);
    CHECK(std::find(names.begin(), names.end(), "unit_tests") != names.end());
    CHECK(std::find(names.begin(), names.end(), "sleep") == names.end());
}

// ---- network usage --------------------------------------------------------------

TEST(nettop_parser_reads_last_block) {
    const std::string csv =
        ",bytes_in,bytes_out,\n"
        "launchd.1,0,0,\n"
        "Google Chrome He.4242,999999,999999,\n"
        ",bytes_in,bytes_out,\n"
        "launchd.1,0,0,\n"
        "Google Chrome He.4242,1500,300,\n"
        "com.apple.WebKit.Networking.811,20,10,\n"
        "garbage line\n";
    const auto rows = awdl::parse_nettop(csv);
    REQUIRE(rows.size() == 3);
    CHECK(rows[1].process == "Google Chrome He");
    CHECK(rows[1].pid == 4242);
    CHECK(rows[1].bytes_in == 1500);
    CHECK(rows[1].bytes_out == 300);
    CHECK(rows[2].process == "com.apple.WebKit.Networking");
    CHECK(rows[2].pid == 811);
    CHECK(awdl::parse_nettop("").empty());
}

TEST(net_usage_is_aggregated_per_process_and_sorted_by_traffic) {
    const std::vector<awdl::NetUsage> rows = {
        {"Google Chrome He", 10, 100, 10},
        {"GeForceNOWStream", 20, 5000, 200},
        {"Google Chrome He", 11, 300, 40},
        {"idle", 30, 0, 0},
    };
    const auto agg = awdl::aggregate_by_process(rows);
    REQUIRE(agg.size() == 2);  // processes with no traffic are dropped
    CHECK(agg[0].process == "GeForceNOWStream");
    CHECK(agg[1].process == "Google Chrome He");
    CHECK(agg[1].bytes_in == 400);
    CHECK(agg[1].bytes_out == 50);
    CHECK(agg[1].pid == 11);  // the pid that moved the most, for the app icon
}

TEST(nettop_sample_runs) {
    const auto rows = awdl::sample_net_usage(1);
    REQUIRE(rows.has_value());
    CHECK(!rows->empty());
}

// nettop takes about 5 s however short the sample (macOS 26). A run that is a
// little slower than that must still be read, not reported as a failure.
TEST(nettop_sample_waits_for_a_slow_nettop) {
    char dir[] = "/tmp/awdlg-nettop.XXXXXX";
    REQUIRE(::mkdtemp(dir) != nullptr);
    const std::string fake = std::string(dir) + "/nettop";
    {
        std::ofstream f(fake);
        f << "#!/bin/sh\nsleep 7\nprintf ',bytes_in,bytes_out,\\nGeForceNOWStream.20,5000,200,\\n'\n";
    }
    ::chmod(fake.c_str(), 0755);
    const auto rows = awdl::sample_net_usage(1, fake.c_str());
    ::unlink(fake.c_str());
    ::rmdir(dir);
    REQUIRE(rows.has_value());
    REQUIRE(rows->size() == 1);
    CHECK((*rows)[0].process == "GeForceNOWStream");
    CHECK((*rows)[0].bytes_in == 5000);
}

// ---- Use cases found untested in the December 2026 review -------------------

TEST(summarize_with_only_lost_pings) {
    const auto s = awdl::summarize({-1, -1, -1});
    CHECK(s.n == 3);
    CHECK(s.lost == 3);
    CHECK(near(s.loss, 100));
    CHECK(s.avg < 0 && s.p50 < 0 && s.p95 < 0 && s.max < 0 && s.jitter < 0);
    CHECK(s.spikes == 0);
}

TEST(summarize_measures_jitter_only_between_neighbouring_answers) {
    CHECK(near(awdl::summarize({10, 14, -1, 50, 52}).jitter, 3));  // |14-10| and |52-50|, not 50-14
    CHECK(awdl::summarize({10, -1, 50}).jitter < 0);
}

TEST(history_stays_in_order_when_the_clock_steps_back) {
    awdl::MinuteHistory h(10);
    h.add(10, 6000);
    h.add(20, 3000);  // the clock was set back
    h.add(30, 6061);
    const auto b = h.buckets();
    REQUIRE(b.size() == 2);
    CHECK(b[0].start == 6000);
    CHECK(b[0].summary.n == 2);
    CHECK(b[1].start == 6060);
}

TEST(known_games_list_is_consistent) {
    std::vector<std::string> names, processes;
    for (const auto& g : awdl::known_games()) {
        names.push_back(g.name);
        CHECK(g.kind == "game" || g.kind == "streaming" || g.kind == "launcher");
        CHECK(!g.processes.empty());
        for (const auto& p : g.processes) {
            processes.push_back(p);
            CHECK(awdl::game_for_process(p) == g.name);
        }
        CHECK(awdl::game_kind(g.name) == g.kind);
    }
    for (auto* list : {&names, &processes}) {
        std::sort(list->begin(), list->end());
        CHECK(std::adjacent_find(list->begin(), list->end()) == list->end());  // nothing listed twice
    }
    CHECK(!awdl::game_kind("Solitaire").has_value());
}

TEST(two_games_at_once_have_their_own_sessions) {
    awdl::SessionTracker tr;
    tr.update({"League of Legends", "Roblox"}, 100);
    tr.add_sample(20);
    tr.add_block();
    tr.update({"League of Legends"}, 200);  // Roblox quits
    tr.add_sample(40);
    tr.update({}, 300);
    REQUIRE(tr.finished().size() == 2);
    const auto &roblox = tr.finished()[0], &league = tr.finished()[1];
    CHECK(roblox.name == "Roblox" && roblox.end == 200 && roblox.summary.n == 1);
    CHECK(league.name == "League of Legends" && league.end == 300 && league.summary.n == 2);
    CHECK(roblox.blocks == 1 && league.blocks == 1);
    CHECK(near(league.summary.avg, 30));
}

TEST(restored_sessions_keep_the_newest) {
    std::deque<awdl::GameSession> saved(5);
    for (int i = 0; i < 5; ++i) saved[static_cast<std::size_t>(i)].start = i;
    awdl::SessionTracker tr(3);
    tr.restore_finished(saved);
    REQUIRE(tr.finished().size() == 3);
    CHECK(tr.finished().front().start == 2);
    CHECK(tr.finished().back().start == 4);
}

TEST(incomplete_saved_session_is_rejected) {
    awdl::GameSession s;
    s.name = "Roblox";
    s.start = 100;
    s.end = 200;
    s.summary = awdl::summarize({20, 25});
    const auto line = awdl::serialize_session(s);
    REQUIRE(awdl::parse_session(line).has_value());
    // Cut anywhere before the name, or with a number that isn't one.
    for (std::size_t n = 0; n <= line.size() - s.name.size(); ++n) CHECK(!awdl::parse_session(line.substr(0, n)).has_value());
    CHECK(!awdl::parse_session("gs2" + line.substr(3)).has_value());
    CHECK(!awdl::parse_session("gs1 yesterday" + line.substr(7)).has_value());
}

TEST(net_usage_when_nettop_is_missing_or_says_nothing_useful) {
    CHECK(!awdl::sample_net_usage(1, "/nonexistent/nettop").has_value());
    CHECK(!awdl::sample_net_usage(1, "/usr/bin/true").has_value());  // no output at all
    const auto rows = awdl::sample_net_usage(1, "/bin/echo");        // output, but not nettop's
    REQUIRE(rows.has_value());
    CHECK(rows->empty());
}

namespace {

// A stand-in for the background service: accepts one client and answers with `parts`.
struct FakeService {
    std::string dir, path;
    int listener = -1;
    std::thread thread;

    FakeService(std::vector<std::string> parts, int linger_ms) {
        char tmpl[] = "/tmp/awdlg-ipc.XXXXXX";
        dir = ::mkdtemp(tmpl);
        path = dir + "/s";
        sockaddr_un addr{};
        addr.sun_family = AF_UNIX;
        ::strlcpy(addr.sun_path, path.c_str(), sizeof addr.sun_path);
        listener = ::socket(AF_UNIX, SOCK_STREAM, 0);
        ::bind(listener, reinterpret_cast<const sockaddr*>(&addr), sizeof addr);
        ::listen(listener, 1);
        thread = std::thread([this, parts, linger_ms] {
            const int c = ::accept(listener, nullptr, nullptr);
            for (const auto& p : parts) {
                (void)::write(c, p.data(), p.size());
                std::this_thread::sleep_for(std::chrono::milliseconds(20));
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(linger_ms));
            ::close(c);
        });
    }
    ~FakeService() {
        thread.join();
        ::close(listener);
        ::unlink(path.c_str());
        ::rmdir(dir.c_str());
    }
};

}  // namespace

TEST(ipc_request_joins_a_reply_that_arrives_in_pieces) {
    FakeService s({"{\"ok\":", "true", "}\n"}, 0);
    CHECK(ipc::request("STATUS", s.path, 2000) == std::string("{\"ok\":true}"));
}

TEST(ipc_request_gives_up_on_a_silent_service) {
    FakeService s({}, 600);
    const auto start = std::chrono::steady_clock::now();
    CHECK(!ipc::request("STATUS", s.path, 200).has_value());
    CHECK(std::chrono::steady_clock::now() - start < std::chrono::milliseconds(550));
}

TEST(ipc_request_rejects_a_reply_that_is_cut_short) {
    FakeService s({"{\"ok\":tr"}, 0);
    CHECK(!ipc::request("STATUS", s.path, 2000).has_value());
}

TEST(ipc_request_rejects_a_socket_path_that_is_too_long) {
    CHECK(!ipc::request("STATUS", "/tmp/" + std::string(200, 'x')).has_value());
}

// ---- Bugs found by that review ------------------------------------------------

TEST(ping_without_an_answer_is_lost_after_the_timeout) {
    Pinger p;
    REQUIRE(p.set_target("127.0.0.2"));  // loopback, but no interface has it: nothing answers
    const auto start = std::chrono::steady_clock::now();
    CHECK(p.ping_once(300) == -1);
    const auto took = std::chrono::steady_clock::now() - start;
    CHECK(took >= std::chrono::milliseconds(250));
    CHECK(took < std::chrono::seconds(3));
    // The next target is unaffected by the ping that never came back.
    REQUIRE(p.set_target("127.0.0.1"));
    CHECK(p.ping_once(1000) >= 0);
}

// macOS hands every program the replies to everyone's pings.
TEST(ping_ignores_replies_to_other_programs) {
    Pinger silent, other;  // both start at the same sequence number, as two programs may
    REQUIRE(silent.set_target("127.0.0.2"));
    REQUIRE(other.set_target("127.0.0.1"));
    double unanswered = 0;
    std::thread waiting([&] { unanswered = silent.ping_once(500); });
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    CHECK(other.ping_once(400) >= 0);
    waiting.join();
    CHECK(unanswered == -1);
}

TEST(blocks_are_counted_beyond_the_events_kept) {
    awdl::EventLog log(3);
    for (int i = 0; i < 1500; ++i) log.add(200000 + i, "interface event");
    CHECK(log.events().size() == 3);
    CHECK(log.count_since(200000) == 1500);
    CHECK(log.count_since(200000 + 1000) == 500);
    log.add(200000 + 26 * 3600, "interface event");  // the next day: yesterday's no longer matter
    CHECK(log.count_since(200000 + 24 * 3600) == 1);
}

// A name that isn't text, or a number no session can have, would make the app reject the whole list.
TEST(damaged_saved_session_is_rejected) {
    awdl::GameSession s;
    s.name = "Roblox";
    s.start = 1000;
    s.end = 1600;
    s.summary = awdl::summarize({20, 25});
    const auto accepted = [](const awdl::GameSession& x) { return awdl::parse_session(awdl::serialize_session(x)).has_value(); };
    CHECK(accepted(s));
    auto bad = s;
    bad.name = "Rob\xff\xfelox";
    CHECK(!accepted(bad));
    bad = s;
    bad.end = std::numeric_limits<std::time_t>::max();
    CHECK(!accepted(bad));
    bad = s;
    bad.start = -5;
    CHECK(!accepted(bad));
    bad = s;
    bad.blocks = std::numeric_limits<std::uint64_t>::max();
    CHECK(!accepted(bad));
    bad = s;
    bad.summary.n = std::numeric_limits<std::size_t>::max();
    CHECK(!accepted(bad));
    // The clock was set back while playing: odd, but real.
    bad = s;
    bad.end = 900;
    CHECK(accepted(bad));
}

// The Mac starts before its network: the target's name can't be looked up yet.
TEST(ping_target_is_looked_up_again_until_it_is_found) {
    int lookups = 0;
    Pinger p(PingTime::now, [&](const std::string& host, sockaddr_in& address, std::string* err) {
        CHECK(host == "game.example");
        if (++lookups < 3) return false;
        return Pinger::resolve("127.0.0.1", address, err);
    });
    CHECK(!p.set_target("game.example"));
    CHECK(p.ping_once(1000) == -1);  // still unknown: a lost ping, as before
    CHECK(p.ping_once(1000) >= 0);   // found
    CHECK(p.ping_once(1000) >= 0);
    CHECK(lookups == 3);             // and not looked up again
}

TEST(replace_file_keeps_the_old_file_when_it_fails) {
    char dir[] = "/tmp/awdlg-files.XXXXXX";
    REQUIRE(::mkdtemp(dir) != nullptr);
    const std::string base = dir, path = base + "/new folder/config";
    const auto contents = [&] {
        std::ifstream in(path);
        std::stringstream text;
        text << in.rdbuf();
        return text.str();
    };
    CHECK(awdl::replace_file(path, "one\n"));
    CHECK(awdl::replace_file(path, "two\n"));
    CHECK(contents() == "two\n");
    if (::geteuid() != 0) {
        ::chmod((base + "/new folder").c_str(), 0555);
        CHECK(!awdl::replace_file(path, "three\n"));
        CHECK(contents() == "two\n");
        ::chmod((base + "/new folder").c_str(), 0755);
    }
    std::filesystem::remove_all(base);
}

// ---- The daemon's replies ------------------------------------------------------

TEST(json_object_writes_each_kind_of_value) {
    CHECK(awdl::JsonObject().str() == "{}");
    CHECK(awdl::JsonObject().add("a", true).add("b", 3).add("c", -1.0).add("d", 0.00125, 4).add("e", "x\"y").raw("f", "[1]").str() ==
          "{\"a\":true,\"b\":3,\"c\":-1.00,\"d\":0.0013,\"e\":\"x\\\"y\",\"f\":[1]}");
    CHECK(awdl::json_array(std::vector<int>{}, [](int i) { return std::to_string(i); }) == "[]");
    CHECK(awdl::json_array(std::vector<int>{1, 2}, [](int i) { return std::to_string(i); }) == "[1,2]");
}

TEST(status_reply_is_complete) {
    awdl::Recorder r;
    r.games({"Roblox"}, 5000);
    r.ping(10, 5000);
    r.ping(-1, 5001);
    r.ping(20.5, 5002);
    r.blocked("interface event", 5003);
    const auto reply = awdl::status_reply(
        {.version = "9.9.9", .config = {false, "example.com"}, .interface_up = 0, .started = 4000, .error = "e\"1", .command_error = "c"}, r, 5010);
    CHECK(reply ==
          "{\"ok\":true,\"version\":\"9.9.9\",\"guard\":false,\"awdl\":\"down\",\"blocks\":1,\"last_block\":5003,\"uptime\":1010,"
          "\"target\":\"example.com\",\"error\":\"e\\\"1\",\"command_error\":\"c\",\"blocks_today\":1,\"games\":[\"Roblox\"],"
          "\"stats\":{\"last\":20.50,\"avg\":15.25,\"min\":10.00,\"max\":20.50,\"jitter\":-1.00,\"loss\":33.33},"
          "\"samples\":[10.00,-1.00,20.50],"
          "\"summary\":{\"n\":3,\"lost\":1,\"avg\":15.25,\"p50\":10.00,\"p95\":20.50,\"max\":20.50,\"jitter\":-1.00,\"loss\":33.3333,\"spikes\":0}}");
}

TEST(status_reply_covers_the_newest_two_minutes) {
    awdl::Recorder r;
    for (int i = 0; i < 400; ++i) r.ping(i < 340 ? 100 : 10, 6000 + i);
    CHECK(r.recent_pings().size() == 300);
    const auto reply = awdl::status_reply({}, r, 6400);
    CHECK(reply.find("\"summary\":{\"n\":120,") != std::string::npos);
    CHECK(reply.find("\"stats\":{\"last\":10.00,\"avg\":10.00,") != std::string::npos);  // the last minute
    r.clear_recent_pings();
    CHECK(awdl::status_reply({}, r, 6400).find("\"samples\":[],") != std::string::npos);
}

TEST(events_reply_has_the_newest_200) {
    awdl::EventLog log;
    for (int i = 0; i < 250; ++i) log.add(1'800'000'000 + i, i == 249 ? "periodic check" : "interface event");
    const auto reply = awdl::events_reply(log, 1'800'000'300);
    CHECK(reply.rfind("{\"ok\":true,\"total\":250,\"today\":", 0) == 0);
    CHECK(reply.find("\"events\":[{\"t\":1800000050,\"reason\":\"interface event\"},") != std::string::npos);
    CHECK(reply.ends_with("{\"t\":1800000249,\"reason\":\"periodic check\"}]}"));
}

TEST(midnight_is_found_on_days_when_the_clock_changes) {
    const char* old = std::getenv("TZ");
    const std::string saved = old ? old : "";
    ::setenv("TZ", "Europe/Berlin", 1);
    ::tzset();
    CHECK(awdl::local_midnight(1774789200) == 1774738800);  // 29 Mar 2026 15:00 CEST -> 00:00 CET, an hour less in between
    CHECK(awdl::local_midnight(1792936800) == 1792879200);  // 25 Oct 2026 15:00 CET -> 00:00 CEST, an hour more
    CHECK(awdl::local_midnight(1774738800) == 1774738800);  // midnight itself
    if (old) ::setenv("TZ", saved.c_str(), 1);
    else ::unsetenv("TZ");
    ::tzset();
}

int main(int argc, char** argv) { return t::run_all(argc, argv); }
