#pragma once

#include <cstddef>
#include <deque>
#include <string>
#include <vector>

namespace awdl {

// All values in milliseconds except loss (percent). -1 means "no data".
struct LatencyStats {
    double last = -1;    // newest sample overall (may be -1 if it was lost)
    double avg = -1;
    double min = -1;
    double max = -1;
    double jitter = -1;  // mean absolute difference between consecutive successful samples
    double loss = -1;    // percent of lost samples
};

// samples are round-trip times in ms, negative for a lost probe. Everything
// but `last` covers only the newest `window` samples. A lost probe breaks the
// jitter chain, so the samples on either side of it are not compared.
LatencyStats compute_stats(const std::deque<double>& samples, std::size_t window);

// A sample counts as a spike when it is more than this far above the median.
inline constexpr double kSpikeMs = 30.0;

// Summary of a set of probes (ms, negative = lost). -1 means "no data".
struct LatencySummary {
    std::size_t n = 0;       // probes, lost ones included
    std::size_t lost = 0;
    double avg = -1;
    double p50 = -1;
    double p95 = -1;
    double max = -1;
    double jitter = -1;      // as in LatencyStats
    double loss = -1;        // percent
    std::size_t spikes = 0;  // successful probes above the spike threshold
};

// Nearest-rank percentile (p in 0..100) of the given values; -1 if empty.
double percentile(std::vector<double> values, double p);

// spike_threshold_ms < 0 means "this set's own median + kSpikeMs".
LatencySummary summarize(const std::vector<double>& samples, double spike_threshold_ms = -1);

// {"n":..,"lost":..,"avg":..,"p50":..,"p95":..,"max":..,"jitter":..,"loss":..,"spikes":..}
std::string to_json(const LatencySummary& s);

}  // namespace awdl
