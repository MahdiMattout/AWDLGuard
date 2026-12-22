#pragma once

#include "config.hpp"
#include "ipc.hpp"
#include "recorder.hpp"

#include <atomic>
#include <ctime>
#include <mutex>
#include <string>

struct Options {
    std::string socket = ipc::kDefaultSocketPath;
    std::string config = "/Library/Application Support/AWDLGuard/config";
};

// Keeps awdl0 down, pings, notices games, and answers the app. Three threads share
// what `m_` guards: run() answers commands, watch() handles the interface and games,
// ping() measures.
class Daemon {
public:
    // Runs until `running` turns false.
    Daemon(Options options, const std::atomic<bool>& running);
    int run();  // exit status

private:
    void watch();
    void ping();
    void enforce(const char* reason);  // takes awdl0 down if it is up and the guard is on
    void scan_games();
    void record_running_games();       // before stopping
    void restore_interface();          // before stopping

    std::string answer(const std::string& command);
    std::string set_guard(bool on);
    std::string set_target(const std::string& host);
    std::string status(const std::string& command_error = {});

    void save_config();
    void save_sessions();

    const Options options_;
    const std::string sessions_file_;  // next to the config file
    const std::atomic<bool>& running_;
    const std::time_t started_;

    std::mutex m_;
    awdl::Config config_;
    bool target_changed_ = true;
    std::string last_error_;
    awdl::Recorder recorder_;
};
