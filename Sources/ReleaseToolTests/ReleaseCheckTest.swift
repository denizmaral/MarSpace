import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

struct ReleaseCheckTest {
    private static let state = PublishState(head: "abc", originMain: "abc", version: "0.0.8", latest: ReleaseVersion("0.0.7")!, isTagTaken: false)

    @Test func aNewVersionOfOriginMain() {
        #expect(publishRefusal(Self.state) == nil)
    }

    @Test func refusesAnotherCommit() {
        var state = Self.state
        state.head = "def"
        #expect(publishRefusal(state)?.contains("isn't origin/main") == true)
    }

    @Test(arguments: ["0.0.7", "0.0.6"])
    func refusesAVersionThatIsNotNewer(_ version: String) {
        var state = Self.state
        state.version = version
        #expect(publishRefusal(state)?.contains("isn't newer") == true)
    }

    @Test func refusesAVersionOfNoRelease() {
        var state = Self.state
        state.version = "0.0.0-SNAPSHOT"
        #expect(publishRefusal(state)?.contains("isn't X.Y.Z") == true)
    }

    @Test func refusesATagThatExists() {
        var state = Self.state
        state.isTagTaken = true
        #expect(publishRefusal(state)?.contains("exists already") == true)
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

    @Test func refusesABuildThatTheLatestReleaseDoesNotAccept() throws {
        let (fixture, previous, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        #expect(throws: ReleaseError.self) { try checkSigningIdentity(of: app, updating: previous, .refuse) }
    }

    @Test func theOverrideAcceptsIt() throws {
        let (fixture, previous, app) = try apps(update: "test.other")
        defer { fixture.remove() }
        try checkSigningIdentity(of: app, updating: previous, .accept)
    }
}
