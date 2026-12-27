@testable import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

extension DiskImages {
    /// Ad hoc signed apps: the installed one requires what the certificate of a release is for the real one
    struct UpdateInstallerTest {
        private static let requirement = "identifier \"\(stableAeroSpaceAppId)\""

        /// The app in an image
        private struct Content: Hashable {
            var version = "1.0.1"
            var identifier = stableAeroSpaceAppId
            var minimumMacOS = "15.0"

            /// - Parameter signedAs: the image, not the app. nil: like the app
            func image(signedAs other: String? = nil) async throws -> Data {
                let fixture = try Fixture()
                defer { fixture.remove() }
                let app = try fixture.app("app", identifier: identifier, version: version, minimumMacOS: minimumMacOS, requirement: UpdateInstallerTest.requirement)
                let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion(version)), "-", .local, into: fixture.folder)
                if let other { try codesign(image, "-", .local, ["--force", "--identifier", other]) }
                return try Data(contentsOf: image)
            }
        }

        /// macOS takes seconds to make one, and most tests need the same
        private actor Images {
            static let shared = Images()
            private var made: [Content: Data] = [:]

            func image(of content: Content) async throws -> Data {
                if let image = made[content] { return image }
                let image = try await content.image()
                made[content] = image
                return image
            }
        }

        private struct Desk {
            let fixture: Fixture
            let installed: URL
            /// nil: where macOS wants it
            let stagingArea: URL?
            var installer: UpdateInstaller { UpdateInstaller(installed: installed, runningMacOS: MacOSVersion("26.0")!, stagingArea: stagingArea) }

            init(hasStagingArea: Bool = false) throws {
                fixture = try Fixture()
                stagingArea = hasStagingArea ? fixture.folder.appending(path: "staging") : nil
                installed = try fixture.app("installed", identifier: stableAeroSpaceAppId, version: "1.0.0", requirement: UpdateInstallerTest.requirement)
            }

            /// A release with an app in a disk image that is signed like the app
            func release(_ version: String, app appVersion: String? = nil, identifier: String = stableAeroSpaceAppId, minimumMacOS: String = "15.0") async throws -> (Release, URLSessionConfiguration) {
                let content = Content(version: appVersion ?? version, identifier: identifier, minimumMacOS: minimumMacOS)
                return try served(version, .init(parts: [try await Images.shared.image(of: content)]))
            }

            func served(_ version: String, _ answer: DownloadServer.Answer) throws -> (Release, URLSessionConfiguration) {
                let version = try #require(ReleaseVersion(version))
                return try DownloadServer.release(version, answer, name: ReleaseAsset.diskImageName(version, minimumMacOS: MacOSVersion("15.0")!))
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

        /// With an app in it that would be accepted: only the signature of the image is wrong
        @Test func anImageOfSomebodyElse() async throws {
            let desk = try Desk()
            defer { desk.fixture.remove() }
            let image = try await Content().image(signedAs: "com.example.other")
            let release = try desk.served("1.0.1", .init(parts: [image]))
            guard case .wrongSigner(let reason) = await desk.failure(release) else {
                Issue.record("accepted")
                return
            }
            #expect(reason.contains(".dmg"))
        }

        /// This can't be mounted: that it's refused for its signature, and not for that, shows what is done first
        @Test func anImageIsCheckedBeforeItIsMounted() async throws {
            let desk = try Desk()
            defer { desk.fixture.remove() }
            let release = try desk.served("1.0.1", .init(parts: [Data("no image".utf8)]))
            guard case .wrongSigner = await desk.failure(release) else {
                Issue.record("mounted before it was checked")
                return
            }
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
            let release = try desk.served("1.0.1", .init(status: 500, parts: []))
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

        /// Nothing is left of a release that was refused, for its image, for the app in it, or on the way here. One that was accepted waits there
        @Test func aRefusedReleaseIsRemoved() async throws {
            let desk = try Desk(hasStagingArea: true)
            defer { desk.fixture.remove() }
            let area = try #require(desk.stagingArea)
            func left() -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: area.path) }
            #expect(await desk.failure(try desk.served("1.0.1", .init(status: 500, parts: []))) != nil)
            #expect(left() == [])
            #expect(await desk.failure(try desk.served("1.0.1", .init(parts: [Data("no image".utf8)]))) != nil)
            #expect(left() == [])
            #expect(await desk.failure(try await desk.release("1.0.1", identifier: "com.example.other")) != nil)
            #expect(left() == [])
            #expect(await desk.failure(try await desk.release("1.0.1")) == nil)
            #expect(left()?.count == 1)
        }

        /// macOS was busy with it when that update was done, and has its file no more
        @Test func theImageOfAnEarlierUpdateIsGivenBackWithTheNextOne() async throws {
            let desk = try Desk()
            defer { desk.fixture.remove() }
            let earlier = try await desk.release("1.0.1")
            let image = try await desk.installer.download(earlier.0.asset, into: desk.fixture.folder, earlier.1) { _ in }
            #expect(image.lastPathComponent == "com.denizmaral.MarSpace.update.dmg") // Frozen: an older version gave it to its image
            try await DiskImages.leaveAttached(image, in: desk.fixture).close()
            try FileManager.default.removeItem(at: image)
            #expect(try DiskImages.isAttached(image))

            let next = try await desk.release("1.0.1")
            _ = try await desk.installer.stage(next.0, next.1)
            #expect(try !DiskImages.isAttached(image))
        }
    }
}
