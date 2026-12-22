#pragma once

#include "config.hpp"
#include "recorder.hpp"

#include <ctime>
#include <string>

namespace awdl {

// The daemon's JSON replies, one line each. docs/DEVELOPMENT.md describes them.

// What STATUS tells beyond what has been recorded.
struct Status {
    std::string version;
    Config config;
    int interface_up = -1;  // as awdl::is_up reports it
    std::time_t started = 0;
    std::string error;          // why awdl0 can't be kept down (or brought back up)
    std::string command_error;  // why the command being answered failed
};

std::string status_reply(const Status& status, const Recorder& recorder, std::time_t now);
std::string history_reply(const MinuteHistory& history, std::time_t now);
std::string events_reply(const EventLog& events, std::time_t now);
std::string games_reply(const SessionTracker& sessions);

}  // namespace awdl
