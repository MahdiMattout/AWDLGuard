// awdlguardd: root daemon that keeps awdl0 down and serves status to the
// menu bar app over a Unix socket.

#include "awdl.hpp"
#include "ipc.hpp"
#include "pinger.hpp"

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
#include <sstream>
#include <string>
#include <thread>

namespace {

using namespace std::chrono_literals;
using steady = std::chrono::steady_clock;

constexpr size_t kMaxSamples = 300;     // 5 minutes at 1 Hz kept in memory
constexpr size_t kReportSamples = 120;  // sent to the dashboard graph
constexpr size_t kStatsWindow = 60;     // stats cover the last minute

std::atomic<bool> g_running{true};
void on_signal(int) { g_running = false; }

void log(const std::string& msg) {
    const std::time_t now = std::time(nullptr);
    std::tm tm{};
    ::localtime_r(&now, &tm);
    std::cerr << std::put_time(&tm, "%Y-%m-%d %H:%M:%S") << " awdlguardd: " << msg << std::endl;
}

std::string json_escape(const std::string& s) {
    std::string out;
    for (const char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) continue;
                out += c;
        }
    }
    return out;
}

bool valid_host(const std::string& h) {
    if (h.empty() || h.size() > 253) return false;
    return std::all_of(h.begin(), h.end(), [](char c) {
        return std::isalnum(static_cast<unsigned char>(c)) || c == '.' || c == '-';
    });
}

struct Options {
    std::string socket = ipc::kDefaultSocketPath;
    std::string config = "/Library/Application Support/AWDLGuard/config";
};

class Daemon {
public:
    explicit Daemon(Options opt) : opt_(std::move(opt)), started_(std::time(nullptr)) { load_config(); }
    int run();

private:
    void load_config();
    void save_config();
    void enforce(const char* reason);
    void watcher_loop();
    void ping_loop();
    std::string handle(const std::string& line);
    std::string status_json(const std::string& command_error = {});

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
};

void Daemon::load_config() {
    std::ifstream in(opt_.config);
    std::string line;
    while (std::getline(in, line)) {
        const auto eq = line.find('=');
        if (eq == std::string::npos) continue;
        const std::string key = line.substr(0, eq), val = line.substr(eq + 1);
        if (key == "guard") guard_ = (val == "1");
        else if (key == "target" && valid_host(val)) target_ = val;
    }
}

void Daemon::save_config() {
    std::error_code ec;
    std::filesystem::create_directories(std::filesystem::path(opt_.config).parent_path(), ec);
    std::ofstream out(opt_.config, std::ios::trunc);
    std::lock_guard lk(m_);
    out << "guard=" << (guard_ ? 1 : 0) << "\n" << "target=" << target_ << "\n";
    if (!out) log("could not write config " + opt_.config);
}

void Daemon::enforce(const char* reason) {
    {
        std::lock_guard lk(m_);
        if (!guard_) return;
    }
    if (awdl::is_up(awdl::kInterface) != 1) return;

    std::string err;
    const bool ok = awdl::set_up(awdl::kInterface, false, &err);
    std::lock_guard lk(m_);
    if (ok) {
        ++blocks_;
        last_block_ = std::time(nullptr);
        last_error_.clear();
        log(std::string("awdl0 was up (") + reason + "), brought it down");
    } else {
        const std::string msg = "cannot bring awdl0 down: " + err;
        if (msg != last_error_) log(msg);
        last_error_ = msg;
    }
}

void Daemon::watcher_loop() {
    awdl::InterfaceWatcher watcher;
    std::string err;
    const bool have_watcher = watcher.open(&err);
    if (!have_watcher) log("routing socket unavailable (" + err + "), falling back to polling");

    enforce("startup");
    auto last_sweep = steady::now();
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
        {
            std::lock_guard lk(m_);
            if (!target_dirty_) {  // drop a sample that belongs to an old target
                samples_.push_back(rtt);
                if (samples_.size() > kMaxSamples) samples_.pop_front();
            }
        }
        const auto next = t0 + 1s;
        while (g_running && steady::now() < next) std::this_thread::sleep_for(100ms);
    }
}

std::string Daemon::status_json(const std::string& command_error) {
    const int up = awdl::is_up(awdl::kInterface);
    std::lock_guard lk(m_);

    // Stats over the last kStatsWindow samples.
    const size_t n = std::min(samples_.size(), kStatsWindow);
    double sum = 0, mn = -1, mx = -1, jitter_sum = 0, prev = -1, last = -1;
    size_t ok = 0, lost = 0, jitter_n = 0;
    for (size_t i = samples_.size() - n; i < samples_.size(); ++i) {
        const double v = samples_[i];
        if (v < 0) { ++lost; prev = -1; continue; }
        ++ok;
        sum += v;
        mn = (mn < 0) ? v : std::min(mn, v);
        mx = std::max(mx, v);
        if (prev >= 0) { jitter_sum += std::fabs(v - prev); ++jitter_n; }
        prev = v;
    }
    if (!samples_.empty()) last = samples_.back();
    const double avg = ok ? sum / ok : -1;
    const double jitter = jitter_n ? jitter_sum / jitter_n : -1;
    const double loss = n ? 100.0 * lost / n : -1;

    std::ostringstream o;
    o << std::fixed << std::setprecision(2);
    o << "{\"ok\":true"
      << ",\"guard\":" << (guard_ ? "true" : "false")
      << ",\"awdl\":\"" << (up == 1 ? "up" : up == 0 ? "down" : "missing") << "\""
      << ",\"blocks\":" << blocks_
      << ",\"last_block\":" << last_block_
      << ",\"uptime\":" << (std::time(nullptr) - started_)
      << ",\"target\":\"" << json_escape(target_) << "\""
      << ",\"error\":\"" << json_escape(last_error_) << "\""
      << ",\"command_error\":\"" << json_escape(command_error) << "\""
      << ",\"stats\":{\"last\":" << last << ",\"avg\":" << avg << ",\"min\":" << mn << ",\"max\":" << mx
      << ",\"jitter\":" << jitter << ",\"loss\":" << loss << "}"
      << ",\"samples\":[";
    const size_t start = samples_.size() > kReportSamples ? samples_.size() - kReportSamples : 0;
    for (size_t i = start; i < samples_.size(); ++i) {
        if (i != start) o << ",";
        o << samples_[i];
    }
    o << "]}";
    return o.str();
}

std::string Daemon::handle(const std::string& line) {
    if (line == "STATUS") return status_json();

    if (line == "GUARD ON" || line == "GUARD OFF") {
        const bool on = (line == "GUARD ON");
        {
            std::lock_guard lk(m_);
            guard_ = on;
        }
        save_config();
        log(on ? "guard enabled" : "guard disabled");
        if (on) {
            enforce("guard enabled");
        } else {
            std::string err;
            if (!awdl::set_up(awdl::kInterface, true, &err)) {
                std::lock_guard lk(m_);
                last_error_ = "cannot bring awdl0 up: " + err;
            } else {
                std::lock_guard lk(m_);
                last_error_.clear();
            }
        }
        return status_json();
    }

    if (line.rfind("TARGET ", 0) == 0) {
        const std::string host = line.substr(7);
        if (!valid_host(host)) return status_json("invalid host name");
        Pinger probe;
        std::string err;
        if (!probe.set_target(host, &err)) return status_json("cannot resolve " + host + ": " + err);
        {
            std::lock_guard lk(m_);
            target_ = host;
            target_dirty_ = true;
        }
        save_config();
        log("ping target set to " + host);
        return status_json();
    }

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

    log("started (pid " + std::to_string(::getpid()) + ", guard " + (guard_ ? "on" : "off") + ", target " + target_ + ")");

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
                 "       awdlguardd --probe [HOST]   show awdl0 state and ping HOST 5 times\n";
}

}  // namespace

int main(int argc, char** argv) {
    Options opt;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--socket" && i + 1 < argc) opt.socket = argv[++i];
        else if (a == "--config" && i + 1 < argc) opt.config = argv[++i];
        else if (a == "--probe") return probe(i + 1 < argc ? argv[i + 1] : "1.1.1.1");
        else { usage(); return a == "-h" || a == "--help" ? 0 : 2; }
    }
    return Daemon(std::move(opt)).run();
}
