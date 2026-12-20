import Charts
import SwiftUI

// The last 2 minutes, one probe per second, newest at the right edge. The line
// breaks across lost probes, which show as red ticks; the green line is the average.
struct LiveLatencyChart: View {
    static let capacity = 120  // matches the daemon's report size
    var samples: [Double]

    private struct Point: Identifiable {
        var id: Int
        var x: Int
        var value: Double
        var run: Int
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.25)))
            if samples.count < 2 {
                Text("Waiting for samples…").font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary)
            } else {
                chart.padding(.horizontal, 6).padding(.vertical, 8)
            }
        }
    }

    private var chart: some View {
        let ok = samples.filter { $0 >= 0 }
        let top = max(50, ((ok.max() ?? 0) * 1.2 / 10).rounded(.up) * 10)
        let avg = ok.isEmpty ? -1 : ok.reduce(0, +) / Double(ok.count)
        let n = samples.count
        var points: [Point] = []
        var lost: [Int] = []
        var run = 0
        for (i, v) in samples.enumerated() {
            let x = i - (n - 1)
            if v < 0 {
                lost.append(x)
                run += 1
            } else {
                points.append(Point(id: i, x: x, value: min(v, top), run: run))
            }
        }
        return Chart {
            RuleMark(y: .value("mid", top / 2))
                .foregroundStyle(Color(nsColor: .separatorColor))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            if avg >= 0 {
                RuleMark(y: .value("avg", min(avg, top)))
                    .foregroundStyle(Color(nsColor: .systemGreen).opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(lost, id: \.self) { x in
                RuleMark(x: .value("t", x))
                    .foregroundStyle(Color(nsColor: .systemRed).opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(points) { p in
                LineMark(x: .value("t", p.x), y: .value("ms", p.value), series: .value("run", p.run))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
        .chartXScale(domain: -(Self.capacity - 1)...0)
        .chartYScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .overlay(alignment: .topLeading) {
            Text(String(format: "%.0f ms", top)).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary)
        }
        .overlay(alignment: .leading) {
            Text(String(format: "%.0f", top / 2)).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary)
                .offset(y: -7)
        }
    }
}

// Per-minute history: average line, a band up to each minute's p95, red bars
// for lost probes and orange dots for minutes with spikes.
struct HistoryChart: View {
    var buckets: [MinuteBucket]
    var span: Double
    var end: Double

    private struct Minute: Identifiable {
        var id: Double { t }
        var t: Double
        var avg: Double
        var p95: Double
        var run: Int
    }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        let start = end - span
        let shown = buckets.filter { $0.t + 60 > start && $0.t <= end }
        let peak = shown.map { max($0.summary.p95 ?? 0, $0.summary.avg ?? 0) }.max() ?? 0
        let top = max(50, (peak * 1.15 / 10).rounded(.up) * 10)

        // Contiguous runs of minutes with data (a gap of more than a minute breaks the line).
        var minutes: [Minute] = []
        var run = 0
        var prev = -1.0
        for b in shown {
            let avg = b.summary.avg ?? -1
            if avg < 0 || (prev >= 0 && b.t - prev > 61) { run += 1 }
            if avg >= 0 { minutes.append(Minute(t: b.t + 30, avg: min(avg, top), p95: min(max(b.summary.p95 ?? avg, 0), top), run: run)) }
            prev = b.t
        }
        let runSizes = Dictionary(grouping: minutes, by: \.run).mapValues(\.count)
        let lossy = shown.filter { ($0.summary.loss ?? 0) > 0 }
        let spiky = shown.filter { ($0.summary.spikes ?? 0) > 0 }
        let ticks = (0...4).map { start + span * Double($0) / 4 }

        return Chart {
            ForEach(minutes) { m in
                AreaMark(x: .value("t", m.t), yStart: .value("avg", m.avg), yEnd: .value("p95", m.p95),
                         series: .value("run", m.run))
                    .foregroundStyle(Color.accentColor.opacity(0.18))
            }
            ForEach(minutes) { m in
                LineMark(x: .value("t", m.t), y: .value("ms", m.avg), series: .value("run", m.run))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                if runSizes[m.run] == 1 {
                    PointMark(x: .value("t", m.t), y: .value("ms", m.avg))
                        .foregroundStyle(Color.accentColor)
                        .symbolSize(16)
                }
            }
            ForEach(lossy, id: \.t) { b in
                RectangleMark(x: .value("t", b.t + 30), yStart: .value("ms", 0),
                              yEnd: .value("loss", max((b.summary.loss ?? 0) / 100 * top, top * 0.02)),
                              width: .ratio(1))
                    .foregroundStyle(Color(nsColor: .systemRed).opacity(0.55))
            }
            ForEach(spiky, id: \.t) { b in
                PointMark(x: .value("t", b.t + 30), y: .value("ms", top))
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .symbolSize(25)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisValueLabel {
                    if let t = value.as(Double.self) {
                        Text(abs(t - end) < 1 ? "now" : Self.timeFormat.string(from: Date(timeIntervalSince1970: t)))
                            .font(.system(size: 10).monospacedDigit())
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: (0...4).map { top * Double($0) / 4 }) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: (value.as(Double.self) ?? 0) > 0 ? [2, 3] : []))
                    .foregroundStyle(Color(nsColor: .separatorColor))
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(String(format: "%.0f", v)).font(.system(size: 10).monospacedDigit()) }
                }
            }
        }
        .chartPlotStyle { plot in
            plot.overlay {
                if minutes.isEmpty && lossy.isEmpty {
                    Text("No data for this period yet").font(.system(size: 12)).foregroundColor(.secondary)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text("ms").font(.system(size: 10)).foregroundColor(.secondary).offset(x: 0, y: -14)
        }
        .padding(.top, 14)
    }
}
