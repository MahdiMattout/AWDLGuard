#pragma once

#include <cstdint>
#include <ctime>
#include <deque>
#include <string>

namespace awdl {

struct BlockEvent {
    std::time_t t = 0;
    std::string reason;
};

// The start of the day `now` is in, in the Mac's time zone.
std::time_t local_midnight(std::time_t now);

// Recent "awdl0 came up and was forced down" events.
class EventLog {
public:
    explicit EventLog(std::size_t capacity = 1000) : cap_(capacity) {}

    void add(std::time_t t, std::string reason);
    const std::deque<BlockEvent>& events() const { return events_; }  // oldest first
    std::time_t last() const { return events_.empty() ? 0 : events_.back().t; }  // 0: none yet
    std::uint64_t total() const { return total_; }                    // ever, not just kept
    // Events at or after `t`, including ones no longer kept. Knows the 25 hours before
    // the newest event, enough for the longest day.
    std::size_t count_since(std::time_t t) const;

private:
    std::size_t cap_;
    std::deque<BlockEvent> events_;
    std::deque<std::time_t> times_;
    std::uint64_t total_ = 0;
};

}  // namespace awdl
