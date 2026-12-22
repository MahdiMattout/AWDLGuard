#pragma once

#include "stats.hpp"

#include <cstdint>
#include <ctime>
#include <deque>
#include <optional>
#include <string>
#include <vector>

namespace awdl {

struct GameRule {
    std::string name;                    // shown in the dashboard
    std::string kind;                    // "streaming", "game" or "launcher"
    std::vector<std::string> processes;  // exact process names (proc_name)
};

const std::vector<GameRule>& known_games();
std::optional<std::string> game_for_process(const std::string& process_name);
std::optional<std::string> game_kind(const std::string& game_name);

// Display names of the known games among the running processes, sorted, unique.
std::vector<std::string> games_running(const std::vector<std::string>& process_names);

struct GameSession {
    std::string name;
    std::time_t start = 0;
    std::time_t end = 0;  // 0 while running
    std::uint64_t blocks = 0;
    LatencySummary summary;       // filled in when the session ends
    std::vector<double> samples;  // only while running
};

// Turns "which games are running now" snapshots into sessions with latency stats.
class SessionTracker {
public:
    struct Changes {
        std::vector<std::string> started, ended;  // names of games
    };

    explicit SessionTracker(std::size_t max_finished = 50) : max_(max_finished) {}

    Changes update(const std::vector<std::string>& running_games, std::time_t now);
    void add_sample(double rtt_ms);  // to every active session
    void add_block();                // to every active session

    const std::vector<GameSession>& active() const { return active_; }
    const std::deque<GameSession>& finished() const { return finished_; }  // oldest first
    void restore_finished(std::deque<GameSession> sessions);

private:
    std::size_t max_;
    std::vector<GameSession> active_;
    std::deque<GameSession> finished_;
};

std::string serialize_session(const GameSession& s);
std::optional<GameSession> parse_session(const std::string& line);

// Finished sessions, one line each; damaged lines are skipped.
std::deque<GameSession> load_sessions(const std::string& path);
bool save_sessions(const std::string& path, const std::deque<GameSession>& sessions);

}  // namespace awdl
