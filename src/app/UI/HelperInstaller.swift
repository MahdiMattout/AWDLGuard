import AppKit

// Installs and updates the root daemon that ships inside the app bundle
// (Contents/Resources/helper), and uninstalls AWDLGuard (helper, settings and
// app), using the macOS admin password prompt.
enum HelperInstaller {
    enum Outcome {
        case done
        case cancelled
        case failed(String)
    }

    // Shows the admin prompt and blocks until the script finishes.
    private static func run(script: String, prompt: String) -> Outcome {
        let command = Core.helperShellCommand(bundle: Bundle.main.bundlePath, script: script)
        let source = "do shell script \(Core.applescriptQuote(command)) with prompt \(Core.applescriptQuote(prompt))"
            + " with administrator privileges"
        var info: NSDictionary?
        if NSAppleScript(source: source)?.executeAndReturnError(&info) != nil { return .done }
        if (info?[NSAppleScript.errorNumber] as? Int) == -128 { return .cancelled }  // user pressed Cancel
        return .failed(info?[NSAppleScript.errorMessage] as? String ?? "The helper script failed.")
    }

    static func install() -> Outcome {
        run(script: "install-helper.sh",
            prompt: "AWDLGuard wants to install its background helper, which keeps AWDL turned off.")
    }

    static func uninstall() -> Outcome {
        run(script: "uninstall-awdlguard.sh",
            prompt: "AWDLGuard wants to uninstall itself and its background helper, and turn AWDL back on.")
    }
}
