import AppKit

// Talks to GitHub for Check for Updates, only when the user asks. Completions run
// on the main queue.
enum Updater {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    // Ephemeral: no cookies, and no cache files left behind after an uninstall.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    static func check(done: @escaping (UpdateCheck) -> Void) {
        var request = URLRequest(url: Update.latestRelease)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            let result: UpdateCheck
            if let http = response as? HTTPURLResponse {
                result = .make(reply: data, httpStatus: http.statusCode, appVersion: AppModel.appVersion)
            } else {
                result = .failed(error?.localizedDescription ?? "GitHub didn't answer. Try again later.")
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    // Downloads the package to a temporary folder and checks it against the release's checksum.
    static func download(_ update: Update, done: @escaping (Result<URL, Error>) -> Void) {
        session.downloadTask(with: update.package) { file, response, error in
            let result = Result<URL, Error> {
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw error ?? Failure(errorDescription: "The download failed. Try again later.")
                }
                guard Update.file(file, matches: update.sha256) else {
                    throw Failure(errorDescription: "The download doesn't match the release's checksum, so it wasn't opened. Try again later.")
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let package = folder.appendingPathComponent(update.package.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: package)
                return package
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}
