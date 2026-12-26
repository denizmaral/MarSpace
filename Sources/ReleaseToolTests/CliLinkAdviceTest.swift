import Common
import Foundation
@testable import ReleaseTool
import Testing

struct CliLinkAdviceTest {
    private static let message = "Versions don't match"

    /// An app in a folder that isn't /Applications, and a copy of the CLI somewhere
    private func fixture(appHasCli: Bool = true, nameOfTheCopy: String = cliName) throws -> (Fixture, app: URL, copy: URL) {
        let fixture = try Fixture()
        let app = fixture.folder.appending(path: "Another folder/\(appBundleName)")
        try fixture.write("", "Another folder/\(appBundleName)/Contents/Info.plist")
        if appHasCli {
            try fixture.write("", "Another folder/\(appBundleName)/\(cliPathInBundle)")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.appending(path: cliPathInBundle).path)
        }
        return (fixture, app, fixture.folder.appending(path: "somebody's bin/\(nameOfTheCopy)"))
    }

    @Test(arguments: ["marspace", "aerospace"]) func aCopyIsToldToBecomeALinkToTheRunningApp(name: String) throws {
        let (fixture, app, copy) = try fixture(nameOfTheCopy: name)
        defer { fixture.remove() }
        let message = withCliLinkAdvice(Self.message, executable: copy, app: app)
        #expect(message.hasPrefix(Self.message + "\n"))
        let cli = app.appending(path: cliPathInBundle).path
        let quotedCopy = copy.path.replacing("'", with: "'\\''")
        #expect(message.contains("If this \(name) is a copy"))
        #expect(message.contains("ln -sf '\(cli)' '\(quotedCopy)'"))
    }

    @Test func noAdviceForAnAppWithoutTheCli() throws {
        let (fixture, app, copy) = try fixture(appHasCli: false)
        defer { fixture.remove() }
        #expect(withCliLinkAdvice(Self.message, executable: copy, app: app) == Self.message)
    }

    @Test func noAdviceWithoutARunningApp() throws {
        let (fixture, _, copy) = try fixture()
        defer { fixture.remove() }
        #expect(withCliLinkAdvice(Self.message, executable: copy, app: nil) == Self.message)
    }

    @Test func theCliOfTheAppAlsoThroughALink() throws {
        let (fixture, app, link) = try fixture()
        defer { fixture.remove() }
        let cli = app.appending(path: cliPathInBundle)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: cli)
        #expect(withCliLinkAdvice(Self.message, executable: cli, app: app) == Self.message)
        #expect(withCliLinkAdvice(Self.message, executable: link, app: app) == Self.message)
        try linkFormerCliName(in: app)
        #expect(withCliLinkAdvice(Self.message, executable: app.appending(path: formerCliPathInBundle), app: app) == Self.message)
    }

    @Test func notForAnotherBinary() throws {
        let (fixture, app, _) = try fixture()
        defer { fixture.remove() }
        #expect(withCliLinkAdvice(Self.message, executable: app.appending(path: "Contents/MacOS/MarSpace"), app: app) == Self.message)
        #expect(withCliLinkAdvice(Self.message, executable: nil, app: app) == Self.message)
    }
}
