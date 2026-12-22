#include "stats.hpp"

#include "json.hpp"

#include <algorithm>
#include <cmath>

namespace awdl {

LatencyStats compute_stats(const std::deque<double>& samples, std::size_t window) {
    LatencyStats s;
    if (samples.empty()) return s;
    s.last = samples.back();

    const std::vector<double> recent(samples.end() - static_cast<std::ptrdiff_t>(std::min(samples.size(), window)), samples.end());
    const LatencySummary summary = summarize(recent);
    s.avg = summary.avg;
    s.max = summary.max;
    s.jitter = summary.jitter;
    s.loss = summary.loss;
    for (const double v : recent)
        if (v >= 0) s.min = s.min < 0 ? v : std::min(s.min, v);
    return s;
}

double percentile(std::vector<double> values, double p) {
    if (values.empty()) return -1;
    std::sort(values.begin(), values.end());
    const double rank = std::ceil(std::clamp(p, 0.0, 100.0) / 100.0 * static_cast<double>(values.size()));
    const std::size_t idx = rank < 1 ? 0 : static_cast<std::size_t>(rank) - 1;
    return values[std::min(idx, values.size() - 1)];
}

LatencySummary summarize(const std::vector<double>& samples) {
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
    const double threshold = s.p50 + kSpikeMs;
    s.spikes = static_cast<std::size_t>(std::count_if(ok.begin(), ok.end(), [&](double v) { return v > threshold; }));
    return s;
}

std::string to_json(const LatencySummary& s) {
    return JsonObject()
        .add("n", s.n).add("lost", s.lost)
        .add("avg", s.avg).add("p50", s.p50).add("p95", s.p95).add("max", s.max).add("jitter", s.jitter)
        .add("loss", s.loss, 4)  // one ping in a day is 0.0012%
        .add("spikes", s.spikes)
        .str();
}

}  // namespace awdl
