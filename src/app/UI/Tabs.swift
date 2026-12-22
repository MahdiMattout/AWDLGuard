import AppKit
import SwiftUI

// MARK: - Overview

struct OverviewTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let info = OverviewInfo(status: model.status)
        let saved = SavedSummary(results: model.results)
        TabPage {
            // Status hero.
            Card(padding: 16) {
                HStack(spacing: 14) {
                    Image(systemName: info.shieldSymbol).font(.system(size: 34)).foregroundColor(info.shieldTone.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.headline).font(.system(size: 22, weight: .bold))
                        Text(info.subline).font(.system(size: 12)).foregroundColor(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Block AWDL").font(.system(size: 13, weight: .medium))
                    Toggle("Block AWDL", isOn: Binding(get: { info.guardOn },
                                                       set: { model.send($0 ? "GUARD ON" : "GUARD OFF") }))
                        .toggleStyle(.switch).labelsHidden().disabled(!info.guardEnabled)
                }
            }

            // Numbers.
            HStack(spacing: 10) {
                StatCard("Ping now", info.now)
                StatCard("Average · 2 min", info.avg)
                StatCard("p95 · 2 min", info.p95)
                StatCard("Jitter", info.jitter)
                StatCard("Packet loss", info.loss)
            }

            // Live graph (takes the spare height).
            Card(fillHeight: true) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Live latency", "last 2 minutes · one probe per second")
                    LiveLatencyChart(samples: model.status?.samples ?? []).frame(minHeight: 120, maxHeight: .infinity)
                }
            }

            // Ping saved + games, equal height.
            HStack(alignment: .top, spacing: 10) {
                Card(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("Ping saved", "latest A/B test, p95")
                        Text(saved.value).font(.system(size: 26, weight: .bold)).monospacedDigit()
                        Text(saved.detail).font(.system(size: 12)).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Measure…") { model.selectedTab = .pingSaved }
                    }
                }
                Card(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("Games & streaming", "running now")
                        Text(info.games).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Button("Apps…") { model.selectedTab = .apps }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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
                        LiveLatencyChart(samples: model.status?.samples ?? [])
                    } else {
                        HistoryChart(buckets: model.history?.minutes ?? [], span: range.span,
                                     end: Date().timeIntervalSince1970)
                    }
                }
                .frame(minHeight: 200, maxHeight: .infinity)
            }

            HStack(spacing: 8) {
                StatCard("Average", info.avg, size: 17)
                StatCard("Median", info.p50, size: 17)
                StatCard("p95", info.p95, size: 17)
                StatCard("Max", info.max, size: 17)
                StatCard("Jitter", info.jitter, size: 17)
                StatCard("Loss", info.loss, size: 17)
                StatCard("Spikes", info.spikes, size: 17)
            }

            Text(info.caption).font(.system(size: 11)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Ping Saved

struct PingSavedTab: View {
    @EnvironmentObject private var model: AppModel
    private static let lengths = [(15, "15 seconds"), (30, "30 seconds"), (60, "1 minute"), (120, "2 minutes")]

    var body: some View {
        let controls = PingSavedControls(status: model.pingSavedStatus)
        let results = PingSavedResults(results: model.results)
        TabPage {
            Text("How much ping does blocking AWDL save?").font(.system(size: 17, weight: .semibold))
            Text("The test pings an internet server with AWDL allowed for one phase, then with AWDL blocked for an equally long "
                 + "phase, and compares the two. Run it while your game or stream is open: AWDL's channel hopping hurts "
                 + "most when Wi-Fi is busy. AirDrop, Sidecar and Universal Control may wake AWDL during the first phase.")
                .font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Text("Each phase:").font(.system(size: 13))
                Picker("Each phase", selection: $model.abTestSeconds) {
                    ForEach(Self.lengths, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().fixedSize().disabled(!controls.lengthEnabled)
                if !controls.runHidden {
                    Button("Run Test") { model.send("ABTEST START \(model.abTestSeconds)") }
                        .keyboardShortcut(.defaultAction).disabled(!controls.runEnabled)
                }
                if !controls.cancelHidden {
                    Button("Cancel") { model.send("ABTEST CANCEL") }
                }
                if !controls.progressHidden {
                    ProgressView(value: controls.progress).progressViewStyle(.linear).frame(maxWidth: .infinity)
                }
                Text(controls.phase).font(.system(size: 12)).monospacedDigit().foregroundColor(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if controls.progressHidden { Spacer(minLength: 0) }
            }

            // Comparison grid.
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Latest result")
                    Text(results.headline).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
                        GridRow {
                            Text("").frame(width: 110, alignment: .leading)
                            header("AWDL allowed")
                            header("AWDL blocked")
                            header("Saved by blocking").frame(width: 150, alignment: .trailing)
                        }
                        ForEach(results.metrics, id: \.title) { m in
                            GridRow {
                                Text(m.title).font(.system(size: 13)).frame(width: 110, alignment: .leading)
                                Text(m.allowed).font(.system(size: 13)).monospacedDigit()
                                Text(m.blocked).font(.system(size: 13)).monospacedDigit()
                                Text(m.saved).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                    .frame(width: 150, alignment: .trailing)
                            }
                        }
                    }
                }
            }

            // History.
            SectionTitle("Previous tests", "newest first")
            DataTable(columns: [
                DataColumn(title: "When", width: 180),
                DataColumn(title: "Each phase", width: 80, trailing: true),
                DataColumn(title: "p95 allowed", width: 90, trailing: true),
                DataColumn(title: "p95 blocked", width: 90, trailing: true),
                DataColumn(title: "Saved (p95)", width: 100, trailing: true),
                DataColumn(title: "Spikes allowed → blocked", width: 170, trailing: true),
            ], rows: results.rows.map { r in
                DataRow(cells: [Styled(r.when), Styled(r.length), Styled(r.allowedP95), Styled(r.blockedP95), r.saved,
                                Styled(r.spikes)])
            })
            .tableChrome(empty: "No tests yet.", isEmpty: results.rows.isEmpty)
            .frame(minHeight: 90, maxHeight: .infinity)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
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
        let games = AppsInfo.gameRows(model.games, now: Date().timeIntervalSince1970)
        let features = AppsInfo.features(status: model.status)
        TabPage {
            SectionTitle("Games & streaming", "latency is measured while each one runs")
            DataTable(columns: [
                DataColumn(title: "Name", width: 180, icon: true),
                DataColumn(title: "Kind", width: 80),
                DataColumn(title: "Started", width: 150),
                DataColumn(title: "Duration", width: 80, trailing: true),
                DataColumn(title: "Avg", width: 64, trailing: true),
                DataColumn(title: "p95", width: 64, trailing: true),
                DataColumn(title: "Spikes", width: 56, trailing: true),
                DataColumn(title: "AWDL blocked", width: 90, trailing: true),
            ], rows: games.map { g in
                DataRow(cells: [Styled(g.name), Styled(g.kind), g.start, Styled(g.duration), Styled(g.avg), Styled(g.p95),
                                Styled(g.spikes), Styled(g.blocks)],
                        icon: g.active ? Self.activeDot : Self.finishedDot)
            })
            .tableChrome(empty: AppsInfo.gamesEmptyText, isEmpty: games.isEmpty)
            .frame(height: 150)

            SectionTitle("Network usage", "all apps, live, refreshed every few seconds")
            DataTable(columns: [
                DataColumn(title: "App", width: 240, icon: true),
                DataColumn(title: "Kind", width: 90),
                DataColumn(title: "PID", width: 60, trailing: true),
                DataColumn(title: "Download", width: 100, trailing: true),
                DataColumn(title: "Upload", width: 100, trailing: true),
            ], rows: model.netRows.map { n in
                DataRow(cells: [Styled(n.row.app), n.row.kind, Styled(n.row.pidText), Styled(n.row.down), Styled(n.row.up)],
                        icon: n.icon)
            })
            .tableChrome(empty: model.netEmptyText, isEmpty: model.netRows.isEmpty)
            .frame(minHeight: 120, maxHeight: .infinity)

            // Apple features that need AWDL.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Apple features that need AWDL").font(.system(size: 13, weight: .semibold))
                Text(features).font(.system(size: 11, weight: .medium))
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
}

// MARK: - Activity

struct ActivityTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let info = ActivityInfo(events: model.events, now: Date().timeIntervalSince1970)
        TabPage {
            HStack(spacing: 10) {
                StatCard("Blocked today", info.today)
                StatCard("Blocked since the helper started", info.total)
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
