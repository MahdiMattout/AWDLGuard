import AppKit
import Combine
import ServiceManagement

enum DashboardTab: Int, CaseIterable {
    case overview, latency, pingSaved, apps, activity

    var title: String { ["Overview", "Latency", "Ping Saved", "Apps", "Activity"][rawValue] }
}

// Everything the menu bar panel and the dashboard window show, kept fresh from
// the daemon. Updated on the main thread only.
final class AppModel: ObservableObject {
    static let launchdPlist = "/Library/LaunchDaemons/local.awdlguard.daemon.plist"
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let netRowLimit: Int32 = 40
    static let slowEvery = 5  // HISTORY / EVENTS / GAMES every 5th status update while the window is open

    @Published private(set) var status: DaemonStatus?
    @Published private(set) var pingSavedStatus: DaemonStatus?  // status with only the A/B test's errors
    @Published private(set) var helperState: HelperState = .notInstalled
    @Published private(set) var history: HistoryReply?
    @Published private(set) var events: EventsReply?
    @Published private(set) var games: GamesReply?
    @Published private(set) var results: [ABResult]?
    @Published private(set) var netRows: [NetDisplayRow] = []
    @Published private(set) var netEmptyText = "Measuring…"
    @Published private(set) var loginItemEnabled = false
    @Published private(set) var panelNotice: String?  // e.g. an Open at login failure, until the next try
    @Published var updateActivity: String?  // while checking for or downloading an update
    private var notices = Notices()
    @Published var selectedTab: DashboardTab = .overview {
        didSet { if selectedTab == .apps { sampleNetUsage() } }
    }

    // Choices on the tabs that outlive switching between them.
    @Published var latencyRange = LatencyRange.hour
    @Published var abTestSeconds = 30

    // Called after every status update (menu bar item, first-launch prompt).
    var onStatus: ((DaemonStatus?) -> Void)?
    weak var dashboardWindow: NSWindow?
    var dashboardVisible: Bool { dashboardWindow?.isVisible ?? false }

    private let ipc = DispatchQueue(label: "awdlguard.ipc")
    private let netQueue = DispatchQueue(label: "awdlguard.nettop")
    private var pollInFlight = false
    private var netInFlight = false
    private var ticks = 0
    private var testEnd = TestEndWatcher()
    private var iconCache: [String: NSImage] = [:]

    var fromDiskImage: Bool { Core.runningFromDiskImage(Bundle.main.bundlePath) }

    var helperBanner: HelperBanner? {
        HelperBanner.make(state: helperState, daemonVersion: status?.version ?? "", appVersion: Self.appVersion,
                          fromDiskImage: fromDiskImage)
    }

    // MARK: Daemon I/O

    func poll() {
        if pollInFlight { return }
        pollInFlight = true
        ipc.async {
            let st = Core.request("STATUS").flatMap { Reply.decode(DaemonStatus.self, from: $0) }
            DispatchQueue.main.async {
                self.pollInFlight = false
                self.apply(st)
            }
        }
    }

    // Sends a command; its reply is a fresh status.
    func send(_ command: String) {
        ipc.async {
            let st = Core.request(command).flatMap { Reply.decode(DaemonStatus.self, from: $0) }
            DispatchQueue.main.async {
                self.notices.replied(to: st, command: command)
                self.apply(st)
            }
        }
    }

    // Runs a query and hands the decoded reply to `done` on the main queue, if it was "ok".
    private func query<T: Decodable>(_ command: String, _ type: T.Type, ok: @escaping (T) -> Bool?,
                                     done: @escaping (T?) -> Void) {
        ipc.async {
            let reply = Core.request(command).flatMap { Reply.decode(T.self, from: $0) }
            DispatchQueue.main.async { done(reply.flatMap { ok($0) == true ? $0 : nil }) }
        }
    }

    private func apply(_ st: DaemonStatus?) {
        status = notices.applied(to: st)
        pingSavedStatus = notices.applied(to: st, onlyFrom: "ABTEST")
        helperState = Core.helperState(reachable: st != nil, daemonVersion: st?.version ?? "",
                                       appVersion: Self.appVersion,
                                       plistInstalled: FileManager.default.fileExists(atPath: Self.launchdPlist))
        // Fetch the new result as soon as an A/B test finishes, even with the dashboard
        // minimized or hidden: restoring it doesn't refresh.
        if testEnd.ended(phase: st?.abtest?.phase) { refreshResults() }
        if dashboardVisible {
            ticks += 1
            if ticks % Self.slowEvery == 0 { refreshSlow() }
        }
        onStatus?(st)
    }

    func refreshAll() {
        refreshSlow()
        refreshResults()
        sampleNetUsage()
    }

    private func refreshSlow() {
        query("HISTORY", HistoryReply.self, ok: { $0.ok }) { self.history = $0 }
        query("EVENTS", EventsReply.self, ok: { $0.ok }) { self.events = $0 }
        query("GAMES", GamesReply.self, ok: { $0.ok }) { self.games = $0 }
    }

    private func refreshResults() {
        query("ABTEST RESULTS", ABResultsReply.self, ok: { $0.ok }) { self.results = $0?.results }
    }

    // MARK: Network usage (Apps tab)

    func sampleNetUsage() {
        if netInFlight || !dashboardVisible || selectedTab != .apps { return }
        netInFlight = true
        netQueue.async {
            let sample = Core.netUsage(seconds: 1, limit: Self.netRowLimit)
            DispatchQueue.main.async {
                self.netInFlight = false
                self.applyNetUsage(sample)
            }
        }
    }

    private func applyNetUsage(_ sample: [NetUsageRow]?) {
        var apps: [Int32: NSRunningApplication] = [:]
        let out = AppsInfo.netRows(sample) { pid, process in
            let app = NSRunningApplication(processIdentifier: pid)
            apps[pid] = app
            let full = Core.processName(pid: pid)
            return ProcessLookup(fullName: full, appName: app?.localizedName, isRegularApp: app?.activationPolicy == .regular,
                                 gameKind: Core.gameKind(forProcess: full ?? process))
        }
        netEmptyText = out.emptyText
        netRows = out.rows.map { NetDisplayRow(row: $0, icon: icon(for: apps[$0.pid], process: $0.process)) }
    }

    private func icon(for app: NSRunningApplication?, process: String) -> NSImage {
        let key = app?.bundleURL?.path ?? process
        if let cached = iconCache[key] { return cached }
        let icon: NSImage
        if let appIcon = app?.icon?.copy() as? NSImage {
            appIcon.size = NSSize(width: 16, height: 16)
            icon = appIcon
        } else {
            icon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[key] = icon
        return icon
    }

    // MARK: Open at login

    func refreshLoginItem() {
        loginItemEnabled = SMAppService.mainApp.status == .enabled
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            notices.loginChanged(error: nil)
        } catch {
            notices.loginChanged(error: "Open at login: \(error.localizedDescription)")
        }
        panelNotice = notices.app
        refreshLoginItem()
    }
}

struct NetDisplayRow: Identifiable {
    var row: AppsInfo.NetRow
    var icon: NSImage
    var id: Int { row.id }
}
