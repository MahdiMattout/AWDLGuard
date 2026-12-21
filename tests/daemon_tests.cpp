// Black-box tests: run the real awdlguardd binary on a temporary socket and
// config file, and drive it through the same line protocol the app uses.
// They need no root; anything that would need root is checked as "refused".

#include "awdl.hpp"
#include "games.hpp"
#include "ipc.hpp"
#include "procs.hpp"
#include "test.hpp"

#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <optional>
#include <sstream>
#include <string>
#include <thread>

#ifndef AWDLGUARDD_PATH
#error "AWDLGUARDD_PATH must point at the awdlguardd binary"
#endif
#ifndef FAKE_GAME_PATH
#error "FAKE_GAME_PATH must point at the fake game binary (awdlguard-test-game)"
#endif

extern char** environ;

namespace {

using namespace std::chrono_literals;

struct TempDir {
    std::string path;
    TempDir() {
        char tmpl[] = "/tmp/awdlg-test.XXXXXX";  // short: Unix socket paths max out at 104 bytes
        path = ::mkdtemp(tmpl);
    }
    ~TempDir() {
        std::error_code ec;
        std::filesystem::remove_all(path, ec);
    }
    std::string file(const std::string& name) const { return path + "/" + name; }
};

class Daemon {
public:
    Daemon(std::string sock, std::string conf, std::string log)
        : sock_(std::move(sock)), conf_(std::move(conf)), log_(std::move(log)) {}
    ~Daemon() {
        if (pid_ > 0) {
            ::kill(pid_, SIGKILL);
            ::waitpid(pid_, nullptr, 0);
        }
    }

    // Starts the daemon and waits until it answers STATUS.
    bool start() {
        posix_spawn_file_actions_t fa;
        posix_spawn_file_actions_init(&fa);
        posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
        posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, log_.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0644);
        const char* argv[] = {AWDLGUARDD_PATH, "--socket", sock_.c_str(), "--config", conf_.c_str(), nullptr};
        const int rc = ::posix_spawn(&pid_, AWDLGUARDD_PATH, &fa, nullptr, const_cast<char**>(argv), environ);
        posix_spawn_file_actions_destroy(&fa);
        if (rc != 0) return false;
        for (int i = 0; i < 100; ++i) {
            if (ipc::request("STATUS", sock_)) return true;
            std::this_thread::sleep_for(50ms);
        }
        return false;
    }

    // SIGTERM, then the exit status (or -1 if it did not exit within 5 s).
    int stop() {
        if (pid_ <= 0) return -1;
        ::kill(pid_, SIGTERM);
        for (int i = 0; i < 100; ++i) {
            int status = 0;
            if (::waitpid(pid_, &status, WNOHANG) == pid_) {
                pid_ = -1;
                return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
            }
            std::this_thread::sleep_for(50ms);
        }
        return -1;
    }

    std::string send(const std::string& line) {
        return ipc::request(line, sock_, 10000).value_or("");
    }

private:
    std::string sock_, conf_, log_;
    pid_t pid_ = -1;
};

// Raw value of a top-level or nested scalar JSON field ("key":value). String
// values come back without quotes. Enough for the daemon's flat output.
std::string field(const std::string& json, const std::string& key) {
    const std::string k = "\"" + key + "\":";
    const auto p = json.find(k);
    if (p == std::string::npos) return "<missing>";
    auto v = p + k.size();
    if (json[v] == '"') {
        const auto end = json.find('"', v + 1);
        return json.substr(v + 1, end - v - 1);
    }
    const auto end = json.find_first_of(",}]", v);
    return json.substr(v, end - v);
}

std::string samples(const std::string& json) {
    const auto p = json.find("\"samples\":[");
    if (p == std::string::npos) return "<missing>";
    const auto start = p + 11;
    return json.substr(start, json.find(']', start) - start);
}

std::string read_file(const std::string& path) {
    std::ifstream in(path);
    std::stringstream ss;
    ss << in.rdbuf();
    return ss.str();
}

void write_file(const std::string& path, const std::string& text) {
    std::ofstream(path) << text;
}

// Text of the JSON object or array that follows "key": (brackets balanced).
std::string section(const std::string& json, const std::string& key) {
    const std::string k = "\"" + key + "\":";
    const auto p = json.find(k);
    if (p == std::string::npos) return "<missing>";
    const auto start = p + k.size();
    const char open = json[start];
    const char close = open == '{' ? '}' : open == '[' ? ']' : 0;
    if (!close) return "<not an object>";
    int depth = 0;
    for (auto i = start; i < json.size(); ++i) {
        if (json[i] == open) ++depth;
        else if (json[i] == close && --depth == 0) return json.substr(start, i - start + 1);
    }
    return "<unbalanced>";
}

// Sends cmd every 100 ms until pred(reply) holds or timeout_ms passes.
template <typename Pred>
std::string wait_for(Daemon& d, const std::string& cmd, Pred pred, int timeout_ms) {
    std::string r;
    for (int waited = 0; waited <= timeout_ms; waited += 100) {
        r = d.send(cmd);
        if (pred(r)) break;
        std::this_thread::sleep_for(100ms);
    }
    return r;
}

pid_t spawn(const char* path, const char* arg) {
    pid_t pid = -1;
    const char* argv[] = {path, arg, nullptr};
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    const int rc = ::posix_spawn(&pid, path, &fa, nullptr, const_cast<char**>(argv), environ);
    posix_spawn_file_actions_destroy(&fa);
    return rc == 0 ? pid : -1;
}

// Numeric field value, or -1 if it is missing or not a number (never throws).
double num(const std::string& raw) {
    char* end = nullptr;
    const double v = std::strtod(raw.c_str(), &end);
    return (end == raw.c_str()) ? -1 : v;
}

struct Fixture {
    TempDir dir;
    Daemon daemon{dir.file("s.sock"), dir.file("config"), dir.file("daemon.log")};
};

}  // namespace

TEST(status_reports_defaults_when_no_config) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("STATUS");
    CHECK(field(st, "ok") == "true");
    CHECK(field(st, "guard") == "true");
    CHECK(field(st, "target") == "1.1.1.1");
    CHECK(field(st, "command_error") == "");
    const auto awdl = field(st, "awdl");
    CHECK(awdl == "up" || awdl == "down" || awdl == "missing");
    CHECK(field(st, "blocks") == "0");
    CHECK(field(st, "last_block") == "0");
    CHECK(field(st, "loss") != "<missing>");
    CHECK(samples(st) != "<missing>");
}

TEST(status_accepts_crlf_line_endings) {
    Fixture f;
    REQUIRE(f.daemon.start());
    CHECK(field(f.daemon.send("STATUS\r"), "ok") == "true");
}

TEST(unknown_command_is_reported) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("REBOOT");
    CHECK(field(st, "ok") == "true");
    CHECK(field(st, "command_error") == "unknown command");
}

TEST(invalid_target_is_rejected_and_target_unchanged) {
    Fixture f;
    REQUIRE(f.daemon.start());
    for (const std::string& bad : {std::string("bad host!"), std::string("evil;rm"), std::string("a:b"), std::string(300, 'a')}) {
        const auto st = f.daemon.send("TARGET " + bad);
        CHECK(field(st, "command_error") == "invalid host name");
        CHECK(field(st, "target") == "1.1.1.1");
    }
}

TEST(unresolvable_target_is_rejected) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("TARGET does-not-exist.invalid");
    CHECK(field(st, "command_error").rfind("cannot resolve does-not-exist.invalid", 0) == 0);
    CHECK(field(st, "target") == "1.1.1.1");
}

TEST(set_target_is_applied_and_persisted) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("TARGET localhost");
    CHECK(field(st, "command_error") == "");
    CHECK(field(st, "target") == "localhost");
    CHECK(read_file(f.dir.file("config")).find("target=localhost\n") != std::string::npos);
}

TEST(guard_toggle_is_persisted_across_restart) {
    Fixture f;
    REQUIRE(f.daemon.start());
    CHECK(field(f.daemon.send("GUARD OFF"), "guard") == "false");
    CHECK(read_file(f.dir.file("config")).find("guard=0\n") != std::string::npos);
    f.daemon.send("TARGET 127.0.0.1");
    CHECK(f.daemon.stop() == 0);

    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("STATUS");
    CHECK(field(st, "guard") == "false");
    CHECK(field(st, "target") == "127.0.0.1");
    CHECK(field(f.daemon.send("GUARD ON"), "guard") == "true");
    CHECK(read_file(f.dir.file("config")).find("guard=1\n") != std::string::npos);
}

TEST(config_file_is_loaded_at_startup) {
    Fixture f;
    write_file(f.dir.file("config"), "guard=0\ntarget=localhost\n");
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("STATUS");
    CHECK(field(st, "guard") == "false");
    CHECK(field(st, "target") == "localhost");
}

TEST(invalid_target_in_config_is_ignored) {
    Fixture f;
    write_file(f.dir.file("config"), "junk line\ntarget=bad host\nguard=1\n");
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("STATUS");
    CHECK(field(st, "guard") == "true");
    CHECK(field(st, "target") == "1.1.1.1");
}

TEST(pings_target_and_reports_samples) {
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    std::string st;
    for (int i = 0; i < 60; ++i) {  // up to 6 s
        st = f.daemon.send("STATUS");
        if (!samples(st).empty() && std::stod(field(st, "last")) >= 0) break;
        std::this_thread::sleep_for(100ms);
    }
    REQUIRE(!samples(st).empty());
    CHECK(std::stod(field(st, "last")) >= 0);
    CHECK(std::stod(field(st, "avg")) >= 0);
    CHECK(std::stod(field(st, "loss")) == 0);
}

TEST(non_root_cannot_take_awdl_down_and_says_so) {
    if (::geteuid() == 0) SKIP("running as root");
    if (awdl::is_up(awdl::kInterface) != 1) SKIP("awdl0 is not up on this machine");
    Fixture f;
    REQUIRE(f.daemon.start());
    std::string st;
    for (int i = 0; i < 30; ++i) {
        st = f.daemon.send("STATUS");
        if (!field(st, "error").empty()) break;
        std::this_thread::sleep_for(100ms);
    }
    CHECK(field(st, "error").rfind("cannot bring awdl0 down", 0) == 0);
    CHECK(field(st, "awdl") == "up");
    CHECK(field(st, "blocks") == "0");
}

TEST(sigterm_exits_cleanly_and_removes_socket) {
    Fixture f;
    REQUIRE(f.daemon.start());
    CHECK(f.daemon.stop() == 0);
    struct stat sb{};
    CHECK(::stat(f.dir.file("s.sock").c_str(), &sb) != 0);
}

TEST(status_reports_daemon_version) {
    Fixture f;
    REQUIRE(f.daemon.start());
    CHECK(field(f.daemon.send("STATUS"), "version") == AWDLGUARD_VERSION);
}

TEST(version_flag_prints_version) {
    FILE* p = ::popen(AWDLGUARDD_PATH " --version", "r");
    REQUIRE(p != nullptr);
    char buf[128] = {};
    const size_t n = std::fread(buf, 1, sizeof buf - 1, p);
    const int rc = ::pclose(p);
    CHECK(rc == 0);
    CHECK(std::string(buf, n) == std::string("awdlguardd ") + AWDLGUARD_VERSION + "\n");
}

TEST(status_includes_dashboard_fields) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto st = f.daemon.send("STATUS");
    CHECK(field(st, "blocks_today") == "0");
    CHECK(field(section(st, "abtest"), "phase") == "idle");
    CHECK(section(st, "games").rfind("[", 0) == 0);  // names of games running on this machine
}

TEST(status_summarizes_reported_samples) {
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    const auto st = wait_for(f.daemon, "STATUS", [](const std::string& r) {
        return num(field(section(r, "summary"), "n")) >= 2;
    }, 5000);
    const auto summary = section(st, "summary");
    CHECK(num(field(summary, "n")) >= 2);
    CHECK(num(field(summary, "p50")) >= 0);
    CHECK(num(field(summary, "p95")) >= num(field(summary, "p50")));
    CHECK(field(summary, "spikes") != "<missing>");
}

TEST(history_reports_per_minute_buckets) {
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    const auto h = wait_for(f.daemon, "HISTORY", [](const std::string& r) {
        return section(r, "minutes") != "[]" && field(r, "n") != "0";
    }, 6000);
    CHECK(field(h, "ok") == "true");
    const auto minutes = section(h, "minutes");
    REQUIRE(minutes.size() > 2);
    CHECK(num(field(minutes, "t")) > 0);
    CHECK(static_cast<long>(num(field(minutes, "t"))) % 60 == 0);
    CHECK(num(field(minutes, "n")) >= 1);
    CHECK(field(minutes, "p95") != "<missing>");
    CHECK(field(minutes, "spikes") != "<missing>");
    CHECK(num(field(section(h, "last_hour"), "n")) >= 1);
    CHECK(num(field(section(h, "last_day"), "n")) >= 1);
}

TEST(events_are_empty_when_nothing_was_blocked) {
    if (::geteuid() == 0) SKIP("running as root: blocks really happen");
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto e = f.daemon.send("EVENTS");
    CHECK(field(e, "ok") == "true");
    CHECK(field(e, "total") == "0");
    CHECK(field(e, "today") == "0");
    CHECK(section(e, "events") == "[]");
}

TEST(abtest_runs_both_phases_and_persists_result) {
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    const auto started = f.daemon.send("ABTEST START 2");
    CHECK(field(started, "command_error") == "");
    CHECK(field(section(started, "abtest"), "phase") == "allow");
    CHECK(field(section(started, "abtest"), "seconds") == "2");

    const auto blocking = wait_for(f.daemon, "STATUS", [](const std::string& r) {
        return field(section(r, "abtest"), "phase") == "block";
    }, 5000);
    CHECK(field(section(blocking, "abtest"), "phase") == "block");

    const auto done = wait_for(f.daemon, "STATUS", [](const std::string& r) {
        return field(section(r, "abtest"), "phase") == "idle";
    }, 6000);
    CHECK(field(section(done, "abtest"), "phase") == "idle");
    CHECK(field(done, "guard") == "true");  // user's setting is back

    const auto res = f.daemon.send("ABTEST RESULTS");
    const auto results = section(res, "results");
    REQUIRE(results.size() > 2);
    CHECK(field(results, "seconds") == "2");
    CHECK(num(field(section(results, "allow"), "n")) >= 1);
    CHECK(num(field(section(results, "block"), "n")) >= 1);

    CHECK(f.daemon.stop() == 0);
    REQUIRE(f.daemon.start());
    CHECK(section(f.daemon.send("ABTEST RESULTS"), "results") == results);
}

// Issue #14: during the test's blocked phase, switching the guard off must not
// bring awdl0 up (that would spoil the measurement); the test decides until it
// ends. Without root, an attempt to bring awdl0 up shows as "cannot bring awdl0 up".
TEST(guard_off_during_abtest_block_phase_leaves_awdl_down) {
    if (::geteuid() == 0) SKIP("running as root");
    if (awdl::is_up(awdl::kInterface) != 0) SKIP("awdl0 is not down on this machine");
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    CHECK(field(f.daemon.send("ABTEST START 3"), "command_error") == "");
    const auto blocking = wait_for(f.daemon, "STATUS", [](const std::string& r) {
        return field(section(r, "abtest"), "phase") == "block";
    }, 6000);
    REQUIRE(field(section(blocking, "abtest"), "phase") == "block");

    const auto st = f.daemon.send("GUARD OFF");
    CHECK(field(st, "guard") == "false");
    CHECK(field(st, "error") == "");
    CHECK(field(section(st, "abtest"), "phase") == "block");
}

// Issue #23: both phases must ping the same target, so it can't change mid-test.
TEST(target_cannot_change_during_abtest) {
    Fixture f;
    REQUIRE(f.daemon.start());
    f.daemon.send("TARGET 127.0.0.1");
    CHECK(field(f.daemon.send("ABTEST START 30"), "command_error") == "");
    const auto st = f.daemon.send("TARGET localhost");
    CHECK(field(st, "command_error") == "cancel the A/B test or let it finish before changing the target");
    CHECK(field(st, "target") == "127.0.0.1");
    CHECK(read_file(f.dir.file("config")).find("target=127.0.0.1\n") != std::string::npos);

    f.daemon.send("ABTEST CANCEL");
    const auto after = f.daemon.send("TARGET localhost");
    CHECK(field(after, "command_error") == "");
    CHECK(field(after, "target") == "localhost");
}

TEST(abtest_rejects_bad_input) {
    Fixture f;
    REQUIRE(f.daemon.start());
    for (const std::string& bad : {std::string("ABTEST START 0"), std::string("ABTEST START 1000"),
                                   std::string("ABTEST START abc"), std::string("ABTEST START")}) {
        CHECK(field(f.daemon.send(bad), "command_error") == "test length must be 2-300 seconds");
    }
    CHECK(field(f.daemon.send("ABTEST FOO"), "command_error") == "unknown command");
}

TEST(abtest_cannot_start_twice_and_can_be_cancelled) {
    Fixture f;
    REQUIRE(f.daemon.start());
    CHECK(field(f.daemon.send("ABTEST START 30"), "command_error") == "");
    CHECK(field(f.daemon.send("ABTEST START 30"), "command_error") == "a test is already running");
    const auto st = f.daemon.send("ABTEST CANCEL");
    CHECK(field(section(st, "abtest"), "phase") == "idle");
    CHECK(field(st, "guard") == "true");
    CHECK(section(f.daemon.send("ABTEST RESULTS"), "results") == "[]");
}

// The installed helper sees every process on the Mac, test runs included.
TEST(issue_51_test_game_is_unknown_to_a_normal_helper) {
    CHECK(!awdl::game_for_process(FAKE_GAME_NAME).has_value());
    CHECK(awdl::games_running({FAKE_GAME_NAME}).empty());
}

TEST(games_detects_running_game_and_records_session) {
    ::setenv("AWDLGUARD_TEST_GAME", FAKE_GAME_NAME, 1);  // inherited by the helper started below
    Fixture f;
    const bool started = f.daemon.start();
    ::unsetenv("AWDLGUARD_TEST_GAME");
    REQUIRE(started);
    const pid_t game = spawn(FAKE_GAME_PATH, "30");
    REQUIRE(game > 0);
    const auto running = wait_for(f.daemon, "GAMES", [](const std::string& r) {
        return section(r, "active").find("\"Test Game\"") != std::string::npos;
    }, 6000);
    CHECK(section(running, "active").find("\"name\":\"Test Game\"") != std::string::npos);
    CHECK(section(f.daemon.send("STATUS"), "games").find("\"Test Game\"") != std::string::npos);

    ::kill(game, SIGKILL);
    ::waitpid(game, nullptr, 0);
    const auto ended = wait_for(f.daemon, "GAMES", [](const std::string& r) {
        return section(r, "sessions").find("\"Test Game\"") != std::string::npos;
    }, 6000);
    CHECK(section(ended, "active").find("\"Test Game\"") == std::string::npos);
    const auto sessions = section(ended, "sessions");
    CHECK(sessions.find("\"name\":\"Test Game\"") != std::string::npos);
    CHECK(num(field(sessions, "start")) > 0);
    CHECK(num(field(sessions, "end")) >= num(field(sessions, "start")));
}

int main(int argc, char** argv) { return t::run_all(argc, argv); }
