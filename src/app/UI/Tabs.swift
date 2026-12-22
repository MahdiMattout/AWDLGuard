import AppKit
import SwiftUI

// MARK: - Overview

struct OverviewTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let status = model.status {
            let now = Date().timeIntervalSince1970
            TabPage {
                protection(ProtectionInfo(status: status))
                connection(ConnectionInfo(status: status), samples: status.samples ?? [])
                HStack(spacing: 14) {
                    playing(PlayingInfo.rows(status: status, games: model.games, now: now))
                    blocked(BlockedInfo(status: status, now: now))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func protection(_ info: ProtectionInfo) -> some View {
        Card(padding: 16) {
            HStack(spacing: 14) {
                Image(systemName: info.symbol).font(.system(size: 34)).foregroundColor(info.tone.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title).font(.system(size: 22, weight: .bold))
                    Text(info.detail).font(.system(size: 12)).foregroundColor(.secondary)
                    if let problem = info.problem {
                        Text(problem).font(.system(size: 12)).foregroundColor(Tone.orange.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Block AWDL").font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
                BlockSwitch(info: info)
            }
        }
    }

    // The verdict and its numbers over the live graph, which takes the spare height.
    private func connection(_ info: ConnectionInfo, samples: [Double]) -> some View {
        Card(fillHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 3) {
                        Verdict(info: info, size: 15)
                        Text(info.detail).font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Stat("Ping now", info.now, help: Explain.now)
                    Stat("Average", info.average, help: Explain.average)
                    Stat("Slowest 5%", info.slowest, help: Explain.slowest)
                    Stat("Jitter", info.jitter, help: Explain.jitter)
                    Stat("Lost pings", info.loss, help: Explain.loss)
                }
                LiveChartView(samples: samples).frame(minHeight: 120, maxHeight: .infinity)
            }
        }
    }

    private func playing(_ rows: [PlayingInfo.Row]) -> some View {
        Card(fillHeight: true) {
            cardRow(button: "Apps", tab: .apps) {
                SectionTitle("Playing now")
                if rows.isEmpty {
                    Text("No games or streaming apps running.").font(.system(size: 12)).foregroundColor(.secondary)
                }
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.name).font(.system(size: 13)).lineLimit(1)
                        Text(row.detail).font(.system(size: 11)).monospacedDigit().foregroundColor(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }

    private func blocked(_ info: BlockedInfo) -> some View {
        Card(fillHeight: true) {
            cardRow(button: "Activity", tab: .activity) {
                SectionTitle("AWDL blocked")
                Text(info.title).font(.system(size: 13))
                Text(info.detail).font(.system(size: 11)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cardRow<Content: View>(button: String, tab: DashboardTab, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) { content() }.frame(maxWidth: .infinity, alignment: .leading)
            Button(button) { model.selectedTab = tab }
        }
    }
}

// MARK: - Latency

struct LatencyTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let range = model.latencyRange
        let info = LatencyInfo(range: range, status: model.status, history: model.history)
        TabPage {
            HStack(spacing: 10) {
                Text(info.title).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Picker("Range", selection: $model.latencyRange) {
                    ForEach(LatencyRange.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            Card(padding: 12, fillHeight: true) {
                Group {
                    if range == .twoMinutes {
                        LiveChartView(samples: model.status?.samples ?? [])
                    } else {
                        HistoryChartView(minutes: model.history?.minutes ?? [], range: range)
                    }
                }
                .frame(minHeight: 200, maxHeight: .infinity)
            }

            HStack(spacing: 8) {
                StatCard("Average", info.avg, help: Explain.average)
                StatCard("Median", info.p50, help: Explain.median)
                StatCard("Slowest 5%", info.p95, help: Explain.slowest)
                StatCard("Slowest", info.max, help: Explain.max)
                StatCard("Jitter", info.jitter, help: Explain.jitter)
                StatCard("Lost pings", info.loss, help: Explain.loss)
                StatCard("Spikes", info.spikes, help: Explain.spikes)
            }

            Text(info.caption).font(.system(size: 11)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Apps

struct AppsTab: View {
    @EnvironmentObject private var model: AppModel
    private static let activeDot = dot(.systemGreen)
    private static let finishedDot = dot(.tertiaryLabelColor)

    private static func dot(_ color: NSColor) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
    }

    var body: some View {
        TabPage {
            if model.status != nil { games(AppsInfo.gameRows(model.games, now: Date().timeIntervalSince1970)) }
            networkUsage
            if let status = model.status { appleFeatures(AppsInfo.features(status: status)) }
        }
    }

    @ViewBuilder private func games(_ rows: [AppsInfo.GameRow]) -> some View {
        SectionTitle("Games & streaming", "latency is measured while each one runs")
        DataTable(columns: [
            // Fits the narrowest window; the first column takes the rest.
            DataColumn(title: "Name", width: 120, icon: true),
            DataColumn(title: "Kind", width: 72),
            DataColumn(title: "Started", width: 142),
            DataColumn(title: "Duration", width: 66, trailing: true),
            DataColumn(title: "Average", width: 58, trailing: true),
            DataColumn(title: "Slowest 5%", width: 74, trailing: true),
            DataColumn(title: "Spikes", width: 48, trailing: true),
            DataColumn(title: "AWDL blocked", width: 88, trailing: true),
        ], rows: rows.map { g in
            DataRow(cells: [Styled(g.name), Styled(g.kind), g.start, Styled(g.duration), Styled(g.avg), Styled(g.p95),
                            Styled(g.spikes), Styled(g.blocks)],
                    icon: g.active ? Self.activeDot : Self.finishedDot)
        })
        .tableChrome(empty: AppsInfo.gamesEmptyText, isEmpty: rows.isEmpty)
        .frame(height: 150)
    }

    @ViewBuilder private var networkUsage: some View {
        SectionTitle("Network usage", "all apps, live, refreshed every few seconds")
        DataTable(columns: [
            DataColumn(title: "App", width: 240, icon: true),
            DataColumn(title: "Kind", width: 90),
            DataColumn(title: "Download", width: 100, trailing: true),
            DataColumn(title: "Upload", width: 100, trailing: true),
        ], rows: model.netRows.map { n in
            DataRow(cells: [Styled(n.row.app), n.row.kind, Styled(n.row.down), Styled(n.row.up)],
                    icon: n.icon)
        })
        .tableChrome(empty: model.netEmptyText, isEmpty: model.netRows.isEmpty)
        .frame(minHeight: 120, maxHeight: .infinity)
    }

    @ViewBuilder private func appleFeatures(_ availability: Styled) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Apple features that need AWDL").font(.system(size: 13, weight: .semibold))
            Text(availability).font(.system(size: 11, weight: .medium))
        }
        // Two rows of three equal chips, so they fit the narrowest window.
        VStack(spacing: 14) {
            ForEach(0..<2) { row in
                HStack(spacing: 8) {
                    ForEach(AppsInfo.features[row * 3..<row * 3 + 3], id: \.name) { f in
                        Card(padding: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: f.symbol).font(.system(size: 14)).foregroundColor(.secondary)
                                Text(f.name).font(.system(size: 12))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Activity

struct ActivityTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let info = ActivityInfo(events: model.events, now: Date().timeIntervalSince1970)
        TabPage {
            HStack(spacing: 10) {
                StatCard("Blocked today", info.today)
                StatCard("Blocked since AWDLGuard started", info.total)
                StatCard("Last blocked", info.last)
            }

            SectionTitle("AWDL re-enables blocked", "newest first")
            DataTable(columns: [DataColumn(title: "Time", width: 170), DataColumn(title: "What happened", width: 560)],
                      rows: info.rows.map { DataRow(cells: [Styled($0.time), Styled($0.what)]) })
                .tableChrome(empty: "Nothing blocked yet.", isEmpty: info.rows.isEmpty)
                .frame(minHeight: 150, maxHeight: .infinity)

            Text("macOS turns AWDL back on whenever something asks for it: AirDrop, AirPlay, Handoff, Sidecar, Universal "
                 + "Control, or just browsing for nearby devices. Each row is one of those times; AWDLGuard switched it off "
                 + "again before it could disturb your connection.")
                .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
