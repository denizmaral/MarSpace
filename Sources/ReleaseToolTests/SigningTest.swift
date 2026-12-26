import AppUpdate
import Common
import Foundation
@testable import ReleaseTool
import Testing

struct SigningTest {
    /// Scripts and the links of the users call it, wherever the app is. The signature takes the link
    @Test func theToolHasItsFormerNameToo() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try fixture.app("app", identifier: stableAeroSpaceAppId)
        try run(["codesign", "--verify", "--deep", "--strict", app.path])
        let moved = fixture.folder.appending(path: "Another place.app")
        try FileManager.default.moveItem(at: app, to: moved)
        let tool = moved.appending(path: cliPathInBundle).resolvingSymlinksInPath()
        #expect(moved.appending(path: "Contents/Helpers/aerospace").resolvingSymlinksInPath() == tool)
        try run([moved.appending(path: "Contents/Helpers/aerospace").path])
    }

    private static let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardizedFileURL

    /// What `codesign` says about the signature, on both of its outputs
    private func describe(_ url: URL, _ options: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/codesign")
        process.arguments = ["--display"] + options + [url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Ad hoc, the only identity that a test has
    private func signed(_ fixture: Fixture, _ signing: Signing) throws -> URL {
        let app = try fixture.app("app", identifier: stableAeroSpaceAppId)
        // As Xcode signs it for development
        let entitlements = fixture.folder.appending(path: "development.entitlements")
        try PropertyListSerialization.data(fromPropertyList: ["com.apple.security.get-task-allow": true], format: .xml, options: 0)
            .write(to: entitlements)
        try codesign(app, "-", .local, ["--entitlements", entitlements.path])
        try sign(app, "-", signing, entitlements: Self.repository.appending(path: "resources/AeroSpace.entitlements"))
        return app
    }

    @Test func aReleaseHasTheHardenedRuntime() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try signed(fixture, .release)
        for code in [app, app.appending(path: cliPathInBundle)] {
            #expect(try describe(code, ["--verbose=2"]).contains("(adhoc,runtime)"))
        }
    }

    @Test func aLocalBuildHasNot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(!(try describe(try signed(fixture, .local), ["--verbose=2"]).contains("runtime")))
    }

    @Test func theEntitlementsOfTheRepository() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try signed(fixture, .release)
        let entitlements = try describe(app, ["--entitlements", "-", "--xml"])
        #expect(entitlements.contains("com.apple.security.automation.apple-events"))
        #expect(!entitlements.contains("get-task-allow"))
        #expect(!(try describe(app.appending(path: cliPathInBundle), ["--entitlements", "-", "--xml"]).contains("<key>")))
    }

    @Test func anIdentityWithoutDeveloperIdCertificateIsRefused() async {
        await #expect(throws: ReleaseError.self) { try await requireDeveloperIDApplication("-") }
        #expect(throws: CodeIdentityError.self) {
            try CodeIdentity.developerIDApplication().verify(URL(filePath: "/usr/bin/true")) // Apple's own signature
        }
    }
}
