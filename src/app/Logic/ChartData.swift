import Foundation

// What the latency charts draw. The views (UI/Charts.swift) only turn this into marks.

// A chart's vertical scale: 0 to a round number above the highest value.
struct ChartScale: Equatable {
    var step: Double
    var top: Double
    var lines: [Double] { Array(stride(from: 0, through: top, by: step)) }

    init(peak: Double, maxSteps: Int) {
        let needed = Swift.max(40, (peak.isFinite ? peak : 0) * 1.1)
        var unit = 10.0
        while true {
            for step in [unit, unit * 2, unit * 2.5, unit * 5] where (needed / step).rounded(.up) <= Double(maxSteps) {
                self.step = step
                top = (needed / step).rounded(.up) * step
                return
            }
            unit *= 10
        }
    }
}

enum ChartTime {
    // The round clock times (:00, :15, … for 900 s) from `start` to `end`.
    static func ticks(from start: Double, to end: Double, every step: Double, zone: TimeZone = .current) -> [Double] {
        let offset = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: end)))
        let first = ((start + offset) / step).rounded(.up) * step - offset
        return Array(stride(from: first, through: end, by: step))
    }
}

// Points joined by a line only within the same `run`. A point `alone` in its run needs a dot to be seen.
struct ChartPoint: Identifiable {
    var x: Double
    var ms: Double
    var high: Double  // top of the band; same as `ms` where there is none
    var run: Int
    var alone = false

    var id: Double { x }

    static func markAlone(_ points: [ChartPoint]) -> [ChartPoint] {
        let sizes = Dictionary(grouping: points, by: \.run).mapValues(\.count)
        return points.map { p in
            var p = p
            p.alone = sizes[p.run] == 1
            return p
        }
    }
}

// The last 2 minutes, one ping per second: x is seconds before now, so the newest is at 0.
struct LiveChart {
    static let seconds = 120  // matches the daemon's report size
    private(set) var points: [ChartPoint] = []
    private(set) var lost: [Double] = []
    private(set) var average: Double?
    let scale: ChartScale
    private let samples: [Double]

    var isWaiting: Bool { samples.count < 2 }  // too few for a line

    init(samples: [Double], maxSteps: Int = 4) {
        self.samples = samples
        let answered = samples.filter { $0 >= 0 }
        scale = ChartScale(peak: answered.max() ?? 0, maxSteps: maxSteps)
        if !answered.isEmpty { average = answered.reduce(0, +) / Double(answered.count) }
        var run = 0
        for (i, ms) in samples.enumerated() {
            let x = Double(i - (samples.count - 1))
            if ms < 0 {
                lost.append(x)
                run += 1
            } else {
                points.append(ChartPoint(x: x, ms: ms, high: ms, run: run))
            }
        }
        points = ChartPoint.markAlone(points)
    }

    // "12s ago: 47 ms" for the ping nearest to `x`; nil where there is none.
    func readout(at x: Double) -> String? {
        let ago = -Int(x.rounded())
        guard ago >= 0, ago < samples.count else { return nil }
        let ms = samples[samples.count - 1 - ago]
        return (ago == 0 ? "Now" : "\(ago)s ago") + ": " + (ms < 0 ? "lost" : Fmt.ms(ms))
    }
}

// Minute by minute: the average, a band up to what the slowest 5% exceeded, spikes, and minutes with lost pings.
struct HistoryChart {
    static let highestSpike = 100.0  // spikes above this don't stretch the scale; they sit at its top

    struct Spike: Identifiable {
        var t: Double
        var ms: Double
        var id: Double { t }
    }

    let start: Double
    let end: Double
    let scale: ChartScale
    private(set) var points: [ChartPoint] = []
    private(set) var spikes: [Spike] = []
    private(set) var lossy: [Double] = []
    private let minutes: [MinuteBucket]

    var isEmpty: Bool { points.isEmpty && lossy.isEmpty }

    init(minutes all: [MinuteBucket], span: Double, end: Double, maxSteps: Int = 4) {
        let start = end - span
        (self.start, self.end) = (start, end)
        minutes = all.filter { $0.t + 60 > start && $0.t <= end }

        let spiky = minutes.filter { ($0.summary.spikes ?? 0) > 0 }
        let usual = minutes.map { Swift.max($0.summary.avg ?? 0, $0.summary.p95 ?? 0) }.max() ?? 0
        let highest = spiky.map { $0.summary.max ?? 0 }.max() ?? 0
        let scale = ChartScale(peak: Swift.max(usual, Swift.min(highest, Self.highestSpike)), maxSteps: maxSteps)
        self.scale = scale

        // Marks sit in the middle of their minute. A minute without data, or without an answer, breaks the line.
        var run = 0
        var previous: Double?
        for m in minutes {
            let avg = m.summary.avg ?? -1
            if let previous, avg < 0 || m.t - previous > 61 { run += 1 }
            if avg >= 0 {
                points.append(ChartPoint(x: m.t + 30, ms: avg, high: Swift.max(m.summary.p95 ?? avg, avg), run: run))
            }
            previous = m.t
        }
        points = ChartPoint.markAlone(points)
        spikes = spiky.map { Spike(t: $0.t + 30, ms: Swift.min($0.summary.max ?? 0, scale.top)) }
        lossy = minutes.filter { ($0.summary.lost ?? 0) > 0 }.map { $0.t + 30 }
    }

    // What happened in the minute at `t`; nil where there is no data.
    func readout(at t: Double) -> String? {
        guard let m = minutes.last(where: { $0.t <= t && t < $0.t + 60 }) else { return nil }
        let s = m.summary
        let lost = s.lost ?? 0, spikes = s.spikes ?? 0
        var parts: [String] = []
        if let avg = s.avg, avg >= 0 {
            parts.append("\(Fmt.ms(avg)), slowest 5% over \(Fmt.ms(s.p95))")
            if spikes > 0 { parts.append("\(Fmt.plural(spikes, "spike")) up to \(Fmt.ms(s.max))") }
            if lost > 0 { parts.append(Fmt.plural(lost, "lost ping")) }
        } else {
            parts.append("all pings lost")
        }
        return "\(Fmt.time(m.t)): " + parts.joined(separator: ", ")
    }
}
