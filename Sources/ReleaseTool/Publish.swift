import AppUpdate
import Common
import Foundation

/// What publish checks before it builds
struct PublishState {
    var head: String
    var originMain: String
    var version: String
    var latest: ReleaseVersion
    var remoteTags: Set<String>
}

/// The version that publish releases. Throws why the state can't be released
func versionToPublish(_ state: PublishState) throws(ReleaseError) -> ReleaseVersion {
    if state.head != state.originMain { throw .refused("HEAD (\(state.head)) isn't origin/main (\(state.originMain))") }
    guard let version = ReleaseVersion(state.version) else { throw .refused("the version '\(state.version)' isn't X.Y.Z") }
    if version <= state.latest { throw .refused("the version \(version) isn't newer than the latest release, \(state.latest)") }
    if state.remoteTags.contains(version.tag) { throw .refused("the tag \(version.tag) exists already") }
    return version
}

/// The names of the tags that `git ls-remote --tags --refs` lists: a hash, a tab and the ref in each line
func tagNames(_ lsRemote: String) -> Set<String> {
    let prefix = "refs/tags/"
    return Set(lsRemote.split(separator: "\n").compactMap { line in
        guard let ref = line.split(separator: "\t").last, ref.hasPrefix(prefix) else { return nil }
        return String(ref.dropFirst(prefix.count)) // A name can have slashes
    })
}

/// The guard against a release that no installed MarSpace would accept as its update, and that would lose the permission to
/// control the windows: another certificate or bundle id than the one of the latest release
func checkSigningIdentity(of app: URL, updating previous: URL, _ change: SigningIdentityChange) throws {
    // A build that can't be read or was changed is never released. Asked by itself: a check against another identity says
    // that the identity is another one, not that the build is damaged too
    try CodeIdentity(of: app).verify(app)
    do {
        try CodeIdentity(of: previous).verify(app)
    } catch CodeIdentityError.requirementFailed(let path) {
        let error = CodeIdentityError.requirementFailed(path: path)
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
        let latest = try await step("The latest release") { try await ReleaseFeed().latest(.now) }
        _ = try git("fetch", "--quiet", "origin", "main")
        let commit = try git("rev-parse", "HEAD")
        let version = try versionToPublish(PublishState(
            head: commit,
            originMain: try git("rev-parse", "FETCH_HEAD"),
            version: try version(),
            latest: latest.version,
            remoteTags: tagNames(try git("ls-remote", "--tags", "--refs", "origin")),
        ))

        let app = try await build(BuildPlan(codesignIdentity: options.codesignIdentity, version: version.description, signing: .release))
        try await withTemporaryFolder { folder in
            try await step("The signature of release \(latest.version)") {
                let download = try await download(latest.asset, into: folder)
                try await withApp(in: download, latest.asset.kind) { previous in
                    try checkSigningIdentity(of: app, updating: previous, options.signingIdentityChange)
                }
            }
            let image = try await step("The disk image") {
                try await makeDiskImage(of: app, version: version, options.codesignIdentity, .release, into: release)
            }
            let create = [
                "gh", "release", "create", version.tag, "--repo", marSpaceRepository, "--target", commit,
                "--title", "MarSpace \(version)", "--notes-file", notes.path, image.path,
            ]
            try await notarizeAndCreateRelease(image, try CodeIdentity(of: app), options.notaryProfile, create, options.publication, commandResult)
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
func withApp<T>(in file: URL, _ kind: ReleaseAsset.Kind, _ body: (URL) async throws -> T) async throws -> T {
    try await withTemporaryFolder { folder in
        switch kind {
            case .diskImage:
                try run(["hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", folder.path, file.path])
                do {
                    let result = try await body(try app(in: folder))
                    try run(["hdiutil", "detach", "-quiet", folder.path])
                    return result
                } catch {
                    try? run(["hdiutil", "detach", "-quiet", "-force", folder.path])
                    throw error
                }
            case .legacyZip:
                // In a folder of their version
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
