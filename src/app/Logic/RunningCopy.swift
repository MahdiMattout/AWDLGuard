import Foundation

// A running copy of AWDLGuard. Opened twice, only the copy started first stays.
struct RunningCopy: Equatable {
    var pid: Int32
    var launched: Date?  // nil if it wasn't started by Finder, Spotlight, `open`…

    // The copy that was here before this one, or nil if this one stays.
    func older(among others: [RunningCopy]) -> RunningCopy? {
        others.filter { $0.isOlder(than: self) }.min { $0.isOlder(than: $1) }
    }

    private func isOlder(than other: RunningCopy) -> Bool {
        if let a = launched, let b = other.launched, a != b { return a < b }
        return pid < other.pid
    }
}
