import Foundation

// A command's error (say, a bad target) comes back once, in that command's reply;
// the once-a-second STATUS has none. Open at login errors come from the app itself.
// Each stays until the next try, instead of vanishing at the next STATUS.
struct Notices {
    private(set) var command: String?
    private(set) var app: String?

    // A command's reply (nil: no reply). Replaces the previous command's error.
    mutating func replied(to reply: DaemonStatus?) { command = nonEmpty(reply?.commandError) }

    // Result of turning Open at login on or off.
    mutating func loginChanged(error: String?) { app = error }

    // A STATUS as the screens should see it: with the last command's error.
    func applied(to status: DaemonStatus?) -> DaemonStatus? {
        guard var st = status else { return nil }
        st.commandError = command
        return st
    }
}
