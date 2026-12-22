import Foundation

// Check for Updates: what the app makes of GitHub's answer for the latest release.
func registerUpdateTests(_ t: Tests) {
    let sum = String(repeating: "0123456789abcdef", count: 4)
    let base = "https://github.com/MahdiMattout/AWDLGuard/releases/download"
    // GitHub's answer for a release, cut down to a few fields.
    func release(_ tag: String, asset name: String, url: String? = nil, digest: Any? = nil) -> Data {
        let asset: [String: Any] = ["name": name, "size": 2_061_500, "state": "uploaded",
                                    "browser_download_url": url ?? "\(base)/\(tag)/\(name)",
                                    "digest": digest ?? "sha256:\(sum)"]
        return try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "draft": false, "assets": [asset]] as [String: Any])
    }
    func check(_ reply: Data?, status: Int = 200, app: String = "0.6.0") -> UpdateCheck {
        UpdateCheck.make(reply: reply, httpStatus: status, appVersion: app)
    }

    t.add("update_check_offers_a_newer_release") {
        let update = Update(version: "0.7.0", package: URL(string: "\(base)/v0.7.0/AWDLGuard-0.7.0.pkg")!, sha256: sum)
        t.expect(check(release("v0.7.0", asset: "AWDLGuard-0.7.0.pkg")), .available(update))
        // Compared as numbers: 0.10.0 is newer than 0.9.1.
        if case .available(let u) = check(release("v0.10.0", asset: "AWDLGuard-0.10.0.pkg"), app: "0.9.1") {
            t.expect(u.version, "0.10.0")
        } else { t.check(false, "0.10.0 not offered to 0.9.1") }
    }

    t.add("update_check_is_quiet_when_current_or_newer") {
        t.expect(check(release("v0.6.0", asset: "AWDLGuard-0.6.0.pkg")), .upToDate)
        t.expect(check(release("v0.5.0", asset: "AWDLGuard-0.5.0.dmg")), .upToDate)
        t.expect(check(release("v0.9.1", asset: "AWDLGuard-0.9.1.pkg"), app: "0.10.0"), .upToDate)
    }

    // The package runs as root, so anything unexpected is refused.
    t.add("update_check_only_accepts_this_projects_package_with_a_checksum") {
        func refused(_ data: Data, _ what: String) {
            if case .failed = check(data) { return }
            t.check(false, "\(what) was accepted")
        }
        let name = "AWDLGuard-0.7.0.pkg"
        refused(release("v0.7.0", asset: "AWDLGuard-0.7.0.dmg"), "a release without a package")
        refused(release("v0.7.0", asset: name, url: "https://example.com/\(name)"), "another site")
        refused(release("v0.7.0", asset: name, url: "http://github.com/MahdiMattout/AWDLGuard/releases/download/v0.7.0/\(name)"), "http")
        refused(release("v0.7.0", asset: name, url: "https://github.com/MahdiMattout/AWDLGuard/releases/download/../../../../x/\(name)"), "a path that climbs out")
        refused(release("v0.7.0", asset: name, digest: NSNull()), "a missing checksum")
        refused(release("v0.7.0", asset: name, digest: "sha256:abc"), "a short checksum")
        refused(release("v0.7.0/../x", asset: name), "an odd tag")
        refused(Data("<html>".utf8), "a page that isn't JSON")
    }

    t.add("update_check_explains_failures") {
        t.expect(check(nil, status: 403), .failed("GitHub is limiting update checks from your network. Try again in an hour."))
        t.expect(check(nil, status: 429), .failed("GitHub is limiting update checks from your network. Try again in an hour."))
        t.expect(check(nil, status: 500), .failed("GitHub answered with error 500. Try again later."))
    }

    t.add("update_alert_texts") {
        let update = Update(version: "0.7.0", package: URL(string: "\(base)/v0.7.0/AWDLGuard-0.7.0.pkg")!, sha256: sum)
        let offer = UpdateAlert.make(.available(update), appVersion: "0.6.0")
        t.expect(offer.title, "AWDLGuard 0.7.0 is available")
        t.expect(offer.text, "You have 0.6.0. AWDLGuard downloads the new version and opens its installer. "
                 + "Your settings and history stay.")
        t.expect(offer.button, "Update")
        let current = UpdateAlert.make(.upToDate, appVersion: "0.6.0")
        t.expect(current.title, "AWDLGuard is up to date")
        t.expect(current.text, "You have the latest version, 0.6.0.")
        t.check(current.button == nil, "nothing to update")
        t.expect(UpdateAlert.make(.failed("Why."), appVersion: "0.6.0").title, "Couldn't check for updates")
        t.expect(UpdateAlert.make(.failed("Why."), appVersion: "0.6.0").text, "Why.")
    }

    t.add("downloaded_update_must_match_its_checksum") {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("awdlguard-sum-\(getpid())")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        t.check(Update.file(file, matches: abc), "SHA-256 of abc")
        t.check(Update.file(file, matches: abc.uppercased()), "upper case")
        t.check(!Update.file(file, matches: sum), "another checksum")
        t.check(!Update.file(file.appendingPathExtension("missing"), matches: abc), "a missing file")
    }
}
