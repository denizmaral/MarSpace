import Common
import Foundation
@testable import ReleaseTool
import Testing

struct BuildTest {
    @Test func theVersionOfTheApp() throws {
        let projectYml = """
            settings:
              base:
                MARKETING_VERSION: 0.0.7
                CURRENT_PROJECT_VERSION: 7
            """
        #expect(try marketingVersion(projectYml: projectYml) == "0.0.7")
        #expect(throws: ReleaseError.self) { try marketingVersion(projectYml: "settings:") }
    }

    @Test func theRpathsOfTheBuildingMac() {
        let output = """
            /usr/lib/swift
            @loader_path
            /Users/somebody/toolchain/lib
            /Users/somebody/toolchain/lib
            """
        #expect(nonPortableRpaths(output) == ["/Users/somebody/toolchain/lib"])
    }

    @Test func theLibrariesWithoutThoseOfSwift() {
        let output = """
            \t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit (compatibility version 45.0.0, current version 1.0.0)
            \t/usr/lib/swift/libswiftCore.dylib (compatibility version 1.0.0, current version 1.0.0)
            \t@rpath/libswiftCompatibilitySpan.dylib (compatibility version 1.0.0, current version 1.0.0, weak)
            """
        #expect(linkedLibraries(output) == ["/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", "@rpath/libswiftCompatibilitySpan.dylib"])
    }

    @Test func aBundleWithoutTheCliOrWithAnotherFileIsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("", "MarSpace.app/Contents/unexpected")
        let error = #expect(throws: ReleaseError.self) { try validateLayout(fixture.folder.appending(path: "MarSpace.app")) }
        let message = error.map(\.description) ?? ""
        #expect(message.contains("missing: \(cliPathInBundle)"))
        #expect(message.contains("missing: \(formerCliPathInBundle)"))
        #expect(message.contains("unexpected: Contents/unexpected"))
    }
}
