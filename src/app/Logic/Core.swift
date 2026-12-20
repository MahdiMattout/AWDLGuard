import AWDLBridge
import Foundation

enum HelperState: Int {
    case notInstalled = 0, notRunning, outdated, ready
}

// The C++ core, through the C bridge (src/bridge/awdl_bridge.h).
enum Core {
    // Takes ownership of a string the bridge malloc'd.
    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { awdl_free(p) }
        return String(cString: p)
    }

    // The daemon's JSON reply to one command, or nil if it couldn't be reached.
    static func request(_ command: String) -> Data? {
        take(awdl_request(command)).map { Data($0.utf8) }
    }

    static func helperState(reachable: Bool, daemonVersion: String, appVersion: String, plistInstalled: Bool) -> HelperState {
        HelperState(rawValue: Int(awdl_helper_state(reachable, daemonVersion, appVersion, plistInstalled))) ?? .notInstalled
    }

    static func helperShellCommand(bundle: String, script: String) -> String {
        take(awdl_helper_shell_command(bundle, script)) ?? ""
    }

    static func applescriptQuote(_ s: String) -> String {
        take(awdl_applescript_quote(s)) ?? "\"\""
    }

    static func runningFromDiskImage(_ bundlePath: String) -> Bool {
        awdl_running_from_disk_image(bundlePath)
    }

    // One nettop sample, busiest processes first; nil if nettop failed.
    static func netUsage(seconds: Int32 = 1, limit: Int32 = 40) -> [NetUsageRow]? {
        take(awdl_net_usage_json(seconds, limit)).flatMap { Reply.decode([NetUsageRow].self, from: Data($0.utf8)) }
    }

    // "game", "streaming" or "launcher" for a known game's process, else nil.
    static func gameKind(forProcess name: String) -> String? {
        take(awdl_game_kind_for_process(name))
    }

    // Full process name (nettop cuts names at 15 characters).
    static func processName(pid: Int32) -> String? {
        take(awdl_process_name(pid))
    }
}
