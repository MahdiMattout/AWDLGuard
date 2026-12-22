import AppKit
import SwiftUI

struct PanelActions {
    var openDashboard: () -> Void
    var repair: () -> Void
    var checkForUpdates: () -> Void
    var uninstall: () -> Void
}

// The popover under the menu bar item.
struct MenuPanel: View {
    static let width: CGFloat = 340
    var actions: PanelActions
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let info = ProtectionInfo(status: model.status)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: info.symbol).font(.system(size: 24)).foregroundColor(info.tone.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title).font(.system(size: 15, weight: .bold))
                    if !info.detail.isEmpty { Text(info.detail).font(.system(size: 11)).foregroundColor(.secondary) }
                }
            }

            if let banner = model.helperBanner { HelperBannerView(banner: banner, action: actions.repair) }

            if let status = model.status {
                row("Block AWDL") { BlockSwitch(info: info).controlSize(.small) }
                row("Blocked today") { value(BlockedInfo(status: status, now: Date().timeIntervalSince1970).short) }
                if let games = status.games, !games.isEmpty { row("Playing now") { value(games.joined(separator: ", ")) } }
                Divider()
                connection(ConnectionInfo(status: status), samples: status.samples ?? [])
            }

            if let notice = model.panelNotice ?? info.problem {
                Text(notice).font(.system(size: 11)).foregroundColor(Tone.orange.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let activity = model.updateActivity {
                Text(activity).font(.system(size: 11)).foregroundColor(.secondary)
            }

            Divider()

            HStack {
                Toggle("Open at login", isOn: Binding(get: { model.loginItemEnabled }, set: { model.setLoginItem($0) }))
                    .toggleStyle(.checkbox).font(.system(size: 12))
                Spacer()
                Button(action: actions.openDashboard) {
                    Label("Open Dashboard", systemImage: "macwindow").font(.system(size: 11))
                }
                .controlSize(.small)
                Menu {
                    Button("Open Dashboard", action: actions.openDashboard)
                    Divider()
                    Button("Check for Updates…", action: actions.checkForUpdates).disabled(model.updateActivity != nil)
                    Button("Uninstall AWDLGuard…", action: actions.uninstall)
                    Divider()
                    Text("AWDLGuard \(AppModel.appVersion)")
                    Button("Quit AWDLGuard") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            }
        }
        .padding(14)
        .frame(width: Self.width)
    }

    private func row<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(name).font(.system(size: 12)).foregroundColor(.secondary)
            Spacer()
            value()
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
    }

    @ViewBuilder private func connection(_ info: ConnectionInfo, samples: [Double]) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Verdict(info: info)
            Spacer()
            Text(info.now).font(.system(size: 15, weight: .semibold)).monospacedDigit().help(Explain.now)
        }
        LiveChartView(samples: samples, compact: true).frame(height: 100)
        HStack(spacing: 0) {
            stat("Average", Styled(info.average), Explain.average)
            stat("Slowest 5%", Styled(info.slowest), Explain.slowest)
            stat("Jitter", Styled(info.jitter), Explain.jitter)
            stat("Lost pings", info.loss, Explain.loss)
        }
    }

    private func stat(_ caption: String, _ value: Styled, _ help: String) -> some View {
        Stat(caption, value, help: help, size: 13).frame(maxWidth: .infinity, alignment: .leading)
    }
}
