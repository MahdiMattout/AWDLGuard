#include "stats.hpp"

#include <algorithm>
#include <cmath>

namespace awdl {

LatencyStats compute_stats(const std::deque<double>& samples, std::size_t window) {
    LatencyStats s;
    const std::size_t n = std::min(samples.size(), window);
    double sum = 0, jitter_sum = 0, prev = -1;
    std::size_t ok = 0, lost = 0, jitter_n = 0;
    for (std::size_t i = samples.size() - n; i < samples.size(); ++i) {
        const double v = samples[i];
        if (v < 0) {
            ++lost;
            prev = -1;
            continue;
        }
        ++ok;
        sum += v;
        s.min = (s.min < 0) ? v : std::min(s.min, v);
        s.max = std::max(s.max, v);
        if (prev >= 0) {
            jitter_sum += std::fabs(v - prev);
            ++jitter_n;
        }
        prev = v;
    }
    if (!samples.empty()) s.last = samples.back();
    if (ok) s.avg = sum / static_cast<double>(ok);
    if (jitter_n) s.jitter = jitter_sum / static_cast<double>(jitter_n);
    if (n) s.loss = 100.0 * static_cast<double>(lost) / static_cast<double>(n);
    return s;
}

}  // namespace awdl
