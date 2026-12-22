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
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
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
#include <utility>
#include <vector>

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

// The A/B test went away with the Ping Saved page: nothing may let AWDL up behind the guard's back.
TEST(there_is_no_ab_test) {
    Fixture f;
    REQUIRE(f.daemon.start());
    for (const std::string& cmd : {std::string("ABTEST START 2"), std::string("ABTEST CANCEL"), std::string("ABTEST RESULTS")}) {
        const auto st = f.daemon.send(cmd);
        CHECK(field(st, "command_error") == "unknown command");
        CHECK(section(st, "abtest") == "<missing>");
    }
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

// ---- Use cases found untested in the December 2026 review -------------------

namespace {

int connect_to(const std::string& path) {
    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;
    ::strlcpy(addr.sun_path, path.c_str(), sizeof addr.sun_path);
    const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    if (::connect(fd, reinterpret_cast<const sockaddr*>(&addr), sizeof addr) != 0) {
        ::close(fd);
        return -1;
    }
    const int on = 1;
    ::setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    return fd;
}

// Runs awdlguardd with these arguments and returns its exit status and output.
std::pair<int, std::string> run_daemon(std::vector<std::string> args) {
    TempDir dir;
    const auto out = dir.file("out");
    std::vector<const char*> argv{AWDLGUARDD_PATH};
    for (const auto& a : args) argv.push_back(a.c_str());
    argv.push_back(nullptr);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, out.c_str(), O_WRONLY | O_CREAT, 0644);
    posix_spawn_file_actions_adddup2(&fa, STDOUT_FILENO, STDERR_FILENO);
    pid_t pid = -1;
    const int rc = ::posix_spawn(&pid, AWDLGUARDD_PATH, &fa, nullptr, const_cast<char**>(argv.data()), environ);
    posix_spawn_file_actions_destroy(&fa);
    if (rc != 0) return {-1, ""};
    int status = 0;
    ::waitpid(pid, &status, 0);
    return {WIFEXITED(status) ? WEXITSTATUS(status) : -1, read_file(out)};
}

}  // namespace

TEST(silent_and_broken_clients_dont_block_others) {
    Fixture f;
    REQUIRE(f.daemon.start());
    const auto path = f.dir.file("s.sock");
    const int silent = connect_to(path), half = connect_to(path), gone = connect_to(path), endless = connect_to(path);
    REQUIRE(silent >= 0 && half >= 0 && gone >= 0 && endless >= 0);
    (void)::write(half, "STA", 3);  // never finishes its line
    (void)::write(gone, "STATUS\n", 7);
    ::close(gone);  // doesn't wait for the reply
    const std::string junk(2000, 'x');  // longer than any command, without a line end
    (void)::write(endless, junk.data(), junk.size());
    CHECK(field(f.daemon.send("STATUS"), "ok") == "true");
    for (const int fd : {silent, half, endless}) ::close(fd);
    CHECK(field(f.daemon.send("STATUS"), "ok") == "true");
}

TEST(starts_again_after_a_crash) {
    TempDir dir;
    const auto sock = dir.file("s.sock"), conf = dir.file("config"), log = dir.file("log");
    {
        Daemon crashed(sock, conf, log);
        REQUIRE(crashed.start());
        crashed.send("GUARD OFF");
    }  // SIGKILL: no clean-up
    REQUIRE(std::filesystem::exists(sock));  // the dead one's socket is still there
    Daemon again(sock, conf, log);
    REQUIRE(again.start());
    CHECK(field(again.send("STATUS"), "guard") == "false");
}

TEST(saved_sessions_survive_a_restart_and_damaged_lines_are_skipped) {
    Fixture f;
    const auto saved = [](const char* name, std::time_t start) {
        awdl::GameSession s;
        s.name = name;
        s.start = start;
        s.end = start + 600;
        s.blocks = 4;
        s.summary = awdl::summarize({20, 30, 90});
        return awdl::serialize_session(s) + "\n";
    };
    write_file(f.dir.file("sessions"), saved("Roblox", 1000) + "\n" + "gs1 12 garbage\n" + std::string("\0\1\2\n", 4) +
                                           saved("League of Legends", 5000) + "gs1 1000 16");
    REQUIRE(f.daemon.start());
    const auto sessions = section(f.daemon.send("GAMES"), "sessions");
    const auto roblox = sessions.find("\"name\":\"Roblox\""), league = sessions.find("\"name\":\"League of Legends\"");
    REQUIRE(roblox != std::string::npos && league != std::string::npos);
    CHECK(roblox < league);
    CHECK(sessions.find("\"name\"", league + 1) == std::string::npos);  // nothing else
    CHECK(field(sessions, "start") == "1000");
    CHECK(field(sessions, "blocks") == "4");
    CHECK(num(field(section(sessions, "summary"), "n")) == 3);
}

TEST(settings_that_cannot_be_saved_still_apply_and_are_logged) {
    if (::geteuid() == 0) SKIP("root can write anywhere");
    Fixture f;
    const auto locked = f.dir.file("locked");
    std::filesystem::create_directory(locked);
    ::chmod(locked.c_str(), 0555);
    Daemon d(f.dir.file("s2.sock"), locked + "/config", f.dir.file("log2"));
    REQUIRE(d.start());
    CHECK(field(d.send("GUARD OFF"), "guard") == "false");
    CHECK(field(d.send("STATUS"), "guard") == "false");
    CHECK(read_file(f.dir.file("log2")).find("could not write config") != std::string::npos);
    ::chmod(locked.c_str(), 0755);
}

TEST(command_line_mistakes_are_explained) {
    const auto [unknown, unknown_out] = run_daemon({"--sokcet", "/tmp/x"});
    CHECK(unknown == 2);
    CHECK(unknown_out.find("usage:") != std::string::npos);
    const auto [help, help_out] = run_daemon({"--help"});
    CHECK(help == 0);
    CHECK(help_out.find("usage:") != std::string::npos);
}

TEST(unusable_socket_path_stops_the_daemon_with_a_reason) {
    TempDir dir;
    const auto [too_long, long_out] = run_daemon({"--config", dir.file("c"), "--socket", "/tmp/" + std::string(200, 'x')});
    CHECK(too_long == 1);
    CHECK(long_out.find("socket path too long") != std::string::npos);
    const auto [missing, missing_out] = run_daemon({"--config", dir.file("c"), "--socket", dir.file("nowhere/s.sock")});
    CHECK(missing == 1);
    CHECK(missing_out.find("cannot listen on") != std::string::npos);
}

TEST(probe_shows_the_interface_and_five_pings) {
    const auto [status, out] = run_daemon({"--probe", "127.0.0.1"});
    CHECK(status == 0);
    CHECK(out.rfind("awdl0: ", 0) == 0);
    CHECK(std::count(out.begin(), out.end(), '\n') == 6);
    CHECK(out.find("127.0.0.1: ") != std::string::npos);
    CHECK(run_daemon({"--probe", "no-such-host.invalid"}).first == 1);
}

// ---- Bugs found by that review ------------------------------------------------

TEST(unanswered_pings_are_reported_as_lost) {
    Fixture f;
    write_file(f.dir.file("config"), "guard=0\ntarget=127.0.0.2\n");  // loopback, but nothing answers
    REQUIRE(f.daemon.start());
    const auto st = wait_for(f.daemon, "STATUS", [](const std::string& r) { return num(field(section(r, "summary"), "n")) >= 2; }, 8000);
    CHECK(samples(st).rfind("-1.00,-1.00", 0) == 0);
    CHECK(field(section(st, "stats"), "last") == "-1.00");
    CHECK(num(field(section(st, "summary"), "loss")) == 100);
    CHECK(num(field(section(f.daemon.send("HISTORY"), "last_hour"), "loss")) == 100);
}

TEST(new_target_starts_a_new_graph) {
    Fixture f;
    write_file(f.dir.file("config"), "guard=0\ntarget=127.0.0.1\n");
    REQUIRE(f.daemon.start());
    wait_for(f.daemon, "STATUS", [](const std::string& r) { return num(field(section(r, "summary"), "n")) >= 3; }, 8000);
    f.daemon.send("TARGET 127.0.0.2");
    const auto st = wait_for(f.daemon, "STATUS", [](const std::string& r) { return samples(r).rfind("-1", 0) == 0; }, 6000);
    CHECK(samples(st).rfind("-1", 0) == 0);  // no ping to the old target is left
    CHECK(num(field(section(st, "summary"), "n")) < 3);
}

// The Mac is shut down, or AWDLGuard updated, in the middle of a game.
TEST(game_still_running_when_the_daemon_stops_is_recorded) {
    ::setenv("AWDLGUARD_TEST_GAME", FAKE_GAME_NAME, 1);
    Fixture f;
    const bool started = f.daemon.start();
    ::unsetenv("AWDLGUARD_TEST_GAME");
    REQUIRE(started);
    const pid_t game = spawn(FAKE_GAME_PATH, "30");
    REQUIRE(game > 0);
    wait_for(f.daemon, "GAMES", [](const std::string& r) {
        return section(r, "active").find("\"Test Game\"") != std::string::npos;
    }, 6000);
    CHECK(f.daemon.stop() == 0);
    ::kill(game, SIGKILL);
    ::waitpid(game, nullptr, 0);

    REQUIRE(f.daemon.start());
    const auto sessions = section(f.daemon.send("GAMES"), "sessions");
    CHECK(sessions.find("\"name\":\"Test Game\"") != std::string::npos);
    CHECK(num(field(sessions, "end")) >= num(field(sessions, "start")));
    CHECK(num(field(sessions, "start")) > 0);
}

// A power cut while saving must leave the old settings or the new ones, never an empty
// file. A second name for the old file shows whether it was emptied or replaced.
TEST(settings_are_replaced_not_emptied_and_rewritten) {
    Fixture f;
    const auto config = f.dir.file("config"), old = f.dir.file("old");
    const std::string before = "guard=1\ntarget=127.0.0.1\n";
    write_file(config, before);
    REQUIRE(::link(config.c_str(), old.c_str()) == 0);
    REQUIRE(f.daemon.start());
    f.daemon.send("GUARD OFF");
    CHECK(read_file(config) == "guard=0\ntarget=127.0.0.1\n");
    CHECK(read_file(old) == before);
    std::size_t files = 0;
    for (const auto& e : std::filesystem::directory_iterator(f.dir.path)) files += e.path().filename().string().rfind("config", 0) == 0;
    CHECK(files == 1);  // no temporary file left behind
}

int main(int argc, char** argv) { return t::run_all(argc, argv); }
