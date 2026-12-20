#pragma once

#include "stats.hpp"

#include <ctime>
#include <deque>
#include <vector>

namespace awdl {

// Latency probes grouped by wall-clock minute, for the dashboard's 1 h / 24 h graphs.
class MinuteHistory {
public:
    struct Bucket {
        std::time_t start = 0;  // multiple of 60
        LatencySummary summary;
    };

    explicit MinuteHistory(std::size_t max_minutes = 1440) : max_(max_minutes) {}

    void add(double rtt_ms, std::time_t now);
    std::vector<Bucket> buckets() const;  // oldest first; the current minute is included
    // Exact summary of every probe in the minutes starting at or after `since`
    // (rounded down to its minute).
    LatencySummary summary_since(std::time_t since) const;

private:
    std::size_t max_;
    std::deque<std::pair<std::time_t, std::vector<double>>> minutes_;
};

}  // namespace awdl
