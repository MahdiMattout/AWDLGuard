// Black-box tests: run the real awdlguardd binary on a temporary socket and
// config file, and drive it through the same line protocol the app uses.
// They need no root; anything that would need root is checked as "refused".

#include "awdl.hpp"
#include "ipc.hpp"
#include "test.hpp"

#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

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

int main(int argc, char** argv) { return t::run_all(argc, argv); }
