#pragma once

#include "events.hpp"
#include "games.hpp"
#include "history.hpp"

#include <ctime>
#include <deque>
#include <string>
#include <vector>

namespace awdl {

// Everything the daemon measures and logs. Not thread-safe: the daemon locks around it.
class Recorder {
public:
    void ping(double rtt_ms, std::time_t now);  // negative: lost
    void blocked(const char* reason, std::time_t now);
    SessionTracker::Changes games(const std::vector<std::string>& running, std::time_t now) { return sessions_.update(running, now); }
    void clear_recent_pings() { recent_.clear(); }  // a new target starts a new graph
    void restore_sessions(std::deque<GameSession> finished) { sessions_.restore_finished(std::move(finished)); }

    const std::deque<double>& recent_pings() const { return recent_; }  // oldest first
    const MinuteHistory& history() const { return history_; }
    const EventLog& events() const { return events_; }
    const SessionTracker& sessions() const { return sessions_; }

private:
    std::deque<double> recent_;
    MinuteHistory history_{1440};  // a day
    EventLog events_{1000};
    SessionTracker sessions_{50};
};

}  // namespace awdl
