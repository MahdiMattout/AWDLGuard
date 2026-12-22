import AppKit

// Repairing, updating and uninstalling AWDLGuard, with the alerts along the way.
final class Maintenance {
    private let model: AppModel
    private let closePanel: () -> Void
    private var offeredRepair = false  // at most once per launch
    private var busy = false           // the administrator password is being asked for

    init(model: AppModel, closePanel: @escaping () -> Void) {
        self.model = model
        self.closePanel = closePanel
    }

    // MARK: Repair

    // At launch, if the background service isn't in order.
    func offerRepairIfNeeded(_ st: DaemonStatus?) {
        if offeredRepair || busy { return }
        offeredRepair = true
        guard let prompt = HelperPrompt.make(state: model.helperState, daemonVersion: st?.version ?? "",
                                             appVersion: AppModel.appVersion, fromDiskImage: model.fromDiskImage)
        else { return }
        guard let button = prompt.button else { return Alerts.tell(prompt.title, prompt.text) }
        if Alerts.ask(prompt.title, prompt.text, button: button, cancel: "Not Now") { repair() }
    }

    // Installs the helper again from this app; fixes a missing, stopped or outdated one.
    func repair() {
        if busy { return }
        if case .failed(let message) = asAdministrator(HelperInstaller.install) {
            Alerts.tell("Couldn't repair AWDLGuard", message)
        }
        model.poll()
    }

    private func asAdministrator(_ work: () -> HelperInstaller.Outcome) -> HelperInstaller.Outcome {
        busy = true
        defer { busy = false }
        closePanel()
        NSApp.activate(ignoringOtherApps: true)
        return work()
    }

    // MARK: Updates

    func checkForUpdates() {
        if model.updateActivity != nil { return }
        model.updateActivity = "Checking for updates…"
        Updater.check { [weak self] result in
            guard let self else { return }
            self.model.updateActivity = nil
            let info = UpdateAlert.make(result, appVersion: AppModel.appVersion)
            guard let button = info.button else { return Alerts.tell(info.title, info.text) }
            guard Alerts.ask(info.title, info.text, button: button, cancel: "Not Now"),
                  case .available(let update) = result else { return }
            self.install(update)
        }
    }

    // Opens the new version's package in Installer, which quits this copy and opens the new one.
    private func install(_ update: Update) {
        model.updateActivity = "Downloading AWDLGuard \(update.version)…"
        Updater.download(update) { [weak self] result in
            guard let self else { return }
            self.model.updateActivity = nil
            switch result {
            case .success(let package):
                if !NSWorkspace.shared.open(package) {
                    Alerts.tell("Couldn't open the installer", "Open it yourself: \(package.path)")
                }
            case .failure(let error):
                Alerts.tell("Couldn't update AWDLGuard", error.localizedDescription)
            }
        }
    }

    // MARK: Uninstall

    // One step: the helper, its settings and history, and the app itself.
    func confirmUninstall() {
        guard Alerts.ask("Uninstall AWDLGuard?",
                         "AWDLGuard, its settings and its history are removed, and AWDL is turned back on.",
                         button: "Uninstall", cancel: "Cancel", destructive: true) else { return }

        // Open at login belongs to the user, not root: remove it here, and put it back if
        // the uninstall doesn't happen.
        let openAtLogin = model.loginItemEnabled
        if openAtLogin { model.setLoginItem(false) }
        let outcome = asAdministrator(HelperInstaller.uninstall)
        if case .done = outcome { return NSApp.terminate(nil) }
        if openAtLogin { model.setLoginItem(true) }
        if case .failed(let message) = outcome {
            Alerts.tell("Couldn't uninstall AWDLGuard", message)
            model.poll()
        }
    }
}
