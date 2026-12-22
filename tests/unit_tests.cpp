// Unit tests for the C++ core. No root and no network needed (pings go to 127.0.0.1).

#include "abtest.hpp"
#include "awdl.hpp"
#include "config.hpp"
#include "events.hpp"
#include "games.hpp"
#include "helper.hpp"
#include "history.hpp"
#include "ipc.hpp"
#include "netusage.hpp"
#include "pinger.hpp"
#include "procs.hpp"
#include "stats.hpp"
#include "test.hpp"

#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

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

TEST(summarize_with_explicit_threshold_and_empty_input) {
    const auto s = awdl::summarize({10, 40, 100}, 35);
    CHECK(s.spikes == 2);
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

// ---- A/B test -----------------------------------------------------------------

TEST(abtest_runs_allow_then_block_then_reports) {
    using clock = std::chrono::steady_clock;
    using std::chrono::seconds;
    awdl::AbTest ab;
    const auto t0 = clock::now();
    CHECK(ab.phase() == awdl::AbTest::Phase::Idle);
    REQUIRE(ab.start(t0, 10));
    CHECK(!ab.start(t0, 10));  // already running
    CHECK(ab.phase() == awdl::AbTest::Phase::Allow);
    CHECK(ab.remaining(t0) == 20);

    for (double v : {20.0, 90.0, 20.0, 20.0, -1.0}) ab.add_sample(v);  // AWDL allowed
    CHECK(!ab.tick(t0 + seconds(9), 0).has_value());
    CHECK(!ab.tick(t0 + seconds(10), 0).has_value());
    CHECK(ab.phase() == awdl::AbTest::Phase::Block);
    for (double v : {20.0, 21.0, 20.0, 19.0}) ab.add_sample(v);  // AWDL blocked

    const auto r = ab.tick(t0 + seconds(20), 777);
    REQUIRE(r.has_value());
    CHECK(ab.phase() == awdl::AbTest::Phase::Idle);
    CHECK(r->when == 777);
    CHECK(r->seconds == 10);
    CHECK(r->allow.n == 5);
    CHECK(r->allow.lost == 1);
    CHECK(r->block.n == 4);
    // Spikes for both phases use the blocked phase's median (20) + 30 ms.
    CHECK(r->allow.spikes == 1);
    CHECK(r->block.spikes == 0);
    CHECK(r->allow.avg > r->block.avg);
}

// Issue #29: after sleep, one late tick finds both phases over; the blocked
// phase never ran, so there is nothing to compare and no result is saved.
TEST(abtest_with_an_empty_phase_gives_no_result) {
    using clock = std::chrono::steady_clock;
    using std::chrono::seconds;
    awdl::AbTest ab;
    const auto t0 = clock::now();
    REQUIRE(ab.start(t0, 10));
    for (double v : {20.0, 21.0, 22.0}) ab.add_sample(v);  // AWDL allowed, then the Mac sleeps
    CHECK(!ab.tick(t0 + seconds(3600), 0).has_value());
    CHECK(ab.phase() == awdl::AbTest::Phase::Idle);

    REQUIRE(ab.start(t0, 10));  // no pings at all while allowed
    CHECK(!ab.tick(t0 + seconds(10), 0).has_value());
    CHECK(ab.phase() == awdl::AbTest::Phase::Block);
    ab.add_sample(20.0);
    CHECK(!ab.tick(t0 + seconds(20), 0).has_value());
    CHECK(ab.phase() == awdl::AbTest::Phase::Idle);
}

TEST(abtest_rejects_bad_durations_and_can_cancel) {
    awdl::AbTest ab;
    const auto t0 = std::chrono::steady_clock::now();
    CHECK(!ab.start(t0, awdl::AbTest::kMinSeconds - 1));
    CHECK(!ab.start(t0, awdl::AbTest::kMaxSeconds + 1));
    REQUIRE(ab.start(t0, 5));
    ab.cancel();
    CHECK(ab.phase() == awdl::AbTest::Phase::Idle);
    CHECK(!ab.tick(t0 + std::chrono::seconds(60), 0).has_value());
}

TEST(abtest_result_round_trips_through_text) {
    awdl::AbResult r;
    r.when = 1700000000;
    r.seconds = 60;
    r.allow = awdl::summarize({20, 80, 25, -1});
    r.block = awdl::summarize({20, 21, 22});
    const auto back = awdl::parse_ab_result(awdl::serialize_ab_result(r));
    REQUIRE(back.has_value());
    CHECK(back->when == r.when);
    CHECK(back->seconds == 60);
    CHECK(back->allow.n == 4);
    CHECK(back->allow.lost == 1);
    CHECK(near(back->allow.p95, r.allow.p95));
    CHECK(back->block.spikes == r.block.spikes);
    CHECK(!awdl::parse_ab_result("garbage").has_value());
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

    // A running copy of /bin/sleep is listed under its own name, the original isn't.
    char dir[] = "/tmp/awdlguard-procs-XXXXXX";
    REQUIRE(::mkdtemp(dir) != nullptr);
    const std::string copy = std::string(dir) + "/awdlg_issue49";
    REQUIRE(std::system(("cp /bin/sleep " + copy).c_str()) == 0);
    pid_t system_pid = 0, copy_pid = 0;
    char arg[] = "30";
    char sys_path[] = "/bin/sleep";
    char* sys_argv[] = {sys_path, arg, nullptr};
    char* copy_argv[] = {const_cast<char*>(copy.c_str()), arg, nullptr};
    REQUIRE(::posix_spawn(&system_pid, sys_path, nullptr, nullptr, sys_argv, environ) == 0);
    REQUIRE(::posix_spawn(&copy_pid, copy.c_str(), nullptr, nullptr, copy_argv, environ) == 0);
    const auto names = awdl::running_process_names();
    ::kill(system_pid, SIGKILL);
    ::kill(copy_pid, SIGKILL);
    ::waitpid(system_pid, nullptr, 0);
    ::waitpid(copy_pid, nullptr, 0);
    std::remove(copy.c_str());
    ::rmdir(dir);
    CHECK(std::find(names.begin(), names.end(), "awdlg_issue49") != names.end());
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

int main(int argc, char** argv) { return t::run_all(argc, argv); }
