import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

struct DiskImageTest {
    /// Like the identity of a certificate: the app and the image that are signed with its identifier satisfy it
    private static let requirement = "identifier \"\(stableAeroSpaceAppId)\""

    private func makeImage(_ fixture: Fixture, requirement: String?) async throws -> (app: URL, image: URL) {
        let app = try fixture.app("app", identifier: stableAeroSpaceAppId, requirement: requirement)
        let image = try await makeDiskImage(of: app, version: try #require(ReleaseVersion("1.2.3")), "-", .asCodesignDoes, into: fixture.folder)
        return (app, image)
    }

    @Test func theImageHasTheAppAndSatisfiesItsRequirement() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, image) = try await makeImage(fixture, requirement: Self.requirement)
        #expect(image.lastPathComponent == "MarSpace-v1.2.3-macos15.0.dmg")
        let identity = try CodeIdentity(of: app)
        try identity.verify(image)
        try await withApp(in: image) { try identity.verify($0) }
    }

    @Test func refusesAnImageThatTheRequirementDoesNotAccept() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await #expect(throws: ReleaseError.self) { _ = try await makeImage(fixture, requirement: nil) }
    }

    @Test func theAppInTheZipOfTheFirstReleases() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try fixture.app("MarSpace-v0.0.7", identifier: stableAeroSpaceAppId, requirement: Self.requirement)
        let zip = fixture.folder.appending(path: "MarSpace-v0.0.7.zip")
        try run(["ditto", "-c", "-k", "--keepParent", app.deletingLastPathComponent().path, zip.path])
        let identity = try CodeIdentity(of: app)
        try await withApp(in: zip) { try identity.verify($0) }
    }
}
