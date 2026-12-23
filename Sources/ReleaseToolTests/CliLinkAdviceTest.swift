import Common
import Foundation
import Testing

struct CliLinkAdviceTest {
    @Test func aCopyIsToldToBecomeALink() {
        let message = withCliLinkAdvice("Versions don't match", executable: URL(filePath: "/Users/somebody/bin/aerospace"))
        #expect(message.hasPrefix("Versions don't match\n"))
        #expect(message.contains("ln -sf '/Applications/MarSpace.app/Contents/Helpers/aerospace' '/Users/somebody/bin/aerospace'"))
    }

    @Test func theCliOfTheAppAlsoThroughALink() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("", "MarSpace.app/\(cliPathInBundle)")
        let cli = fixture.folder.appending(path: "MarSpace.app/\(cliPathInBundle)")
        let link = fixture.folder.appending(path: cliName)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: cli)
        #expect(withCliLinkAdvice("message", executable: cli) == "message")
        #expect(withCliLinkAdvice("message", executable: link) == "message")
    }

    @Test func notForAnotherBinary() {
        #expect(withCliLinkAdvice("message", executable: URL(filePath: "/Applications/MarSpace.app/Contents/MacOS/MarSpace")) == "message")
        #expect(withCliLinkAdvice("message", executable: nil) == "message")
    }
}
