import AppKit
import Combine
import SwiftUI

// The desktop window: Overview, Latency, Apps and Activity, picked
// with a segmented control centred in the toolbar.
final class DashboardWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static let tabsItem = NSToolbarItem.Identifier("tabs")
    private let model: AppModel
    private let switcher: NSSegmentedControl
    private var netTimer: Timer?
    private var selection: AnyCancellable?

    init(model: AppModel, repair: @escaping () -> Void) {
        self.model = model
        switcher = NSSegmentedControl(labels: DashboardTab.allCases.map(\.title), trackingMode: .selectOne,
                                      target: nil, action: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                              defer: true)
        super.init(window: window)

        switcher.target = self
        switcher.action = #selector(switcherChanged(_:))
        switcher.selectedSegment = model.selectedTab.rawValue
        switcher.segmentDistribution = .fillEqually
        selection = model.$selectedTab.sink { [weak self] tab in self?.switcher.selectedSegment = tab.rawValue }

        let host = NSHostingController(rootView: DashboardView(repair: repair).environmentObject(model))
        host.sizingOptions = []  // the window sets the size; the tabs stretch to fill it
        window.title = "AWDLGuard"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = host
        window.contentMinSize = NSSize(width: 820, height: 600)
        window.setContentSize(NSSize(width: 900, height: 640))
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "AWDLGuardDashboard")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifier = Self.tabsItem
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.setFrameAutosaveName("AWDLGuardDashboard")
        if !window.setFrameUsingName(window.frameAutosaveName) { window.center() }
        model.dashboardWindow = window
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.tabsItem, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == Self.tabsItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = switcher
        item.label = "View"
        return item
    }

    @objc private func switcherChanged(_ sender: NSSegmentedControl) {
        select(sender.selectedSegment)
    }

    private func select(_ index: Int) {
        guard let tab = DashboardTab(rawValue: index) else { return }
        model.selectedTab = tab
    }

    // View menu: Overview ⌘1 … Activity ⌘4 (tag = tab index).
    @objc func selectDashboardTab(_ sender: NSMenuItem) {
        select(sender.tag)
    }

    // MARK: Showing and hiding

    func present() {
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.refreshAll()
        if netTimer == nil {
            netTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                self?.model.sampleNetUsage()
            }
            netTimer?.tolerance = 0.5
        }
    }

    func windowWillClose(_ notification: Notification) {
        netTimer?.invalidate()
        netTimer = nil
        // Back to a menu bar app: no Dock icon, no menu bar while the window is closed.
        DispatchQueue.main.async {
            if self.window?.isVisible != true { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    let repair: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Apps can show network usage without the background service; the other tabs have nothing to show.
            if model.status == nil, model.selectedTab != .apps, let banner = model.helperBanner {
                ServiceDownView(banner: banner, repair: repair)
            } else {
                if let banner = model.helperBanner {
                    HelperBannerView(banner: banner, action: repair, isDefault: false)
                        .padding([.horizontal, .top], 20)
                }
                page
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var page: some View {
        switch model.selectedTab {
        case .overview: OverviewTab()
        case .latency: LatencyTab()
        case .apps: AppsTab()
        case .activity: ActivityTab()
        }
    }
}
