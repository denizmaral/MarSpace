import Common
import Foundation

/// Why a release didn't become the installed app. The installed one is untouched then
public enum InstallFailure: Error, Equatable, Sendable, CustomStringConvertible {
    case download(ReleaseDownloadError)
    /// Signed by somebody else than the installed app, or changed after it was signed
    case wrongSigner(String)
    /// The app in it isn't the version that the release says, or not newer than the installed one: a feed can't bring back an old release
    case otherVersion(String)
    case needsNewerMacOS(MacOSVersion)
    /// No room, or the image can't be mounted or copied
    case staging(String)
    /// The checked app isn't there anymore: macOS empties the folders for temporary files
    case gone
    case swap(String)

    public var description: String {
        switch self {
            case .download(let error): "the download failed: \(error)"
            case .wrongSigner(let reason): "it isn't signed like the installed app: \(reason)"
            case .otherVersion(let reason): reason
            case .needsNewerMacOS(let version): "it needs macOS \(version)"
            case .staging(let reason): "it can't be unpacked: \(reason)"
            case .gone: "macOS removed it before it was installed"
            case .swap(let reason): "it can't take the place of the installed app: \(reason)"
        }
    }
}

/// An app that was checked and waits on the volume of the installed one
public struct StagedUpdate: Equatable, Sendable {
    public let version: ReleaseVersion
    /// Has the app and nothing else that is needed
    let folder: URL

    var app: URL { folder.appending(path: appBundleName) }
}

/// The new app has the place of the old one, and the old one waits where the new one was
public struct SwappedUpdate: Codable, Equatable, Sendable {
    public let version: ReleaseVersion
    public let installed: URL
    public let oldApp: URL
    private let folder: URL

    init(_ staged: StagedUpdate, _ installed: URL) {
        (version, self.installed, oldApp, folder) = (staged.version, installed, staged.app, staged.folder)
    }

    /// The old app has its place again
    public func swapBack() throws(InstallFailure) { try swapPlaces(oldApp, installed) }

    /// Removes the app that isn't installed: the old one, or after ``swapBack()`` the new one
    public func removeTheOther() { remove(folder) }
}

/// Brings a release into the place of the installed app. Nothing of the installed app changes before ``swap(_:)``
public struct UpdateInstaller: Equatable, Sendable {
    /// What the update has to satisfy is asked of this app, on the disk: macOS keys the permission to control the windows to it
    public let installed: URL
    private let runningMacOS: MacOSVersion
    /// Where the releases wait. nil: where macOS wants it, on the volume of the installed app
    private let stagingArea: URL?

    /// Of every release, frozen: by it a version finds the image that an older one left attached (``DiskImage/withMounted(_:at:_:)``)
    private static let imageName = "\(stableAeroSpaceAppId).update.dmg"

    public init(installed: URL) { self.init(installed: installed, runningMacOS: .running) }

    init(installed: URL, runningMacOS: MacOSVersion, stagingArea: URL? = nil) {
        (self.installed, self.runningMacOS, self.stagingArea) = (installed, runningMacOS, stagingArea)
    }

    /// Downloads the release, checks it, and puts its app on the volume of the installed one
    ///
    /// - Parameter progress: of the download, see ``ReleaseAsset/download(into:as:_:progress:)``
    @concurrent
    public func stage(
        _ release: Release,
        _ configuration: URLSessionConfiguration = ReleaseFeed.sessionConfiguration(.now),
        progress: @escaping @Sendable (Double) -> Void = { _ in },
    ) async throws(InstallFailure) -> StagedUpdate {
        let staged = StagedUpdate(version: release.version, folder: try newFolder())
        do throws(InstallFailure) {
            let image = try await download(release.asset, into: staged.folder, configuration, progress)
            try UpdateStep.verification.measured { () throws(InstallFailure) in try verifySigner(of: image) } // Before anything mounts it
            try await UpdateStep.staging.measured { () async throws(InstallFailure) in try await copyApp(of: image, to: staged) }
            remove(image)
            try UpdateStep.verification.measured { () throws(InstallFailure) in try verify(staged) }
        } catch {
            discard(staged)
            throw error
        }
        return staged
    }

    /// Checks the app once more, minutes or days later, and lets it trade places with the installed one, in one step: at every moment there is
    /// a whole app in the place, also when the power goes off
    public func swap(_ staged: StagedUpdate) throws(InstallFailure) -> SwappedUpdate {
        guard FileManager.default.fileExists(atPath: staged.app.path) else { throw .gone }
        try UpdateStep.verification.measured { () throws(InstallFailure) in try verify(staged) }
        try UpdateStep.swap.measured { () throws(InstallFailure) in try swapPlaces(staged.app, installed) }
        return SwappedUpdate(staged, installed)
    }

    public func discard(_ staged: StagedUpdate) { remove(staged.folder) }

    /// On the volume of the installed app: only there two apps can trade places
    private func newFolder() throws(InstallFailure) -> URL {
        do {
            if let stagingArea {
                let folder = stagingArea.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return folder
            }
            return try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        } catch {
            throw .staging(error.localizedDescription)
        }
    }

    func download(
        _ asset: ReleaseAsset, into folder: URL, _ configuration: URLSessionConfiguration, _ progress: @escaping @Sendable (Double) -> Void,
    ) async throws(InstallFailure) -> URL {
        do throws(ReleaseDownloadError) {
            return try await asset.download(into: folder, as: Self.imageName, configuration, progress: progress)
        } catch {
            throw .download(error)
        }
    }

    private func copyApp(of image: URL, to staged: StagedUpdate) async throws(InstallFailure) {
        do {
            let mountPoint = staged.folder.appending(path: "image")
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: false)
            try await DiskImage.withMounted(image, at: mountPoint) {
                try FileManager.default.copyItem(at: $0.appending(path: appBundleName), to: staged.app)
            }
        } catch let error as DiskImageError {
            throw .staging(error.description)
        } catch {
            throw .staging(error.localizedDescription)
        }
    }

    private func verify(_ staged: StagedUpdate) throws(InstallFailure) {
        try verifySigner(of: staged.app)
        let (new, old) = (try AppInfo(of: staged.app), try AppInfo(of: installed))
        guard new.version == staged.version else { throw .otherVersion("the app in release \(staged.version) says that it's \(new.version)") }
        guard new.version > old.version else { throw .otherVersion("the installed \(old.version) isn't older than \(new.version)") }
        guard new.minimumMacOS <= runningMacOS else { throw .needsNewerMacOS(new.minimumMacOS) }
    }

    private func verifySigner(of code: URL) throws(InstallFailure) {
        do {
            try CodeIdentity(of: installed).verify(code)
        } catch {
            throw .wrongSigner(error.description)
        }
    }
}

/// What the bundle says about itself, read from the disk: `Bundle` remembers what was at the path before
private struct AppInfo {
    let version: ReleaseVersion
    let minimumMacOS: MacOSVersion

    init(of app: URL) throws(InstallFailure) {
        struct Info: Decodable {
            let CFBundleShortVersionString: String
            let LSMinimumSystemVersion: String
        }
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")), let info = try? PropertyListDecoder().decode(Info.self, from: data),
              let version = ReleaseVersion(info.CFBundleShortVersionString), let minimumMacOS = MacOSVersion(info.LSMinimumSystemVersion)
        else { throw .otherVersion("\(app.path) doesn't say which version it is") }
        (self.version, self.minimumMacOS) = (version, minimumMacOS)
    }
}

private func swapPlaces(_ one: URL, _ other: URL) throws(InstallFailure) {
    let result = unsafe renamex_np(one.path, other.path, UInt32(RENAME_SWAP))
    if result != 0 { throw .swap(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO).localizedDescription) }
}

private func remove(_ url: URL) {
    do {
        try FileManager.default.removeItem(at: url)
    } catch {
        updateLogger.error("can't remove \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
}
