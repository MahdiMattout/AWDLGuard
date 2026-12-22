#include "events.hpp"

#include <algorithm>

namespace awdl {

std::time_t local_midnight(std::time_t now) {
    std::tm tm{};
    ::localtime_r(&now, &tm);
    tm.tm_hour = tm.tm_min = tm.tm_sec = 0;
    tm.tm_isdst = -1;  // midnight may be on the other side of a clock change
    return std::mktime(&tm);
}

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
