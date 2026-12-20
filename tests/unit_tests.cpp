// Unit tests for the C++ core. No root and no network needed (pings go to 127.0.0.1).

#include "awdl.hpp"
#include "config.hpp"
#include "helper.hpp"
#include "ipc.hpp"
#include "pinger.hpp"
#include "stats.hpp"
#include "test.hpp"

#include <unistd.h>

#include <cmath>
#include <cstdlib>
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

int main(int argc, char** argv) { return t::run_all(argc, argv); }
