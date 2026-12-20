#include "events.hpp"

#include <algorithm>

namespace awdl {

void EventLog::add(std::time_t t, std::string reason) {
    events_.push_back({t, std::move(reason)});
    ++total_;
    while (events_.size() > cap_) events_.pop_front();
}

std::size_t EventLog::count_since(std::time_t t) const {
    return static_cast<std::size_t>(
        std::count_if(events_.begin(), events_.end(), [t](const BlockEvent& e) { return e.t >= t; }));
}

}  // namespace awdl
