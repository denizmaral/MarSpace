import AppUpdate
import Common
import Foundation

/// Whether this copy of MarSpace can update itself
enum UpdateSupport: Equatable {
    case installs(UpdateInstaller, current: ReleaseVersion)
    /// It looks for a new version and leads to its page. Nothing is downloaded
    case byHand(ByHandReason, current: ReleaseVersion)
    /// It never asks the network: there is no release that it could be compared with
    case developmentBuild

    enum ByHandReason: Equatable {
        /// Started from the disk image, or macOS runs a copy of it, because it was never moved out of the folder with the downloads
        case readOnlyVolume
        case notWritable

        var message: String {
            switch self {
                case .readOnlyVolume: "Move \(aeroSpaceAppName) to the Applications folder, then it can update itself"
                case .notWritable: "You may not change \(aeroSpaceAppName) in its folder: install the new version by hand"
            }
        }
    }

    /// Decided once, at the launch
    static let ofThisCopy = UpdateSupport(app: Bundle.main.bundleURL, id: Bundle.main.bundleIdentifier, version: aeroSpaceAppVersion)

    /// - Parameter version: of the running app
    init(app: URL, id: String?, version: String, isOnReadOnlyVolume: (URL) -> Bool = Self.isOnReadOnlyVolume, isWritable: (URL) -> Bool = Self.isWritable) {
        guard app.pathExtension == "app", id == stableAeroSpaceAppId, let current = ReleaseVersion(version) else {
            self = .developmentBuild
            return
        }
        if isOnReadOnlyVolume(app) {
            self = .byHand(.readOnlyVolume, current: current)
        } else if !isWritable(app) || !isWritable(app.deletingLastPathComponent()) { // A folder that moves to another one is changed too: its ".."
            self = .byHand(.notWritable, current: current)
        } else {
            self = .installs(UpdateInstaller(installed: app), current: current)
        }
    }

    private static func isOnReadOnlyVolume(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false }
    private static func isWritable(_ url: URL) -> Bool { FileManager.default.isWritableFile(atPath: url.path) }

    /// The version that runs. nil: it isn't one
    var current: ReleaseVersion? {
        switch self {
            case .installs(_, let current), .byHand(_, let current): current
            case .developmentBuild: nil
        }
    }
}
