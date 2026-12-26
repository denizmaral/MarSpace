@testable import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

/// Ad hoc signed apps: the installed one requires what the certificate of a release is for the real one
struct UpdateInstallerTest {
    private static let requirement = "identifier \"\(stableAeroSpaceAppId)\""

    private struct Desk {
        let fixture: Fixture
        let installed: URL
        var installer: UpdateInstaller { UpdateInstaller(installed: installed, runningMacOS: MacOSVersion("26.0")!) }

        init() throws {
            fixture = try Fixture()
            installed = try fixture.app("installed", identifier: stableAeroSpaceAppId, version: "1.0.0", requirement: UpdateInstallerTest.requirement)
        }

        /// A release with an app in a disk image that is signed like the app
        func release(_ version: String, app appVersion: String? = nil, identifier: String = stableAeroSpaceAppId, minimumMacOS: String = "15.0") async throws -> (Release, URLSessionConfiguration) {
            let app = try fixture.app(UUID().uuidString, identifier: identifier, version: appVersion ?? version, minimumMacOS: minimumMacOS, requirement: UpdateInstallerTest.requirement)
            return try await release(version, with: app)
        }

        func release(_ version: String, with app: URL, tamper: (URL) throws -> Void = { _ in }) async throws -> (Release, URLSessionConfiguration) {
            let version = try #require(ReleaseVersion(version))
            let image = try await makeDiskImage(of: app, version: version, "-", .local, into: app.deletingLastPathComponent())
            try tamper(image)
            return try DownloadServer.release(version, .init(parts: [try Data(contentsOf: image)]), name: image.lastPathComponent)
        }

        func failure(_ release: (Release, URLSessionConfiguration)) async -> InstallFailure? {
            do throws(InstallFailure) {
                _ = try await installer.stage(release.0, release.1)
                return nil
            } catch {
                return error
            }
        }

        var installedVersion: String? { version(of: installed) }

        func version(of app: URL) -> String? {
            let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            return info?["CFBundleShortVersionString"] as? String
        }
    }

    @Test func aNewerReleaseTradesPlacesWithTheInstalledApp() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let release = try await desk.release("1.0.1")
        let staged = try await desk.installer.stage(release.0, release.1)
        #expect(desk.installedVersion == "1.0.0")

        let swapped = try desk.installer.swap(staged)
        #expect(desk.installedVersion == "1.0.1")
        #expect(desk.version(of: swapped.oldApp) == "1.0.0")
        try CodeIdentity(of: swapped.oldApp).verify(desk.installed)

        try swapped.swapBack()
        #expect(desk.installedVersion == "1.0.0")
        #expect(desk.version(of: swapped.oldApp) == "1.0.1")
        swapped.removeTheOther()
        #expect(!FileManager.default.fileExists(atPath: swapped.oldApp.path))
        #expect(desk.installedVersion == "1.0.0")
    }

    /// The image is refused before it's mounted: with an app in it that would be accepted, only the signature of the image is wrong
    @Test func anImageOfSomebodyElseIsNeverMounted() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let app = try desk.fixture.app("new", identifier: stableAeroSpaceAppId, version: "1.0.1", requirement: Self.requirement)
        let release = try await desk.release("1.0.1", with: app) { try codesign($0, "-", .local, ["--force", "--identifier", "com.example.other"]) }
        guard case .wrongSigner(let reason) = await desk.failure(release) else {
            Issue.record("accepted")
            return
        }
        #expect(reason.contains(".dmg"))
    }

    @Test func anAppOfSomebodyElseInAnImageOfOurs() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        guard case .wrongSigner(let reason) = await desk.failure(try await desk.release("1.0.1", identifier: "com.example.other")) else {
            Issue.record("accepted")
            return
        }
        #expect(reason.contains(appBundleName))
    }

    /// The feed says a newer version than the app in the image has, or an old release is offered again
    @Test(arguments: [("1.0.2", "1.0.1"), ("1.0.0", "1.0.0"), ("0.9.0", "0.9.0")])
    func anotherVersionThanTheReleaseOrAnOldOne(release: String, app: String) async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        guard case .otherVersion = await desk.failure(try await desk.release(release, app: app)) else {
            Issue.record("accepted")
            return
        }
        #expect(desk.installedVersion == "1.0.0")
    }

    @Test func anAppThatNeedsANewerMacOS() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        #expect(await desk.failure(try await desk.release("1.0.1", minimumMacOS: "26.1")) == .needsNewerMacOS(MacOSVersion("26.1")!))
    }

    @Test func aFailedDownload() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let release = try DownloadServer.release(ReleaseVersion("1.0.1")!, .init(status: 500, parts: []), name: "MarSpace-v1.0.1-macos15.0.dmg")
        #expect(await desk.failure(release) == .download(.httpStatus(500)))
    }

    /// Days can be between the two checks
    @Test func anAppThatWasChangedAfterItWasCheckedIsNotInstalled() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let release = try await desk.release("1.0.1")
        let staged = try await desk.installer.stage(release.0, release.1)
        try Data("changed".utf8).write(to: staged.app.appending(path: "Contents/Resources/file"))
        #expect(throws: InstallFailure.self) { _ = try desk.installer.swap(staged) }
        #expect(desk.installedVersion == "1.0.0")
        desk.installer.discard(staged)
    }

    @Test func anAppThatMacOSRemovedMeanwhile() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let release = try await desk.release("1.0.1")
        let staged = try await desk.installer.stage(release.0, release.1)
        desk.installer.discard(staged)
        #expect(throws: InstallFailure.gone) { _ = try desk.installer.swap(staged) }
        #expect(desk.installedVersion == "1.0.0")
    }

    /// Nothing is left of a release that was refused
    @Test func aRefusedReleaseIsRemoved() async throws {
        let desk = try Desk()
        defer { desk.fixture.remove() }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: desk.installed, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let parent = folder.deletingLastPathComponent()
        func images() -> [String] {
            (FileManager.default.enumerator(at: parent, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).map(\.path).filter { $0.contains("v7.7.7") }
        }
        #expect(await desk.failure(try await desk.release("7.7.7", identifier: "com.example.other")) != nil)
        #expect(images() == [])
    }
}
