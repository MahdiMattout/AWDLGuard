#include "recorder.hpp"

namespace awdl {

namespace {
constexpr std::size_t kRecentPings = 300;  // 5 minutes, one a second
}

void Recorder::ping(double rtt_ms, std::time_t now) {
    recent_.push_back(rtt_ms);
    if (recent_.size() > kRecentPings) recent_.pop_front();
    history_.add(rtt_ms, now);
    sessions_.add_sample(rtt_ms);
}

void Recorder::blocked(const char* reason, std::time_t now) {
    events_.add(now, reason);
    sessions_.add_block();
}

}  // namespace awdl
