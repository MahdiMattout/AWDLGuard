import AppKit
import SwiftUI

struct PanelActions {
    var openDashboard: () -> Void
    var installHelper: () -> Void
    var uninstallHelper: () -> Void
}

// The popover under the menu bar item.
struct MenuPanel: View {
    static let width: CGFloat = 340
    var actions: PanelActions
    @EnvironmentObject private var model: AppModel
    @State private var target = ""
    @FocusState private var editingTarget: Bool

    var body: some View {
        let info = PanelInfo(status: model.status, now: Date().timeIntervalSince1970)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AWDLGuard").font(.system(size: 15, weight: .bold))
                Spacer()
                Text(info.pill).font(.system(size: 11, weight: .semibold))
            }

            if let banner = model.helperBanner { bannerView(banner) }

            row("Block AWDL") {
                Toggle("Block AWDL", isOn: Binding(get: { info.guardOn },
                                                   set: { model.send($0 ? "GUARD ON" : "GUARD OFF") }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!info.guardEnabled)
            }
            row("awdl0 interface") { Text(info.awdl).font(.system(size: 12, weight: .medium)) }
            row("Re-enables blocked") { Text(info.blocks).font(.system(size: 12, weight: .medium)).monospacedDigit() }
            row("Daemon uptime") { Text(info.uptime).font(.system(size: 12)).monospacedDigit().foregroundColor(.secondary) }

            Divider()

            Text("Latency (last 2 min)").font(.system(size: 12, weight: .semibold))
            LiveLatencyChart(samples: model.status?.samples ?? []).frame(height: 110)
            HStack(spacing: 0) {
                stat("now", Styled(info.now))
                stat("avg 1m", Styled(info.avg))
                stat("jitter", Styled(info.jitter))
                stat("max 1m", Styled(info.max))
                stat("loss", info.loss)
            }

            HStack {
                Text("Ping").font(.system(size: 12)).foregroundColor(.secondary)
                TextField("1.1.1.1", text: $target)
                    .textFieldStyle(.roundedBorder).controlSize(.small).font(.system(size: 12))
                    .focused($editingTarget)
                    .onSubmit(setTarget)
                Button("Set", action: setTarget).controlSize(.small)
            }

            if let notice = model.panelNotice ?? info.error {
                Text(notice).font(.system(size: 11)).foregroundColor(Color(nsColor: .systemOrange))
                    .fixedSize(horizontal: false, vertical: true)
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
                    Button("Reinstall Helper…", action: actions.installHelper)
                    Button("Uninstall Helper…", action: actions.uninstallHelper)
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
        .onAppear { if !editingTarget { target = info.target } }
        .onChange(of: info.target) { new in
            // Don't overwrite the field while the user is typing in it.
            if !editingTarget { target = new }
        }
    }

    private func setTarget() {
        let host = target.trimmingCharacters(in: .whitespaces)
        if !host.isEmpty { model.send("TARGET \(host)") }
        editingTarget = false
    }

    private func row<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(name).font(.system(size: 12)).foregroundColor(.secondary)
            Spacer()
            value()
        }
    }

    private func stat(_ caption: String, _ value: Styled) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Text(caption).font(.system(size: 10)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bannerView(_ banner: HelperBanner) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(banner.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            if let button = banner.button {
                Button(button, action: actions.installHelper).keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .systemOrange).opacity(0.15)))
    }
}
