#include "stats.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>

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

namespace awdl {

double percentile(std::vector<double> values, double p) {
    if (values.empty()) return -1;
    std::sort(values.begin(), values.end());
    const double rank = std::ceil(std::clamp(p, 0.0, 100.0) / 100.0 * static_cast<double>(values.size()));
    const std::size_t idx = rank < 1 ? 0 : static_cast<std::size_t>(rank) - 1;
    return values[std::min(idx, values.size() - 1)];
}

LatencySummary summarize(const std::vector<double>& samples, double spike_threshold_ms) {
    LatencySummary s;
    s.n = samples.size();
    std::vector<double> ok;
    ok.reserve(samples.size());
    double sum = 0, jitter_sum = 0, prev = -1;
    std::size_t jitter_n = 0;
    for (const double v : samples) {
        if (v < 0) {
            ++s.lost;
            prev = -1;
            continue;
        }
        ok.push_back(v);
        sum += v;
        s.max = std::max(s.max, v);
        if (prev >= 0) {
            jitter_sum += std::fabs(v - prev);
            ++jitter_n;
        }
        prev = v;
    }
    if (s.n) s.loss = 100.0 * static_cast<double>(s.lost) / static_cast<double>(s.n);
    if (ok.empty()) return s;
    s.avg = sum / static_cast<double>(ok.size());
    if (jitter_n) s.jitter = jitter_sum / static_cast<double>(jitter_n);
    s.p50 = percentile(ok, 50);
    s.p95 = percentile(ok, 95);
    const double threshold = spike_threshold_ms >= 0 ? spike_threshold_ms : s.p50 + kSpikeMs;
    s.spikes = static_cast<std::size_t>(std::count_if(ok.begin(), ok.end(), [&](double v) { return v > threshold; }));
    return s;
}

std::string to_json(const LatencySummary& s) {
    char buf[256];
    std::snprintf(buf, sizeof buf,
                  "{\"n\":%zu,\"lost\":%zu,\"avg\":%.2f,\"p50\":%.2f,\"p95\":%.2f,\"max\":%.2f,"
                  "\"jitter\":%.2f,\"loss\":%.4f,\"spikes\":%zu}",  // loss: 1 probe in a day is 0.0012%
                  s.n, s.lost, s.avg, s.p50, s.p95, s.max, s.jitter, s.loss, s.spikes);
    return buf;
}

}  // namespace awdl
