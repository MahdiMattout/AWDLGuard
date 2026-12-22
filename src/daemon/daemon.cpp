#include "daemon.hpp"

#include "awdl.hpp"
#include "log.hpp"
#include "pinger.hpp"
#include "procs.hpp"
#include "replies.hpp"
#include "server.hpp"

#include <net/if.h>
#include <unistd.h>

#include <chrono>
#include <filesystem>
#include <thread>
#include <utility>

namespace {

using namespace std::chrono_literals;
using steady = std::chrono::steady_clock;

constexpr auto kSweepEvery = 2s;     // in case an interface event was missed
constexpr auto kGameScanEvery = 2s;
constexpr auto kPingEvery = 1s;
constexpr int kPingTimeoutMs = 1000;

std::time_t now() { return std::time(nullptr); }

}  // namespace

Daemon::Daemon(Options options, const std::atomic<bool>& running)
    : options_(std::move(options)),
      sessions_file_((std::filesystem::path(options_.config).parent_path() / "sessions").string()),
      running_(running),
      started_(now()),
      config_(awdl::load_config(options_.config)) {
    recorder_.restore_sessions(awdl::load_sessions(sessions_file_));
}

int Daemon::run() {
    CommandServer server(options_.socket);
    std::string err;
    if (!server.open(&err)) {
        log(err);
        return 1;
    }
    log(std::string("started v") + AWDLGUARD_VERSION + " (pid " + std::to_string(::getpid()) + ", guard " +
        (config_.guard ? "on" : "off") + ", target " + config_.target + ")");

    std::thread watching([this] { watch(); });
    std::thread pinging([this] { ping(); });
    while (running_) server.serve_next(500, [this](const std::string& command) { return answer(command); });
    watching.join();
    pinging.join();
    server.close();

    record_running_games();
    restore_interface();
    log("stopped");
    return 0;
}

// ---- The guard ----

void Daemon::watch() {
    awdl::InterfaceWatcher watcher;
    std::string err;
    const bool have_watcher = watcher.open(&err);
    if (!have_watcher) log("routing socket unavailable (" + err + "), falling back to polling");

    enforce("startup");
    scan_games();
    auto last_sweep = steady::now();
    auto last_scan = steady::now();
    while (running_) {
        if (have_watcher) {
            watcher.poll_once(1000, [this](unsigned idx, int flags) {
                if ((flags & IFF_UP) && idx == ::if_nametoindex(awdl::kInterface)) enforce("interface event");
            });
        } else {
            std::this_thread::sleep_for(500ms);
        }
        if (steady::now() - last_sweep >= kSweepEvery) {
            enforce("periodic check");
            last_sweep = steady::now();
        }
        if (steady::now() - last_scan >= kGameScanEvery) {
            scan_games();
            last_scan = steady::now();
        }
    }
}

void Daemon::enforce(const char* reason) {
    {
        std::lock_guard lk(m_);
        if (!config_.guard) return;
    }
    if (awdl::is_up(awdl::kInterface) != 1) return;

    std::string err;
    const bool ok = awdl::set_up(awdl::kInterface, false, &err);
    std::lock_guard lk(m_);
    if (ok) {
        last_error_.clear();
        recorder_.blocked(reason, now());
        log(std::string("awdl0 was up (") + reason + "), brought it down");
    } else {
        const std::string msg = "cannot bring awdl0 down: " + err;
        if (msg != last_error_) log(msg);
        last_error_ = msg;
    }
}

// Gives AWDL back (AirDrop, Sidecar, ...) when the guard stops running.
void Daemon::restore_interface() {
    if (config_.guard && awdl::set_up(awdl::kInterface, true)) log("restored awdl0");
}

// ---- Games ----

void Daemon::scan_games() {
    const auto running = awdl::games_running(awdl::running_process_names());
    awdl::SessionTracker::Changes changes;
    {
        std::lock_guard lk(m_);
        changes = recorder_.games(running, now());
    }
    for (const auto& name : changes.started) log("game started: " + name);
    for (const auto& name : changes.ended) log("game ended: " + name);
    if (!changes.ended.empty()) save_sessions();
}

// Games still running (a shutdown or an update) get their session recorded up to now.
void Daemon::record_running_games() {
    if (recorder_.sessions().active().empty()) return;
    recorder_.games({}, now());
    save_sessions();
}

// ---- Pings ----

void Daemon::ping() {
    Pinger pinger;
    while (running_) {
        const auto next = steady::now() + kPingEvery;
        std::string new_target;
        {
            std::lock_guard lk(m_);
            if (target_changed_) {
                new_target = config_.target;
                recorder_.clear_recent_pings();
            }
            target_changed_ = false;
        }
        if (!new_target.empty()) {
            std::string err;
            if (!pinger.set_target(new_target, &err)) log("cannot resolve " + new_target + " yet: " + err);
        }

        const double rtt = pinger.ping_once(kPingTimeoutMs);
        {
            std::lock_guard lk(m_);
            // Drop a ping to an old target, or one the Mac slept through.
            if (!target_changed_ && rtt != Pinger::kSlept) recorder_.ping(rtt, now());
        }
        while (running_ && steady::now() < next) std::this_thread::sleep_for(100ms);
    }
}

// ---- Commands ----

std::string Daemon::answer(const std::string& command) {
    if (command == "GUARD ON") return set_guard(true);
    if (command == "GUARD OFF") return set_guard(false);
    if (command.starts_with("TARGET ")) return set_target(command.substr(7));
    if (command == "STATUS") return status();
    {
        std::lock_guard lk(m_);
        if (command == "HISTORY") return awdl::history_reply(recorder_.history(), now());
        if (command == "EVENTS") return awdl::events_reply(recorder_.events(), now());
        if (command == "GAMES") return awdl::games_reply(recorder_.sessions());
    }
    return status("unknown command");
}

std::string Daemon::status(const std::string& command_error) {
    const int up = awdl::is_up(awdl::kInterface);
    std::lock_guard lk(m_);
    return awdl::status_reply({.version = AWDLGUARD_VERSION,
                               .config = config_,
                               .interface_up = up,
                               .started = started_,
                               .error = last_error_,
                               .command_error = command_error},
                              recorder_, now());
}

std::string Daemon::set_guard(bool on) {
    {
        std::lock_guard lk(m_);
        config_.guard = on;
    }
    save_config();
    log(on ? "guard enabled" : "guard disabled");
    if (on) {
        enforce("guard enabled");
    } else {
        std::string err;
        const bool ok = awdl::set_up(awdl::kInterface, true, &err);
        std::lock_guard lk(m_);
        last_error_ = ok ? "" : "cannot bring awdl0 up: " + err;
    }
    return status();
}

std::string Daemon::set_target(const std::string& host) {
    if (!awdl::valid_host(host)) return status("invalid host name");
    Pinger probe;
    std::string err;
    if (!probe.set_target(host, &err)) return status("cannot resolve " + host + ": " + err);
    {
        std::lock_guard lk(m_);
        config_.target = host;
        target_changed_ = true;
    }
    save_config();
    log("ping target set to " + host);
    return status();
}

// ---- Saving ----

void Daemon::save_config() {
    std::unique_lock lk(m_);
    const awdl::Config config = config_;
    lk.unlock();
    if (!awdl::save_config(options_.config, config)) log("could not write config " + options_.config);
}

void Daemon::save_sessions() {
    std::unique_lock lk(m_);
    const auto finished = recorder_.sessions().finished();
    lk.unlock();
    if (!awdl::save_sessions(sessions_file_, finished)) log("could not write " + sessions_file_);
}
