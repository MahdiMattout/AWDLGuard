import Foundation

// The menu bar item: an icon for whether AWDL is blocked, and the latest ping.
// `status == nil` means the background service could not be reached.
struct StatusItemInfo {
    var symbol: String
    var title: String

    init(status st: DaemonStatus?) {
        guard let st else {
            symbol = "exclamationmark.triangle"
            title = ""
            return
        }
        let guardOn = st.guardOn ?? false
        symbol = guardOn && st.awdl != "up" ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right"
        let last = st.stats?.last ?? 0
        if last >= 0 { title = String(format: " %.0f ms", last) }
        else { title = (st.samples?.count ?? 0) > 0 ? " lost" : "" }
    }
}
