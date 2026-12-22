import Charts
import SwiftUI

// The latency charts. What they draw is worked out in Logic/ChartData.swift.

// The last 2 minutes, newest at the right edge. `compact` (the menu bar panel)
// leaves out the time labels, the legend and the readout.
struct LiveChartView: View {
    var samples: [Double]
    var compact = false
    @State private var pointer: Double?

    var body: some View {
        let data = LiveChart(samples: samples, maxSteps: compact ? 3 : 4)
        let readout = pointer.flatMap { data.readout(at: $0) }
        VStack(alignment: .leading, spacing: 8) {
            if !compact {
                ChartHeader(legend: [.ping, .average, .lost], readout: readout)
            }
            chart(data, marked: readout == nil ? nil : pointer?.rounded())
                .overlay {
                    if data.isWaiting { ChartMessage(text: "Waiting for the first pings…") }
                }
        }
    }

    private func chart(_ data: LiveChart, marked: Double?) -> some View {
        Chart {
            if let average = data.average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(ChartKey.average.color)
                    .lineStyle(ChartKey.averageLine)
            }
            ForEach(data.lost, id: \.self) { x in
                RuleMark(x: .value("Seconds", x))
                    .foregroundStyle(ChartKey.lost.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if !data.isWaiting { PingLine(points: data.points) }
            if let marked { PointerLine(x: marked) }
        }
        .chartXScale(domain: -Double(LiveChart.seconds - 1)...0)
        .chartXAxis {
            if !compact {
                AxisMarks(values: [-Double(LiveChart.seconds - 1), -60, 0]) { value in
                    AxisValueLabel(anchor: [.topLeading, .top, .topTrailing][value.index]) {
                        AxisText(["2 min ago", "1 min ago", "now"][value.index])
                    }
                }
            }
        }
        .milliseconds(data.scale)
        .onChartPointer($pointer)
    }
}

// Minute by minute, over the last hour or day.
struct HistoryChartView: View {
    var minutes: [MinuteBucket]
    var range: LatencyRange
    @State private var pointer: Double?

    var body: some View {
        let data = HistoryChart(minutes: minutes, span: range.span, end: Date().timeIntervalSince1970)
        let readout = pointer.flatMap { data.readout(at: $0) }
        VStack(alignment: .leading, spacing: 8) {
            ChartHeader(legend: [.ping, .slowest, .spike, .lost], readout: readout)
            chart(data, marked: readout == nil ? nil : pointer)
                .overlay {
                    if data.isEmpty { ChartMessage(text: "No data for this period yet") }
                }
        }
    }

    private func chart(_ data: HistoryChart, marked: Double?) -> some View {
        Chart {
            ForEach(data.points) { p in
                AreaMark(x: .value("Time", p.x), yStart: .value("Average", p.ms), yEnd: .value("Slowest 5%", p.high),
                         series: .value("Run", p.run))
                    .foregroundStyle(ChartKey.slowest.color)
            }
            // A strip along the bottom: height would read as milliseconds.
            ForEach(data.lossy, id: \.self) { t in
                RectangleMark(xStart: .value("Time", t - 30), xEnd: .value("Time", t + 30),
                              yStart: .value("Lost", 0), yEnd: .value("Lost", data.scale.top * 0.04))
                    .foregroundStyle(ChartKey.lost.color)
            }
            PingLine(points: data.points)
            ForEach(data.spikes) { s in
                PointMark(x: .value("Time", s.t), y: .value("Slowest", s.ms))
                    .foregroundStyle(ChartKey.spike.color)
                    .symbolSize(25)
            }
            if let marked { PointerLine(x: marked) }
        }
        .chartXScale(domain: data.start...data.end)
        .chartXAxis {
            AxisMarks(values: ChartTime.ticks(from: data.start, to: data.end, every: range.timeStep)) { value in
                AxisTick(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color(nsColor: .separatorColor))
                AxisValueLabel(anchor: .top) { AxisText(Fmt.time(value.as(Double.self) ?? 0)) }
            }
        }
        .milliseconds(data.scale)
        .onChartPointer($pointer)
    }
}

// MARK: - Shared parts

// What each mark stands for; the legend and the marks take their colours from here.
private enum ChartKey: String {
    case ping = "Ping", average = "Average", slowest = "Slowest 5%", spike = "Spike", lost = "Lost pings"

    static let averageLine = StrokeStyle(lineWidth: 1, dash: [4, 3])

    var color: Color {
        switch self {
        case .ping: return .accentColor
        case .average: return .secondary
        case .slowest: return .accentColor.opacity(0.2)
        case .spike: return Tone.orange.color
        case .lost: return Tone.red.color.opacity(0.7)
        }
    }

    @ViewBuilder var swatch: some View {
        switch self {
        case .ping: Capsule().fill(color).frame(width: 12, height: 2)
        case .average:
            Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 14, y: 1)) }
                .stroke(color, style: Self.averageLine).frame(width: 14, height: 2)
        case .slowest: RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 8)
        case .spike: Circle().fill(color).frame(width: 6, height: 6)
        case .lost: Rectangle().fill(color).frame(width: 2, height: 10)
        }
    }
}

// The legend, and on the right what is under the pointer.
private struct ChartHeader: View {
    var legend: [ChartKey]
    var readout: String?

    var body: some View {
        HStack(spacing: 14) {
            ForEach(legend, id: \.self) { key in
                HStack(spacing: 5) {
                    key.swatch
                    Text(key.rawValue)
                }
            }
            Spacer()
            if let readout { Text(readout).monospacedDigit().foregroundColor(.primary) }
        }
        .font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
    }
}

private struct ChartMessage: View {
    var text: String
    var body: some View { Text(text).font(.system(size: 12)).foregroundColor(.secondary) }
}

private struct AxisText: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 10)).monospacedDigit().foregroundColor(.secondary) }
}

private struct PingLine: ChartContent {
    var points: [ChartPoint]

    var body: some ChartContent {
        ForEach(points) { p in
            LineMark(x: .value("Time", p.x), y: .value("Ping", p.ms), series: .value("Run", p.run))
                .foregroundStyle(ChartKey.ping.color)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            if p.alone {
                PointMark(x: .value("Time", p.x), y: .value("Ping", p.ms))
                    .foregroundStyle(ChartKey.ping.color)
                    .symbolSize(16)
            }
        }
    }
}

private struct PointerLine: ChartContent {
    var x: Double

    var body: some ChartContent {
        RuleMark(x: .value("Pointer", x)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1))
    }
}

private extension View {
    // The vertical scale: a faint line and a label at every step, the top one with its unit.
    func milliseconds(_ scale: ChartScale) -> some View {
        chartYScale(domain: 0...scale.top)
            .chartYAxis {
                AxisMarks(position: .leading, values: scale.lines) { value in
                    let ms = value.as(Double.self) ?? 0
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color(nsColor: .separatorColor).opacity(ms == 0 ? 1 : 0.5))
                    AxisValueLabel { AxisText(String(format: ms == scale.top ? "%.0f ms" : "%.0f", ms)) }
                }
            }
    }

    // Keeps `x` at the chart position under the pointer (nil when it leaves).
    func onChartPointer(_ x: Binding<Double?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let p) = phase {
                        x.wrappedValue = proxy.value(atX: p.x - geo[proxy.plotAreaFrame].minX, as: Double.self)
                    } else {
                        x.wrappedValue = nil
                    }
                }
            }
        }
    }
}
