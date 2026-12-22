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

// Recent "awdl0 came up and was forced down" events.
class EventLog {
public:
    explicit EventLog(std::size_t capacity = 1000) : cap_(capacity) {}

    void add(std::time_t t, std::string reason);
    const std::deque<BlockEvent>& events() const { return events_; }  // oldest first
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
