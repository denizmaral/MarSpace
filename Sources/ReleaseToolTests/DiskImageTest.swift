@testable import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

/// The tests that make and mount disk images, one after the other: macOS has one queue for the disks of all programs, and each of them can refuse to let go of a
/// new one while it looks at it (the service of Xcode's simulators does). Ten at once made some fail on a busy Mac
@Suite(.serialized) enum DiskImages {}

extension DiskImages {
    struct DiskImageTest {
        /// Like the identity of a certificate: the app and the image that are signed with its identifier satisfy it
        private static let requirement = "identifier \"\(stableAeroSpaceAppId)\""

        @Test func theImageHasTheAppAndSatisfiesItsRequirement() async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .local, into: fixture.folder)
            #expect(image.lastPathComponent == "MarSpace-v1.2.3-macos15.0.dmg")
            let identity = try CodeIdentity(of: app)
            try identity.verify(image)
            try await withApp(in: image, .diskImage(minimumMacOS: try #require(MacOSVersion("15.0")))) { try identity.verify($0) }
        }

        /// Something reads the volume when the body is done, or the body fails: neither leaves a mounted image, or a folder that can't be removed
        @Test(arguments: [false, true]) func anImageThatIsReadIsUnmountedToo(bodyFails: Bool) async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .local, into: fixture.folder)
            let folder = fixture.folder.appending(path: "mounted")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            var reader: FileHandle?
            defer { try? reader?.close() }
            do {
                try await DiskImage.withMounted(image, at: folder) {
                    reader = try FileHandle(forReadingFrom: $0.appending(path: "\(appBundleName)/Contents/Info.plist"))
                    if bodyFails { throw CocoaError(.fileWriteOutOfSpace) }
                }
                #expect(!bodyFails)
            } catch {
                #expect(bodyFails && (error as? CocoaError)?.code == .fileWriteOutOfSpace, "\(error)")
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
            #expect(try !output(["hdiutil", "info"]).contains(image.path))
        }

        /// Another program unmounted it, or macOS did only the half of it
        @Test func anImageThatIsNotMountedAnymoreIsDetachedToo() async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .local, into: fixture.folder)
            let folder = fixture.folder.appending(path: "mounted")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try await DiskImage.withMounted(image, at: folder) { _ = try output(["diskutil", "unmount", "force", $0.path]) }
            #expect(try !output(["hdiutil", "info"]).contains(image.path))
        }

        @Test func theAppInTheZipOfTheFirstReleases() async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("MarSpace-v0.0.7", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let zip = fixture.folder.appending(path: "MarSpace-v0.0.7.zip")
            try run(["ditto", "-c", "-k", "--keepParent", app.deletingLastPathComponent().path, zip.path])
            let identity = try CodeIdentity(of: app)
            try await withApp(in: zip, .legacyZip) { try identity.verify($0) }
        }
    }
}
