import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

struct ReleaseCheckTest {
    private static let state = PublishState(head: "abc", originMain: "abc", version: "0.0.8", latest: ReleaseVersion("0.0.7")!, remoteTags: ["v0.0.7"])

    private func refusal(_ change: (inout PublishState) -> Void) -> String {
        var state = Self.state
        change(&state)
        do {
            _ = try versionToPublish(state)
            return ""
        } catch {
            return error.description
        }
    }

    @Test func aNewVersionOfOriginMain() throws {
        #expect(try versionToPublish(Self.state) == ReleaseVersion("0.0.8"))
    }

    @Test func refusesAnotherCommit() {
        #expect(refusal { $0.head = "def" }.contains("isn't origin/main"))
    }

    @Test(arguments: ["0.0.7", "0.0.6"])
    func refusesAVersionThatIsNotNewer(_ version: String) {
        #expect(refusal { $0.version = version }.contains("isn't newer"))
    }

    @Test func refusesAVersionOfNoRelease() {
        #expect(refusal { $0.version = "0.0.0-SNAPSHOT" }.contains("isn't X.Y.Z"))
    }

    @Test func refusesATagThatExists() {
        let tags = tagNames("abc\trefs/tags/v0.0.7\ndef\trefs/tags/v0.0.8\n123\trefs/tags/trial/v0.0.9")
        #expect(tags == ["v0.0.7", "v0.0.8", "trial/v0.0.9"])
        #expect(refusal { $0.remoteTags = tags }.contains("exists already"))
    }

    @Test func onlyAPrereleaseIsHiddenFromTheInstalledApps() throws {
        func command(_ publication: Publication) throws -> [String] {
            createCommand(try versionToPublish(Self.state), commit: "abc", notes: URL(filePath: "/notes.md"), URL(filePath: "/image.dmg"), publication)
        }
        #expect(try command(.create).starts(with: ["gh", "release", "create", "v0.0.8"]))
        #expect(!(try command(.create).contains("--prerelease")))
        #expect(try command(.prerelease) == command(.create) + ["--prerelease"])
    }

    private func apps(update: String) throws -> (Fixture, previous: URL, app: URL) {
        let fixture = try Fixture()
        let previous = try fixture.app("previous", identifier: "test.app", requirement: "identifier \"test.app\"")
        return (fixture, previous, try fixture.app("app", identifier: update))
    }

    @Test func theLatestReleaseAcceptsTheBuild() throws {
        let (fixture, previous, app) = try apps(update: "test.app")
        defer { fixture.remove() }
        try checkSigningIdentity(of: app, updating: previous, .refuse)
    }

    /// 0.0.8 and the releases before it: the runtime is no part of what an app requires of its updates
    @Test func aReleaseWithoutTheHardenedRuntimeAcceptsTheBuild() throws {
        let (fixture, previous, app) = try apps(update: "test.app")
        defer { fixture.remove() }
        try run(["codesign", "--force", "--sign", "-", "--identifier", "test.app", "--requirements", "=designated => identifier \"test.app\"", previous.path])
        try checkSigningIdentity(of: app, updating: previous, .refuse)
    }

    @Test func refusesABuildThatTheLatestReleaseDoesNotAccept() throws {
        let (fixture, previous, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        #expect(throws: ReleaseError.self) { try checkSigningIdentity(of: app, updating: previous, .refuse) }
    }

    @Test func theOverrideRefusesADamagedBuild() throws {
        let (fixture, previous, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        try "changed".write(to: app.appending(path: "Contents/Resources/file"), atomically: true, encoding: .utf8)
        #expect(throws: CodeIdentityError.self) { try checkSigningIdentity(of: app, updating: previous, .accept) }
    }

    @Test func theOverrideRefusesAPreviousAppThatCantBeRead() throws {
        let (fixture, _, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        #expect(throws: CodeIdentityError.self) {
            try checkSigningIdentity(of: app, updating: fixture.folder.appending(path: "missing"), .accept)
        }
    }

    @Test func theOverrideAcceptsIt() throws {
        let (fixture, previous, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        try checkSigningIdentity(of: app, updating: previous, .accept)
    }
}
