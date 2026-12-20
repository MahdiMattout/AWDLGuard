#include "history.hpp"

namespace awdl {

void MinuteHistory::add(double rtt_ms, std::time_t now) {
    const std::time_t minute = now - (now % 60);
    if (minutes_.empty() || minutes_.back().first < minute) {
        minutes_.emplace_back(minute, std::vector<double>{});
        while (minutes_.size() > max_) minutes_.pop_front();
    }
    // A clock step backwards lands in the newest bucket rather than reordering.
    minutes_.back().second.push_back(rtt_ms);
}

std::vector<MinuteHistory::Bucket> MinuteHistory::buckets() const {
    std::vector<Bucket> out;
    out.reserve(minutes_.size());
    for (const auto& [start, samples] : minutes_) out.push_back({start, summarize(samples)});
    return out;
}

LatencySummary MinuteHistory::summary_since(std::time_t since) const {
    const std::time_t from = since - (since % 60);
    std::vector<double> all;
    for (const auto& [start, samples] : minutes_)
        if (start >= from) all.insert(all.end(), samples.begin(), samples.end());
    return summarize(all);
}

}  // namespace awdl
