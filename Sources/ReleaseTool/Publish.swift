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
        try await step("The signing identity") { try await requireIdentity(options.codesignIdentity, for: options.notarization) }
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

        let app = try await build(BuildPlan(codesignIdentity: options.codesignIdentity, version: version.description, signing: options.notarization.signing))
        try await withTemporaryFolder { folder in
            try await step("The signature of release \(latest.version)") {
                // A name of its own, see `DiskImage.withMounted`
                let download = try await latest.asset.download(into: folder, as: "\(stableAeroSpaceAppId).latest-release")
                say("    \(latest.asset.name): \(latest.asset.size) bytes")
                try await withApp(in: download, latest.asset.kind) { previous in
                    try checkSigningIdentity(of: app, updating: previous, options.signingIdentityChange)
                }
            }
            let image = try await step("The disk image") {
                try await makeDiskImage(of: app, version: version, options.codesignIdentity, options.notarization.signing, into: release)
            }
            let create = createCommand(version, commit: commit, notes: notes, image, options.publication)
            try await createRelease(of: image, try CodeIdentity(of: app), options.notarization, create, options.publication, commandResult)
        }
    }
}

func createCommand(_ version: ReleaseVersion, commit: String, notes: URL, _ image: URL, _ publication: Publication) -> [String] {
    let command = [
        "gh", "release", "create", version.tag, "--repo", marSpaceRepository, "--target", commit,
        "--title", "MarSpace \(version)", "--notes-file", notes.path, image.path,
    ]
    return switch publication {
        case .create, .dryRun: command
        case .prerelease: command + ["--prerelease"]
    }
}

/// Before the build, which takes minutes
func requireIdentity(_ identity: String, for notarization: Notarization) async throws {
    switch notarization {
        case .byApple: try await requireDeveloperIDApplication(identity)
        case .without: say("WARNING: not notarized, macOS will block the first launch after a download")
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
        try run(["diskutil", "image", "create", "from", "--format", "ULFO", "--volumeName", "MarSpace", content.path, image.path])
    }
    try codesign(image, identity, signing, ["--identifier", stableAeroSpaceAppId])
    return image
}

/// The app of a release file, for the duration of the body
func withApp<T>(in file: URL, _ kind: ReleaseAsset.Kind, _ body: (URL) async throws -> T) async throws -> T {
    try await withTemporaryFolder { folder in
        switch kind {
            case .diskImage:
                return try await DiskImage.withMounted(file, at: folder) { try await body(try app(in: $0)) }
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
    guard let app = apps.first else { throw ReleaseError.refused("there is no \(appBundleName) in the latest release") }
    return app
}
