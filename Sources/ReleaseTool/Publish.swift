import AppUpdate
import Common
import Foundation

/// What publish checks before it builds
struct PublishState {
    var head: String
    var originMain: String
    var version: String
    var latest: ReleaseVersion
    var isTagTaken: Bool
}

/// - Returns: why the state can't be released. nil: it can
func publishRefusal(_ state: PublishState) -> String? {
    if state.head != state.originMain { return "HEAD (\(state.head)) isn't origin/main (\(state.originMain))" }
    guard let version = ReleaseVersion(state.version) else { return "the version '\(state.version)' isn't X.Y.Z" }
    if version <= state.latest { return "the version \(version) isn't newer than the latest release, \(state.latest)" }
    if state.isTagTaken { return "the tag v\(version) exists already" }
    return nil
}

/// The guard against a release that no installed MarSpace would accept as its update, and that would lose the permission to
/// control the windows: another certificate or bundle id than the one of the latest release
func checkSigningIdentity(of app: URL, updating previous: URL, _ change: SigningIdentityChange) throws {
    do {
        try CodeIdentity(of: previous).verify(app)
    } catch {
        switch change {
            case .refuse:
                throw ReleaseError.refused("""
                    the latest release doesn't accept this build as its update. \(error)
                    Every installed MarSpace would refuse it, and macOS would ask for the permission again. \
                    If that is wanted: --accept-changed-signing-identity
                    """)
            case .accept:
                say("WARNING: every installed MarSpace will refuse this update, and macOS will ask for the permission again. \(error)")
        }
    }
}

extension Repository {
    func publish(_ options: PublishOptions) async throws {
        try await step("The signing identity") { try await requireDeveloperIDApplication(options.codesignIdentity) }
        try requireCleanTree()
        let notes = URL(filePath: options.notes, relativeTo: root)
        guard FileManager.default.isReadableFile(atPath: notes.path) else { throw ReleaseError.refused("can't read \(notes.path)") }
        let version = try version()
        let latest = try await step("The latest release") { try await ReleaseFeed().latest(.now) }
        _ = try git("fetch", "--quiet", "origin", "main")
        let commit = try git("rev-parse", "HEAD")
        let state = PublishState(
            head: commit,
            originMain: try git("rev-parse", "FETCH_HEAD"),
            version: version,
            latest: latest.version,
            isTagTaken: try !git("ls-remote", "--tags", "origin", "refs/tags/v\(version)").isEmpty,
        )
        if let refusal = publishRefusal(state) { throw ReleaseError.refused(refusal) }
        guard let releaseVersion = ReleaseVersion(version) else { return } // Refused above

        let app = try await build(BuildPlan(codesignIdentity: options.codesignIdentity, version: version, signing: .release))
        try await withTemporaryFolder { folder in
            try await step("The signature of release \(latest.version)") {
                let download = try await download(latest.asset, into: folder)
                try await withApp(in: download) { previous in
                    try checkSigningIdentity(of: app, updating: previous, options.signingIdentityChange)
                }
            }
            let image = try await step("The disk image") {
                try await makeDiskImage(of: app, version: releaseVersion, options.codesignIdentity, .release, into: release)
            }
            let create = [
                "gh", "release", "create", "v\(version)", "--repo", marSpaceRepository, "--target", commit,
                "--title", "MarSpace \(version)", "--notes-file", notes.path, image.path,
            ]
            try await notarizeAndCreateRelease(image, options.notaryProfile, create, options.publication, commandResult)
        }
    }
}

/// Asks the certificate of the identity, not its name: a throwaway binary is signed with it
func requireDeveloperIDApplication(_ identity: String) async throws {
    try await withTemporaryFolder { folder in
        let probe = folder.appending(path: "probe")
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: probe)
        try codesign(probe, identity, .local, [])
        do {
            try CodeIdentity.developerIDApplication().verify(probe)
        } catch {
            throw ReleaseError.refused("the identity isn't a Developer ID Application certificate. \(error)")
        }
    }
}

/// The disk image of a release, signed with the identifier of the app: the requirement of the app verifies the image too,
/// before anything mounts it
func makeDiskImage(
    of app: URL,
    version: ReleaseVersion,
    _ identity: String,
    _ signing: Signing,
    into folder: URL,
) async throws -> URL {
    let minimum = try output(["plutil", "-extract", "LSMinimumSystemVersion", "raw", app.appending(path: "Contents/Info.plist").path])
    guard let minimumMacOS = MacOSVersion(minimum) else {
        throw ReleaseError.invalidBuild("LSMinimumSystemVersion '\(minimum)' isn't X.Y")
    }
    let image = folder.appending(path: ReleaseAsset.diskImageName(version, minimumMacOS: minimumMacOS))
    try await withTemporaryFolder { content in
        try run(["ditto", app.path, content.appending(path: appBundleName).path])
        try run(["hdiutil", "create", "-quiet", "-volname", "MarSpace", "-srcfolder", content.path, "-fs", "APFS", "-format", "ULFO", image.path])
    }
    try codesign(image, identity, signing, ["--identifier", stableAeroSpaceAppId])
    // What the installed MarSpace checks
    do {
        try CodeIdentity(of: app).verify(image)
    } catch {
        throw ReleaseError.invalidBuild("the app's requirement doesn't accept its disk image. \(error)")
    }
    return image
}

private func download(_ asset: ReleaseAsset, into folder: URL) async throws -> URL {
    let request = ReleaseFeed.request(asset.url, accept: "application/octet-stream")
    let (file, response) = try await URLSession(configuration: ReleaseFeed.sessionConfiguration(.now)).download(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard status == 200, size == asset.size else {
        throw ReleaseError.download("HTTP status \(status), \(size) of \(asset.size) bytes")
    }
    say("    \(asset.name): \(size) bytes")
    let destination = folder.appending(path: asset.name)
    try FileManager.default.moveItem(at: file, to: destination)
    return destination
}

/// The app of a release file, for the duration of the body
func withApp<T>(in file: URL, _ body: (URL) async throws -> T) async throws -> T {
    try await withTemporaryFolder { folder in
        if file.pathExtension == "dmg" {
            try run(["hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", folder.path, file.path])
            do {
                let result = try await body(try app(in: folder))
                try run(["hdiutil", "detach", "-quiet", folder.path])
                return result
            } catch {
                try? run(["hdiutil", "detach", "-quiet", "-force", folder.path])
                throw error
            }
        } else {
            // The zip of the releases up to 0.0.7, in a folder of their version
            try run(["ditto", "-x", "-k", file.path, folder.path])
            return try await body(try app(in: folder))
        }
    }
}

private func app(in folder: URL) throws -> URL {
    let folders = [folder] + (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
    let apps = folders.map { $0.appending(path: appBundleName) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard let app = apps.first else { throw ReleaseError.download("there is no \(appBundleName) in it") }
    return app
}
