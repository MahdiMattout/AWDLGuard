import Foundation

// The daemon's JSON replies (see docs/DEVELOPMENT.md for the protocol). Every
// field is optional: a missing field shows as "—" rather than hiding the whole
// reply, and an older helper's reply still decodes. -1 means "no data".

struct LatencySummary: Decodable, Equatable {
    var n: Int?
    var lost: Int?
    var avg: Double?
    var p50: Double?
    var p95: Double?
    var max: Double?
    var jitter: Double?
    var loss: Double?
    var spikes: Int?
}

struct DaemonStatus: Decodable {
    struct Stats: Decodable {
        var last: Double?
        var avg: Double?
        var min: Double?
        var max: Double?
        var jitter: Double?
        var loss: Double?
    }

    struct ABTest: Decodable {
        var phase: String?
        var remaining: Double?  // the whole test's time left
        var seconds: Double?

        // Time left in the current phase: the allowed phase ends one phase length before the test.
        var phaseRemaining: Int64 {
            let left = Int64(remaining ?? 0)
            return phase == "allow" ? Swift.max(0, left - Int64(seconds ?? 0)) : left
        }
    }

    var version: String?
    var guardOn: Bool?
    var awdl: String?
    var blocks: UInt64?
    var lastBlock: Double?
    var uptime: Int64?
    var target: String?
    var error: String?
    var commandError: String?
    var blocksToday: UInt64?
    var abtest: ABTest?
    var games: [String]?
    var stats: Stats?
    var samples: [Double]?
    var summary: LatencySummary?

    enum CodingKeys: String, CodingKey {
        case version, guardOn = "guard", awdl, blocks, lastBlock = "last_block", uptime, target, error
        case commandError = "command_error", blocksToday = "blocks_today", abtest, games, stats, samples, summary
    }
}

struct MinuteBucket: Decodable {
    var t: Double
    var summary: LatencySummary

    private enum CodingKeys: String, CodingKey { case t }

    init(from decoder: Decoder) throws {
        t = try decoder.container(keyedBy: CodingKeys.self).decode(Double.self, forKey: .t)
        summary = try LatencySummary(from: decoder)
    }
}

struct HistoryReply: Decodable {
    var ok: Bool?
    var minutes: [MinuteBucket]?
    var lastHour: LatencySummary?
    var lastDay: LatencySummary?

    enum CodingKeys: String, CodingKey { case ok, minutes, lastHour = "last_hour", lastDay = "last_day" }
}

struct BlockEvent: Decodable {
    var t: Double
    var reason: String?
}

struct EventsReply: Decodable {
    var ok: Bool?
    var total: UInt64?
    var today: UInt64?
    var events: [BlockEvent]?
}

struct GameSessionInfo: Decodable {
    var name: String?
    var kind: String?
    var start: Double?
    var end: Double?
    var blocks: UInt64?
    var summary: LatencySummary?
}

struct GamesReply: Decodable {
    var ok: Bool?
    var active: [GameSessionInfo]?
    var sessions: [GameSessionInfo]?
}

struct ABResult: Decodable {
    var t: Double?
    var seconds: Int64?
    var allow: LatencySummary?
    var block: LatencySummary?
}

struct ABResultsReply: Decodable {
    var ok: Bool?
    var results: [ABResult]?
}

// One process in a nettop sample: bytes moved during the (1 s) interval.
struct NetUsageRow: Decodable {
    var process: String
    var pid: Int32
    var `in`: Double
    var out: Double
}

enum Reply {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}
