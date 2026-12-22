import CryptoKit
import Foundation

// Check for Updates: what to make of GitHub's answer for the latest release. The
// package installs as root, so only this project's own package, with a checksum,
// is ever offered.

struct Update: Equatable {
    var version: String
    var package: URL
    var sha256: String

    static let latestRelease = URL(string: "https://api.github.com/repos/MahdiMattout/AWDLGuard/releases/latest")!
    static let downloads = "https://github.com/MahdiMattout/AWDLGuard/releases/download"

    static func file(_ file: URL, matches sha256: String) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256.lowercased()
    }
}

enum UpdateCheck: Equatable {
    case upToDate
    case available(Update)
    case failed(String)

    private struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var url: String
            var digest: String?
            enum CodingKeys: String, CodingKey { case name, url = "browser_download_url", digest }
        }
        var tag: String
        var assets: [Asset]
        enum CodingKeys: String, CodingKey { case tag = "tag_name", assets }
    }

    static func make(reply: Data?, httpStatus: Int, appVersion: String) -> UpdateCheck {
        if httpStatus == 403 || httpStatus == 429 {
            return .failed("GitHub is limiting update checks from your network. Try again in an hour.")
        }
        if httpStatus != 200 { return .failed("GitHub answered with error \(httpStatus). Try again later.") }
        guard let reply, let release = try? JSONDecoder().decode(Release.self, from: reply), release.tag.hasPrefix("v"),
              let latest = numbers(String(release.tag.dropFirst())), let mine = numbers(appVersion)
        else { return .failed("GitHub's answer couldn't be read. Try again later.") }
        if !mine.lexicographicallyPrecedes(latest) { return .upToDate }

        let version = String(release.tag.dropFirst())
        let name = "AWDLGuard-\(version).pkg"
        guard let asset = release.assets.first(where: { $0.name == name }),
              asset.url == "\(Update.downloads)/\(release.tag)/\(name)", let url = URL(string: asset.url),
              let sum = sha256(asset.digest)
        else { return .failed("AWDLGuard \(version) is out, but its installer can't be downloaded from here. Try again later.") }
        return .available(Update(version: version, package: url, sha256: sum))
    }

    // The checksum in "sha256:<64 hex digits>"; nil for anything else.
    private static func sha256(_ digest: String?) -> String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let sum = digest.dropFirst("sha256:".count)
        return sum.utf8.count == 64 && sum.allSatisfy { $0.isASCII && $0.isHexDigit } ? String(sum) : nil
    }

    // "0.10.0" as [0, 10, 0]; nil for anything but three plain numbers.
    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { part in
            part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil
        }
        let known = parts.compactMap { $0 }
        return parts.count == 3 && known.count == 3 ? known : nil
    }
}

// The alert that answers Check for Updates. Without a `button` it only has OK.
struct UpdateAlert: Equatable {
    var title: String
    var text: String
    var button: String?

    static func make(_ check: UpdateCheck, appVersion: String) -> UpdateAlert {
        switch check {
        case .upToDate:
            return UpdateAlert(title: "AWDLGuard is up to date", text: "You have the latest version, \(appVersion).")
        case .available(let update):
            return UpdateAlert(title: "AWDLGuard \(update.version) is available",
                               text: "You have \(appVersion). AWDLGuard downloads the new version and opens its installer. "
                                   + "Your settings and history stay.",
                               button: "Update")
        case .failed(let why):
            return UpdateAlert(title: "Couldn't check for updates", text: why)
        }
    }
}
