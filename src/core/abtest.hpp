#pragma once

#include "stats.hpp"

#include <chrono>
#include <ctime>
#include <optional>
#include <string>
#include <vector>

namespace awdl {

struct AbResult {
    std::time_t when = 0;  // wall-clock end time
    int seconds = 0;       // length of each phase
    LatencySummary allow;  // AWDL allowed
    LatencySummary block;  // AWDL blocked
};

// "How much ping does blocking AWDL save?": probes with AWDL allowed for N
// seconds, then blocked for N seconds, and compares the two. Spikes in both
// phases are counted against the blocked phase's median + kSpikeMs, so they
// share one baseline. The daemon drives it and acts on phase changes.
class AbTest {
public:
    enum class Phase { Idle, Allow, Block };
    using clock = std::chrono::steady_clock;
    static constexpr int kMinSeconds = 2;
    static constexpr int kMaxSeconds = 300;

    bool start(clock::time_point now, int seconds_per_phase);  // false if running or bad length
    void cancel();
    Phase phase() const { return phase_; }
    int seconds_per_phase() const { return seconds_; }
    int remaining(clock::time_point now) const;  // whole test, in seconds

    void add_sample(double rtt_ms);  // counted toward the current phase

    // Moves Allow -> Block -> Idle as time passes; returns the result once,
    // when the Block phase ends, unless a phase got no samples (say the Mac
    // slept through it): then the test just ends, with no result.
    std::optional<AbResult> tick(clock::time_point now, std::time_t wall_now);

private:
    Phase phase_ = Phase::Idle;
    int seconds_ = 0;
    clock::time_point started_{};
    std::vector<double> allow_, block_;
};

const char* phase_name(AbTest::Phase p);

// One line of text per result, for the daemon's state file.
std::string serialize_ab_result(const AbResult& r);
std::optional<AbResult> parse_ab_result(const std::string& line);

}  // namespace awdl
