#include "events.hpp"

#include <algorithm>

namespace awdl {

void EventLog::add(std::time_t t, std::string reason) {
    events_.push_back({t, std::move(reason)});
    ++total_;
    while (events_.size() > cap_) events_.pop_front();
    times_.push_back(t);
    while (times_.front() < t - 25 * 3600) times_.pop_front();
}

std::size_t EventLog::count_since(std::time_t t) const {
    return static_cast<std::size_t>(
        std::count_if(times_.begin(), times_.end(), [t](std::time_t at) { return at >= t; }));
}

}  // namespace awdl
