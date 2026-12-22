import Foundation

// The notice shown while the background service (the helper) isn't in order. The
// package installs it together with the app, so users only ever see "repair".
struct HelperBanner: Equatable {
    var text: String
    var button: String?

    // nil when the helper is installed and current.
    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperBanner? {
        if state == .ready { return nil }
        if fromDiskImage {
            return HelperBanner(text: "Install AWDLGuard with its installer package, then open it from Applications.")
        }
        let text: String
        switch state {
        case .notInstalled, .ready:
            text = "AWDLGuard isn't fully installed, so AWDL isn't being blocked."
        case .notRunning:
            text = "AWDLGuard's background service has stopped, so AWDL isn't being blocked."
        case .outdated:
            text = "AWDLGuard didn't finish updating: its background service is version "
                + "\(daemonVersion.isEmpty ? "0.1" : daemonVersion), the app is \(appVersion)."
        }
        return HelperBanner(text: text, button: "Repair…")
    }
}

// The same notice as an alert, shown once at launch (nil when all is well).
// Without a `button` the alert only has OK.
struct HelperPrompt: Equatable {
    var title: String
    var text: String
    var button: String?

    static func make(state: HelperState, daemonVersion: String, appVersion: String, fromDiskImage: Bool) -> HelperPrompt? {
        guard let banner = HelperBanner.make(state: state, daemonVersion: daemonVersion, appVersion: appVersion,
                                             fromDiskImage: fromDiskImage) else { return nil }
        if banner.button == nil { return HelperPrompt(title: "Install AWDLGuard first", text: banner.text) }
        return HelperPrompt(title: "Repair AWDLGuard?",
                            text: banner.text + " Repairing it needs your administrator password.", button: "Repair")
    }
}
