@testable import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

/// The tests that make and mount disk images, one after the other: macOS has one queue for the disks of all programs, and each of them can refuse to let go of a
/// new one while it looks at it (the service of Xcode's simulators does). Ten at once made some fail on a busy Mac
@Suite(.serialized) enum DiskImages {
    /// macOS doesn't get the image back: a program reads its device
    /// - Returns: the program. The image can be given back once it's closed
    static func leaveAttached(_ image: URL, in fixture: Fixture) async throws -> FileHandle {
        try await DiskImage.withMounted(image, at: try fixture.newFolder()) { volume in
            struct Info: Decodable { let DeviceIdentifier: String }
            let info = try PropertyListDecoder().decode(Info.self, from: Data(try output(["diskutil", "info", "-plist", volume.path]).utf8))
            return try FileHandle(forReadingFrom: URL(filePath: "/dev/r\(info.DeviceIdentifier)"))
        }
    }

    static func isAttached(_ image: URL) -> Bool { DiskImage.attachedImages().contains { $0.path == image.path } }
}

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
            let folder = try fixture.newFolder()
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
            #expect(!DiskImages.isAttached(image))
        }

        /// Another program unmounted it, or macOS did only the half of it
        @Test func anImageThatIsNotMountedAnymoreIsDetachedToo() async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .local, into: fixture.folder)
            let folder = try fixture.newFolder()
            try await DiskImage.withMounted(image, at: folder) { _ = try output(["diskutil", "unmount", "force", $0.path]) }
            #expect(!DiskImages.isAttached(image))
        }

        /// A program that has the device open keeps the image, whatever is tried. What the body did counts all the same, and who mounts the next image with this
        /// name gives it back, once its file is gone: until then it may be in use
        @Test func anImageThatMacOSIsBusyWithIsGivenBackLater() async throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
            let made = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .local, into: fixture.folder)
            let name = "\(UUID().uuidString).dmg" // Another run of the tests has images too
            let (image, next) = (try fixture.newFolder().appending(path: name), try fixture.newFolder().appending(path: name))
            for copy in [image, next] { try FileManager.default.copyItem(at: made, to: copy) }
            try await DiskImages.leaveAttached(image, in: fixture).close()
            #expect(DiskImages.isAttached(image))

            try await DiskImage.withMounted(next, at: try fixture.newFolder()) { _ in }
            #expect(DiskImages.isAttached(image))
            try FileManager.default.removeItem(at: image)
            try await DiskImage.withMounted(next, at: try fixture.newFolder()) { _ in }
            #expect(!DiskImages.isAttached(image))
        }

        @Test func onlyWhatWasLeftUnderTheNameIsGivenBack() throws {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let name = "\(UUID().uuidString).dmg"
            try fixture.write("", name)
            func isLeftover(_ path: String, owner: uid_t = getuid()) -> Bool {
                DiskImage.AttachedImage(path: path, owner: owner, device: "/dev/disk7").isLeftover(named: name)
            }
            #expect(isLeftover("/gone/\(name)"))
            #expect(!isLeftover("/gone/another.dmg"))
            #expect(!isLeftover("/gone/\(name)", owner: getuid() + 1))
            #expect(!isLeftover(fixture.folder.appending(path: name).path)) // In use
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
