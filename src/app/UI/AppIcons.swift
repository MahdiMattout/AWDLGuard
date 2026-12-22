import AppKit

// 16-point icons for the Network usage table, kept so that they aren't loaded every few seconds.
final class AppIcons {
    private var cache: [String: NSImage] = [:]

    func icon(for app: NSRunningApplication?, process: String) -> NSImage {
        let key = app?.bundleURL?.path ?? process
        if let cached = cache[key] { return cached }
        let icon: NSImage
        if let appIcon = app?.icon?.copy() as? NSImage {
            appIcon.size = NSSize(width: 16, height: 16)
            icon = appIcon
        } else {
            icon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) ?? NSImage()
        }
        cache[key] = icon
        return icon
    }
}
