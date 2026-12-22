// awdlguardd: root daemon that keeps awdl0 down and serves status to the
// menu bar app over a Unix socket.

#include "abtest.hpp"
#include "awdl.hpp"
#include "config.hpp"
#include "events.hpp"
#include "games.hpp"
#include "history.hpp"
#include "ipc.hpp"
#include "pinger.hpp"
#include "procs.hpp"
#include "stats.hpp"

#include <net/if.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cctype>
#include <cmath>
#include <csignal>
#include <cstring>
#include <ctime>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <mutex>
#include <optional>
#include <sstream>
#include <string>
#include <thread>

namespace {

using namespace std::chrono_literals;
using steady = std::chrono::steady_clock;

constexpr size_t kMaxSamples = 300;     // 5 minutes at 1 Hz kept in memory
constexpr size_t kReportSamples = 120;  // sent to the dashboard graph
constexpr size_t kStatsWindow = 60;     // stats cover the last minute
constexpr size_t kMaxAbResults = 20;    // A/B results kept (and persisted)
constexpr size_t kReportEvents = 200;   // blocked re-enables sent by EVENTS
constexpr auto kGameScanEvery = 2s;

std::time_t local_midnight(std::time_t now) {
    std::tm tm{};
    ::localtime_r(&now, &tm);
    tm.tm_hour = tm.tm_min = tm.tm_sec = 0;
    tm.tm_isdst = -1;
    return std::mktime(&tm);
}

std::atomic<bool> g_running{true};
void on_signal(int) { g_running = false; }

void log(const std::string& msg) {
    const std::time_t now = std::time(nullptr);
    std::tm tm{};
    ::localtime_r(&now, &tm);
    std::cerr << std::put_time(&tm, "%Y-%m-%d %H:%M:%S") << " awdlguardd: " << msg << std::endl;
}

using awdl::json_escape;
using awdl::valid_host;

struct Options {
    std::string socket = ipc::kDefaultSocketPath;
    std::string config = "/Library/Application Support/AWDLGuard/config";
};

class Daemon {
public:
    explicit Daemon(Options opt) : opt_(std::move(opt)), started_(std::time(nullptr)) {
        load_config();
        load_state();
    }
    int run();

private:
    void load_config();
    void save_config();
    std::string state_file(const char* name) const;
    void load_state();
    void save_ab_results();
    void save_sessions();
    bool want_down_locked() const;
    void enforce(const char* reason);
    void restore_user_setting(const char* why);
    void scan_games();
    void watcher_loop();
    void ping_loop();
    std::string handle(const std::string& line);
    std::string handle_abtest(const std::string& args);
    std::string handle_guard(bool on);
    std::string handle_target(const std::string& host);
    std::string status_json(const std::string& command_error = {});
    std::string history_json();
    std::string events_json();
    std::string ab_results_json();
    std::string games_json();

    Options opt_;
    std::mutex m_;
    bool guard_ = true;
    std::string target_ = "1.1.1.1";
    bool target_dirty_ = true;
    uint64_t blocks_ = 0;
    std::time_t last_block_ = 0;
    std::time_t started_;
    std::string last_error_;
    std::deque<double> samples_;
    awdl::MinuteHistory history_{1440};
    awdl::EventLog events_{1000};
    awdl::AbTest ab_;
    std::deque<awdl::AbResult> ab_results_;
    awdl::SessionTracker sessions_{50};
};

void Daemon::load_config() {
    std::ifstream in(opt_.config);
    const awdl::Config c = awdl::parse_config(in, {guard_, target_});
    guard_ = c.guard;
    target_ = c.target;
}

void Daemon::save_config() {
    std::error_code ec;
    std::filesystem::create_directories(std::filesystem::path(opt_.config).parent_path(), ec);
    std::ofstream out(opt_.config, std::ios::trunc);
    std::lock_guard lk(m_);
    out << awdl::serialize_config({guard_, target_});
    if (!out) log("could not write config " + opt_.config);
}

// State files (A/B results, game sessions) live next to the config file.
std::string Daemon::state_file(const char* name) const {
    return (std::filesystem::path(opt_.config).parent_path() / name).string();
}

void Daemon::load_state() {
    std::ifstream ab(state_file("abtests"));
    for (std::string line; std::getline(ab, line);)
        if (auto r = awdl::parse_ab_result(line)) ab_results_.push_back(*r);
    while (ab_results_.size() > kMaxAbResults) ab_results_.pop_front();

    std::deque<awdl::GameSession> done;
    std::ifstream gs(state_file("sessions"));
    for (std::string line; std::getline(gs, line);)
        if (auto s = awdl::parse_session(line)) done.push_back(*s);
    sessions_.restore_finished(std::move(done));
}

void Daemon::save_ab_results() {
    std::error_code ec;
    std::filesystem::create_directories(std::filesystem::path(opt_.config).parent_path(), ec);
    std::ofstream out(state_file("abtests"), std::ios::trunc);
    std::lock_guard lk(m_);
    for (const auto& r : ab_results_) out << awdl::serialize_ab_result(r) << "\n";
}

void Daemon::save_sessions() {
    std::error_code ec;
    std::filesystem::create_directories(std::filesystem::path(opt_.config).parent_path(), ec);
    std::ofstream out(state_file("sessions"), std::ios::trunc);
    std::lock_guard lk(m_);
    for (const auto& s : sessions_.finished()) out << awdl::serialize_session(s) << "\n";
}

// Whether awdl0 should be down right now: an A/B test overrides the guard.
bool Daemon::want_down_locked() const {
    switch (ab_.phase()) {
        case awdl::AbTest::Phase::Allow: return false;
        case awdl::AbTest::Phase::Block: return true;
        case awdl::AbTest::Phase::Idle: break;
    }
    return guard_;
}

void Daemon::enforce(const char* reason) {
    {
        std::lock_guard lk(m_);
        if (!want_down_locked()) return;
    }
    if (awdl::is_up(awdl::kInterface) != 1) return;

    std::string err;
    const bool ok = awdl::set_up(awdl::kInterface, false, &err);
    std::lock_guard lk(m_);
    if (ok) {
        ++blocks_;
        last_block_ = std::time(nullptr);
        last_error_.clear();
        events_.add(last_block_, reason);
        sessions_.add_block();
        log(std::string("awdl0 was up (") + reason + "), brought it down");
    } else {
        const std::string msg = "cannot bring awdl0 down: " + err;
        if (msg != last_error_) log(msg);
        last_error_ = msg;
    }
}

// After an A/B test (or a cancelled one): back to what the user chose.
void Daemon::restore_user_setting(const char* why) {
    bool guard;
    {
        std::lock_guard lk(m_);
        guard = guard_;
    }
    if (guard) {
        enforce(why);
    } else {
        std::string err;
        if (!awdl::set_up(awdl::kInterface, true, &err)) log(std::string("cannot bring awdl0 up: ") + err);
    }
}

void Daemon::scan_games() {
    const auto running = awdl::games_running(awdl::running_process_names());
    std::vector<std::string> started, ended;
    {
        std::lock_guard lk(m_);
        std::vector<std::string> before;
        for (const auto& g : sessions_.active()) before.push_back(g.name);
        sessions_.update(running, std::time(nullptr));
        for (const auto& name : running)
            if (std::find(before.begin(), before.end(), name) == before.end()) started.push_back(name);
        for (const auto& name : before)
            if (std::find(running.begin(), running.end(), name) == running.end()) ended.push_back(name);
    }
    for (const auto& name : started) log("game started: " + name);
    for (const auto& name : ended) log("game ended: " + name);
    if (!ended.empty()) save_sessions();
}

void Daemon::watcher_loop() {
    awdl::InterfaceWatcher watcher;
    std::string err;
    const bool have_watcher = watcher.open(&err);
    if (!have_watcher) log("routing socket unavailable (" + err + "), falling back to polling");

    enforce("startup");
    scan_games();
    auto last_sweep = steady::now();
    auto last_scan = steady::now();
    while (g_running) {
        if (have_watcher) {
            watcher.poll_once(1000, [this](unsigned idx, int flags) {
                if ((flags & IFF_UP) && idx == ::if_nametoindex(awdl::kInterface)) enforce("interface event");
            });
        } else {
            std::this_thread::sleep_for(500ms);
        }
        // Safety net in case an event was missed.
        if (steady::now() - last_sweep >= 2s) {
            enforce("periodic check");
            last_sweep = steady::now();
        }
        if (steady::now() - last_scan >= kGameScanEvery) {
            scan_games();
            last_scan = steady::now();
        }
    }
}

void Daemon::ping_loop() {
    Pinger pinger;
    while (g_running) {
        const auto t0 = steady::now();
        std::string target;
        bool dirty;
        {
            std::lock_guard lk(m_);
            target = target_;
            dirty = target_dirty_;
            target_dirty_ = false;
            if (dirty) samples_.clear();
        }
        if (dirty) {
            std::string err;
            if (!pinger.set_target(target, &err)) log("cannot resolve " + target + ": " + err);
        }

        const double rtt = pinger.has_target() ? pinger.ping_once(1000) : -1.0;
        bool now_blocking = false, test_ended = false;
        std::optional<awdl::AbResult> result;
        {
            std::lock_guard lk(m_);
            // Drop a sample that belongs to an old target, or that the Mac slept through.
            if (!target_dirty_ && rtt != Pinger::kSlept) {
                samples_.push_back(rtt);
                if (samples_.size() > kMaxSamples) samples_.pop_front();
                history_.add(rtt, std::time(nullptr));
                sessions_.add_sample(rtt);
                ab_.add_sample(rtt);
            }
            const auto before = ab_.phase();
            result = ab_.tick(steady::now(), std::time(nullptr));
            now_blocking = before == awdl::AbTest::Phase::Allow && ab_.phase() == awdl::AbTest::Phase::Block;
            test_ended = before != awdl::AbTest::Phase::Idle && ab_.phase() == awdl::AbTest::Phase::Idle;
            if (result) {
                ab_results_.push_back(*result);
                while (ab_results_.size() > kMaxAbResults) ab_results_.pop_front();
            }
        }
        if (now_blocking) {
            log("A/B test: AWDL phase done, now blocking");
            enforce("A/B test");
        }
        if (result) {
            char msg[160];
            std::snprintf(msg, sizeof msg, "A/B test done: avg %.1f -> %.1f ms, p95 %.1f -> %.1f ms, spikes %zu -> %zu",
                          result->allow.avg, result->block.avg, result->allow.p95, result->block.p95,
                          result->allow.spikes, result->block.spikes);
            log(msg);
            save_ab_results();
        } else if (test_ended) {
            log("A/B test discarded: a phase got no pings (the Mac may have slept)");
        }
        if (test_ended) restore_user_setting("A/B test finished");
        const auto next = t0 + 1s;
        while (g_running && steady::now() < next) std::this_thread::sleep_for(100ms);
    }
}

std::string Daemon::status_json(const std::string& command_error) {
    const int up = awdl::is_up(awdl::kInterface);
    std::lock_guard lk(m_);

    const awdl::LatencyStats s = awdl::compute_stats(samples_, kStatsWindow);

    std::ostringstream o;
    o << std::fixed << std::setprecision(2);
    o << "{\"ok\":true"
      << ",\"version\":\"" << AWDLGUARD_VERSION << "\""
      << ",\"guard\":" << (guard_ ? "true" : "false")
      << ",\"awdl\":\"" << (up == 1 ? "up" : up == 0 ? "down" : "missing") << "\""
      << ",\"blocks\":" << blocks_
      << ",\"last_block\":" << last_block_
      << ",\"uptime\":" << (std::time(nullptr) - started_)
      << ",\"target\":\"" << json_escape(target_) << "\""
      << ",\"error\":\"" << json_escape(last_error_) << "\""
      << ",\"command_error\":\"" << json_escape(command_error) << "\""
      << ",\"blocks_today\":" << events_.count_since(local_midnight(std::time(nullptr)))
      << ",\"abtest\":{\"phase\":\"" << awdl::phase_name(ab_.phase()) << "\",\"remaining\":"
      << ab_.remaining(steady::now()) << ",\"seconds\":" << ab_.seconds_per_phase() << "}"
      << ",\"games\":[";
    for (size_t i = 0; i < sessions_.active().size(); ++i)
        o << (i ? "," : "") << "\"" << json_escape(sessions_.active()[i].name) << "\"";
    o << "]"
      << ",\"stats\":{\"last\":" << s.last << ",\"avg\":" << s.avg << ",\"min\":" << s.min << ",\"max\":" << s.max
      << ",\"jitter\":" << s.jitter << ",\"loss\":" << s.loss << "}"
      << ",\"samples\":[";
    const size_t start = samples_.size() > kReportSamples ? samples_.size() - kReportSamples : 0;
    for (size_t i = start; i < samples_.size(); ++i) {
        if (i != start) o << ",";
        o << samples_[i];
    }
    const std::vector<double> reported(samples_.begin() + static_cast<std::ptrdiff_t>(start), samples_.end());
    o << "],\"summary\":" << awdl::to_json(awdl::summarize(reported)) << "}";
    return o.str();
}

std::string Daemon::history_json() {
    std::lock_guard lk(m_);
    std::string o = "{\"ok\":true,\"minutes\":[";
    bool first = true;
    for (const auto& b : history_.buckets()) {
        o += first ? "" : ",";
        o += "{\"t\":" + std::to_string(b.start) + "," + awdl::to_json(b.summary).substr(1);
        first = false;
    }
    const std::time_t now = std::time(nullptr);
    return o + "],\"last_hour\":" + awdl::to_json(history_.summary_since(now - 3600 + 60)) +
           ",\"last_day\":" + awdl::to_json(history_.summary_since(now - 86400 + 60)) + "}";
}

std::string Daemon::events_json() {
    std::lock_guard lk(m_);
    std::string o = "{\"ok\":true,\"total\":" + std::to_string(events_.total()) +
                    ",\"today\":" + std::to_string(events_.count_since(local_midnight(std::time(nullptr)))) +
                    ",\"events\":[";
    const auto& ev = events_.events();
    const size_t start = ev.size() > kReportEvents ? ev.size() - kReportEvents : 0;
    for (size_t i = start; i < ev.size(); ++i) {
        o += (i != start) ? "," : "";
        o += "{\"t\":" + std::to_string(ev[i].t) + ",\"reason\":\"" + json_escape(ev[i].reason) + "\"}";
    }
    return o + "]}";
}

std::string Daemon::ab_results_json() {
    std::lock_guard lk(m_);
    std::string o = "{\"ok\":true,\"results\":[";
    for (size_t i = 0; i < ab_results_.size(); ++i) {
        const auto& r = ab_results_[i];
        o += i ? "," : "";
        o += "{\"t\":" + std::to_string(r.when) + ",\"seconds\":" + std::to_string(r.seconds) +
             ",\"allow\":" + awdl::to_json(r.allow) + ",\"block\":" + awdl::to_json(r.block) + "}";
    }
    return o + "]}";
}

std::string Daemon::games_json() {
    std::lock_guard lk(m_);
    auto session = [](const awdl::GameSession& s, const awdl::LatencySummary& summary) {
        return "{\"name\":\"" + json_escape(s.name) + "\",\"kind\":\"" +
               json_escape(awdl::game_kind(s.name).value_or("game")) + "\",\"start\":" + std::to_string(s.start) +
               ",\"end\":" + std::to_string(s.end) + ",\"blocks\":" + std::to_string(s.blocks) +
               ",\"summary\":" + awdl::to_json(summary) + "}";
    };
    std::string o = "{\"ok\":true,\"active\":[";
    for (size_t i = 0; i < sessions_.active().size(); ++i) {
        const auto& s = sessions_.active()[i];
        o += (i ? "," : "") + session(s, awdl::summarize(s.samples));
    }
    o += "],\"sessions\":[";
    for (size_t i = 0; i < sessions_.finished().size(); ++i) {
        const auto& s = sessions_.finished()[i];
        o += (i ? "," : "") + session(s, s.summary);
    }
    return o + "]}";
}

std::string Daemon::handle_abtest(const std::string& args) {
    if (args == "RESULTS") return ab_results_json();
    if (args == "CANCEL") {
        bool was_running;
        {
            std::lock_guard lk(m_);
            was_running = ab_.phase() != awdl::AbTest::Phase::Idle;
            ab_.cancel();
        }
        if (was_running) {
            log("A/B test cancelled");
            restore_user_setting("A/B test cancelled");
        }
        return status_json();
    }
    if (args == "START" || args.rfind("START ", 0) == 0) {
        const std::string n = args.size() > 6 ? args.substr(6) : "";
        char* end = nullptr;
        const long secs = n.empty() ? 0 : std::strtol(n.c_str(), &end, 10);
        if (n.empty() || *end != '\0' || secs < awdl::AbTest::kMinSeconds || secs > awdl::AbTest::kMaxSeconds)
            return status_json("test length must be 2-300 seconds");
        bool started;
        {
            std::lock_guard lk(m_);
            started = ab_.start(steady::now(), static_cast<int>(secs));
        }
        // status_json() takes m_ itself, so only call it once the lock is released.
        if (!started) return status_json("a test is already running");
        log("A/B test started: " + std::to_string(secs) + " s with AWDL allowed, then " + std::to_string(secs) +
            " s blocked");
        std::string err;
        if (!awdl::set_up(awdl::kInterface, true, &err)) log("A/B test: cannot bring awdl0 up: " + err);
        return status_json();
    }
    return status_json("unknown command");
}

std::string Daemon::handle_guard(bool on) {
    bool test_blocking;
    {
        std::lock_guard lk(m_);
        guard_ = on;
        test_blocking = want_down_locked();  // only true with the guard off during an A/B test's blocked phase
    }
    save_config();
    log(on ? "guard enabled" : "guard disabled");
    if (on) {
        enforce("guard enabled");
    } else if (!test_blocking) {  // otherwise the setting applies when the test ends
        std::string err;
        const bool ok = awdl::set_up(awdl::kInterface, true, &err);
        std::lock_guard lk(m_);
        if (ok) last_error_.clear();
        else last_error_ = "cannot bring awdl0 up: " + err;
    }
    return status_json();
}

std::string Daemon::handle_target(const std::string& host) {
    if (!valid_host(host)) return status_json("invalid host name");
    Pinger probe;
    std::string err;
    if (!probe.set_target(host, &err)) return status_json("cannot resolve " + host + ": " + err);
    bool testing;
    {
        std::lock_guard lk(m_);
        // Both A/B phases must ping the same target, or the comparison means nothing.
        testing = ab_.phase() != awdl::AbTest::Phase::Idle;
        if (!testing) {
            target_ = host;
            target_dirty_ = true;
        }
    }
    if (testing) return status_json("cancel the A/B test or let it finish before changing the target");
    save_config();
    log("ping target set to " + host);
    return status_json();
}

// One command line in, one JSON line out.
std::string Daemon::handle(const std::string& line) {
    if (line == "STATUS") return status_json();
    if (line == "HISTORY") return history_json();
    if (line == "EVENTS") return events_json();
    if (line == "GAMES") return games_json();
    if (line == "GUARD ON") return handle_guard(true);
    if (line == "GUARD OFF") return handle_guard(false);
    if (line.rfind("TARGET ", 0) == 0) return handle_target(line.substr(7));
    if (line.rfind("ABTEST ", 0) == 0) return handle_abtest(line.substr(7));
    return status_json("unknown command");
}

int Daemon::run() {
    struct sigaction sa{};
    sa.sa_handler = on_signal;
    ::sigaction(SIGTERM, &sa, nullptr);
    ::sigaction(SIGINT, &sa, nullptr);
    ::signal(SIGPIPE, SIG_IGN);

    sockaddr_un addr{};
    if (opt_.socket.size() >= sizeof addr.sun_path) {
        log("socket path too long");
        return 1;
    }
    addr.sun_family = AF_UNIX;
    ::strlcpy(addr.sun_path, opt_.socket.c_str(), sizeof addr.sun_path);

    const int ls = ::socket(AF_UNIX, SOCK_STREAM, 0);
    ::unlink(opt_.socket.c_str());
    if (ls < 0 || ::bind(ls, reinterpret_cast<const sockaddr*>(&addr), sizeof addr) != 0 || ::listen(ls, 8) != 0) {
        log("cannot listen on " + opt_.socket + ": " + std::strerror(errno));
        return 1;
    }
    // Commands only toggle the guard / ping target, so any local user may talk to us.
    ::chmod(opt_.socket.c_str(), 0666);

    log(std::string("started v") + AWDLGUARD_VERSION + " (pid " + std::to_string(::getpid()) + ", guard " + (guard_ ? "on" : "off") + ", target " + target_ + ")");

    std::thread watcher([this] { watcher_loop(); });
    std::thread pinger([this] { ping_loop(); });

    while (g_running) {
        pollfd p{ls, POLLIN, 0};
        if (::poll(&p, 1, 500) <= 0) continue;
        const int c = ::accept(ls, nullptr, nullptr);
        if (c < 0) continue;
        timeval tv{1, 0};
        ::setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
        ::setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
        const int on = 1;
        ::setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);

        std::string req;
        char buf[512];
        while (req.find('\n') == std::string::npos && req.size() < 1024) {
            const ssize_t n = ::read(c, buf, sizeof buf);
            if (n <= 0) break;
            req.append(buf, static_cast<size_t>(n));
        }
        if (const auto nl = req.find('\n'); nl != std::string::npos) {
            req.resize(nl);
            if (!req.empty() && req.back() == '\r') req.pop_back();
            const std::string resp = handle(req) + "\n";
            size_t off = 0;
            while (off < resp.size()) {
                const ssize_t w = ::write(c, resp.data() + off, resp.size() - off);
                if (w <= 0) break;
                off += static_cast<size_t>(w);
            }
        }
        ::close(c);
    }

    watcher.join();
    pinger.join();
    ::close(ls);
    ::unlink(opt_.socket.c_str());

    // Give AWDL back (AirDrop, Sidecar, ...) when the guard stops running.
    bool guard;
    {
        std::lock_guard lk(m_);
        guard = guard_;
    }
    if (guard && awdl::set_up(awdl::kInterface, true)) log("restored awdl0");
    log("stopped");
    return 0;
}

int probe(const std::string& host) {
    const int up = awdl::is_up(awdl::kInterface);
    std::cout << "awdl0: " << (up == 1 ? "up" : up == 0 ? "down" : "missing") << "\n";
    Pinger p;
    std::string err;
    if (!p.set_target(host, &err)) {
        std::cout << "cannot resolve " << host << ": " << err << "\n";
        return 1;
    }
    for (int i = 0; i < 5; ++i) {
        const double rtt = p.ping_once(1000);
        if (rtt < 0) std::cout << host << ": timeout\n";
        else std::cout << host << ": " << std::fixed << std::setprecision(2) << rtt << " ms\n";
        std::this_thread::sleep_for(200ms);
    }
    return 0;
}

void usage() {
    std::cout << "usage: awdlguardd [--socket PATH] [--config PATH]\n"
                 "       awdlguardd --probe [HOST]   show awdl0 state and ping HOST 5 times\n"
                 "       awdlguardd --version\n";
}

}  // namespace

int main(int argc, char** argv) {
    Options opt;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--socket" && i + 1 < argc) opt.socket = argv[++i];
        else if (a == "--config" && i + 1 < argc) opt.config = argv[++i];
        else if (a == "--version") { std::cout << "awdlguardd " << AWDLGUARD_VERSION << "\n"; return 0; }
        else if (a == "--probe") return probe(i + 1 < argc ? argv[i + 1] : "1.1.1.1");
        else { usage(); return a == "-h" || a == "--help" ? 0 : 2; }
    }
    return Daemon(std::move(opt)).run();
}
