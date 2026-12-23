import AppUpdate
import Common
import Foundation
import Testing

struct CodeIdentityTest {
    private static let requirement = "identifier \"test.app\""

    private func fixture() throws -> (Fixture, CodeIdentity, URL) {
        let fixture = try Fixture()
        let installed = try fixture.app("installed", identifier: "test.app", requirement: Self.requirement)
        let update = try fixture.app("update", identifier: "test.app", requirement: Self.requirement)
        return (fixture, try CodeIdentity(of: installed), update)
    }

    @Test func acceptsAnUpdateThatSatisfiesTheRequirement() throws {
        let (fixture, identity, update) = try fixture()
        defer { fixture.remove() }
        try identity.verify(update)
    }

    @Test func refusesAnotherIdentifier() throws {
        let (fixture, identity, _) = try fixture()
        defer { fixture.remove() }
        let other = try fixture.app("other", identifier: "test.other")
        #expect(throws: CodeIdentityError.self) { try identity.verify(other) }
    }

    @Test func refusesAChangedResource() throws {
        let (fixture, identity, update) = try fixture()
        defer { fixture.remove() }
        try "changed".write(to: update.appending(path: "Contents/Resources/file"), atomically: true, encoding: .utf8)
        #expect(throws: CodeIdentityError.self) { try identity.verify(update) }
    }

    @Test func refusesAChangedCli() throws {
        let (fixture, identity, update) = try fixture()
        defer { fixture.remove() }
        let cli = try FileHandle(forWritingTo: update.appending(path: cliPathInBundle))
        try cli.seekToEnd()
        try cli.write(contentsOf: Data("changed".utf8))
        try cli.close()
        #expect(throws: CodeIdentityError.self) { try identity.verify(update) }
    }

    @Test func refusesWhatIsNotSigned() throws {
        let (fixture, identity, _) = try fixture()
        defer { fixture.remove() }
        try fixture.write("not code", "unsigned/file")
        #expect(throws: CodeIdentityError.self) { try identity.verify(fixture.folder.appending(path: "unsigned/file")) }
        #expect(throws: CodeIdentityError.self) { try CodeIdentity(of: fixture.folder.appending(path: "unsigned/file")) }
    }
}
