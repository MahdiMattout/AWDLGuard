#include "abtest.hpp"

#include <cstdio>
#include <sstream>

namespace awdl {

bool AbTest::start(clock::time_point now, int seconds_per_phase) {
    if (phase_ != Phase::Idle || seconds_per_phase < kMinSeconds || seconds_per_phase > kMaxSeconds) return false;
    phase_ = Phase::Allow;
    seconds_ = seconds_per_phase;
    started_ = now;
    allow_.clear();
    block_.clear();
    return true;
}

void AbTest::cancel() {
    phase_ = Phase::Idle;
    allow_.clear();
    block_.clear();
}

int AbTest::remaining(clock::time_point now) const {
    if (phase_ == Phase::Idle) return 0;
    const auto end = started_ + std::chrono::seconds(2 * seconds_);
    const auto left = std::chrono::duration_cast<std::chrono::seconds>(end - now).count();
    return left > 0 ? static_cast<int>(left) : 0;
}

void AbTest::add_sample(double rtt_ms) {
    if (phase_ == Phase::Allow) allow_.push_back(rtt_ms);
    else if (phase_ == Phase::Block) block_.push_back(rtt_ms);
}

std::optional<AbResult> AbTest::tick(clock::time_point now, std::time_t wall_now) {
    if (phase_ == Phase::Allow && now >= started_ + std::chrono::seconds(seconds_)) phase_ = Phase::Block;
    if (phase_ != Phase::Block || now < started_ + std::chrono::seconds(2 * seconds_)) return std::nullopt;
    if (allow_.empty() || block_.empty()) {  // e.g. the Mac slept through a phase: nothing to compare
        cancel();
        return std::nullopt;
    }

    AbResult r;
    r.when = wall_now;
    r.seconds = seconds_;
    const LatencySummary baseline = summarize(block_);
    const double threshold = baseline.p50 >= 0 ? baseline.p50 + kSpikeMs : -1;
    r.allow = summarize(allow_, threshold);
    r.block = summarize(block_, threshold);
    cancel();
    return r;
}

const char* phase_name(AbTest::Phase p) {
    switch (p) {
        case AbTest::Phase::Allow: return "allow";
        case AbTest::Phase::Block: return "block";
        case AbTest::Phase::Idle: break;
    }
    return "idle";
}

namespace {

void write_summary(std::ostringstream& o, const LatencySummary& s) {
    char buf[400];
    std::snprintf(buf, sizeof buf, " %zu %zu %.17g %.17g %.17g %.17g %.17g %.17g %zu", s.n, s.lost, s.avg, s.p50, s.p95,
                  s.max, s.jitter, s.loss, s.spikes);
    o << buf;
}

bool read_summary(std::istringstream& in, LatencySummary& s) {
    return static_cast<bool>(in >> s.n >> s.lost >> s.avg >> s.p50 >> s.p95 >> s.max >> s.jitter >> s.loss >> s.spikes);
}

}  // namespace

std::string serialize_ab_result(const AbResult& r) {
    std::ostringstream o;
    o << "ab1 " << r.when << " " << r.seconds;
    write_summary(o, r.allow);
    write_summary(o, r.block);
    return o.str();
}

std::optional<AbResult> parse_ab_result(const std::string& line) {
    std::istringstream in(line);
    std::string tag;
    AbResult r;
    if (!(in >> tag) || tag != "ab1" || !(in >> r.when >> r.seconds)) return std::nullopt;
    if (!read_summary(in, r.allow) || !read_summary(in, r.block)) return std::nullopt;
    return r;
}

}  // namespace awdl
