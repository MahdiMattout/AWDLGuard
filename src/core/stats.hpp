#pragma once

#include <cstddef>
#include <deque>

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

}  // namespace awdl
