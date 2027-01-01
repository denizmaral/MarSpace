import Common
import Foundation

/// The folder of MarSpace in Application Support, with what has to stay: macOS deletes what is in the caches or in `/tmp`
struct AppFolder {
    let url: URL

    static let applicationSupport = AppFolder(url: URL.applicationSupportDirectory.appending(path: "MarSpace", directoryHint: .isDirectory))

    /// The debug app and the release share this folder. Each has its own lock, crash record and window placements.
    func file(_ name: String, appId: String = aeroSpaceAppId) -> URL {
        url.appending(path: "\(appId).\(name)", directoryHint: .notDirectory)
    }

    /// At the first launch it isn't there yet. Only the user can open it
    func make() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
