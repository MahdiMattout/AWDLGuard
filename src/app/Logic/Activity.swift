import Foundation

// What the Activity tab shows.
struct ActivityInfo {
    struct Row: Identifiable {
        var id: Int
        var time: String
        var what: String
    }

    var today = "—", total = "—", last = "—"
    var rows: [Row] = []

    static func describe(_ reason: String) -> String {
        switch reason {
        case "interface event": return "Something turned AWDL on; switched it off right away"
        case "periodic check": return "Found AWDL on during the 2-second check; switched it off"
        case "startup": return "AWDL was on when AWDLGuard started; switched it off"
        case "guard enabled": return "Block AWDL was switched on"
        default: return reason
        }
    }

    init(events: EventsReply?, now: Double) {
        guard let events else { return }
        today = Fmt.count(events.today)
        total = Fmt.count(events.total)
        let list = events.events ?? []
        last = list.last.map { Fmt.ago(now - $0.t) } ?? "Never"
        rows = list.enumerated().reversed().map { i, e in Row(id: i, time: Fmt.clock(e.t), what: Self.describe(e.reason ?? "")) }
    }
}
