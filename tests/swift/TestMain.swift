// Tests for the app's logic (src/app/Logic): what each screen shows for a daemon
// reply, pinned against tests/swift/fixtures/golden.json (recorded from v0.3.0's
// screens, so the move to Swift changed nothing users see).
//   app_tests <fixtures/replies.json> <fixtures/golden.json> [test name]
import Foundation

struct TestFailure: Error {}

final class Tests {
    private var all: [(String, () throws -> Void)] = []
    private(set) var failures = 0

    func add(_ name: String, _ body: @escaping () throws -> Void) { all.append((name, body)) }

    func run(only: String?) -> Int32 {
        var passed = 0, failed = 0
        for (name, body) in all where only == nil || only == name {
            let before = failures
            do { try body() } catch { failures += 1 }
            if failures == before { print("[ OK ] \(name)"); passed += 1 } else { print("[FAIL] \(name)"); failed += 1 }
        }
        print("\n\(passed + failed) tests, \(passed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }

    func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
        if !ok { failures += 1; print("  line \(line): \(what())") }
    }

    func expect<T: Equatable>(_ got: T, _ want: T, _ what: String = "", line: Int = #line) {
        check(got == want, "\(what) got \(got), want \(want)", line: line)
    }

    // Compares a computed value with its golden entry (JSON types; nil = null).
    func golden(_ got: Any?, _ want: Any?, _ what: String, line: Int = #line) {
        let g: Any = got ?? NSNull()
        let w: Any = want ?? NSNull()
        check((g as AnyObject).isEqual(w), "\(what)\n    got  \(g)\n    want \(w)", line: line)
    }
}

@main
enum AppTests {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("usage: app_tests <replies.json> <golden.json> [test]")
            exit(2)
        }
        let t = Tests()
        let fx = Fixtures(replies: args[1], golden: args[2])
        registerFormatTests(t)
        registerBridgeTests(t)
        registerGoldenTests(t, fx)
        registerScreenTests(t, fx)
        registerChartTests(t)
        registerRobustnessTests(t)
        registerRegressionTests(t)
        registerUpdateTests(t)
        exit(t.run(only: args.count > 3 ? args[3] : nil))
    }
}
