import Foundation

// What the Latency tab shows, besides its chart (ChartData.swift).

enum LatencyRange: Int, CaseIterable {
    case twoMinutes = 0, hour, day

    var label: String { ["2 minutes", "1 hour", "24 hours"][rawValue] }
    var span: Double { [120, 3600, 86400][rawValue] }
    var timeStep: Double { [60, 900, 14400][rawValue] }  // between the chart's time labels
}

struct LatencyInfo {
    var title: String
    var avg: String, p50: String, p95: String, max: String, jitter: String
    var loss: Styled
    var spikes: String
    var caption: String

    init(range: LatencyRange, status: DaemonStatus?, history: HistoryReply?) {
        let summary: LatencySummary?
        switch range {
        case .twoMinutes:
            title = "Last 2 minutes"
            summary = status?.summary
        case .hour:
            title = "Last hour, per minute"
            summary = history?.lastHour
        case .day:
            title = "Last 24 hours, per minute"
            summary = history?.lastDay
        }
        avg = Fmt.ms(summary?.avg)
        p50 = Fmt.ms(summary?.p50)
        p95 = Fmt.ms(summary?.p95)
        max = Fmt.ms(summary?.max)
        jitter = Fmt.ms(summary?.jitter)
        loss = Fmt.loss(summary.map { $0.loss ?? 0 }, decimals: 1)
        spikes = summary.map { Fmt.count($0.spikes) } ?? "—"
        let target = status?.target ?? "an internet server"
        caption = "Your ping to \(target), measured once a second. AWDL typically shows up as spikes at regular intervals."
    }
}
