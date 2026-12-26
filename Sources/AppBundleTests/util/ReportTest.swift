@testable import Common
import Foundation
import Testing

/// What MarSpace writes when it has to end because of an error
struct ReportTest {
    @Test func testItIsWritten() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try #require(writeReport("what happened", "report.txt", in: folder))
        #expect(try String(contentsOf: file, encoding: .utf8) == "what happened\n")
    }

    /// Another user can have made the folder before, when it was in /tmp. Then MarSpace ended because of the report, and again because of the next one,
    /// before the windows were back on the screen
    @Test func testOneThatCantBeWrittenEndsNothing() throws {
        let noFolder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: noFolder)
        defer { try? FileManager.default.removeItem(at: noFolder) }
        #expect(writeReport("what happened", "report.txt", in: noFolder) == nil)
    }

    @Test func testItIsInTheHomeOfTheUser() {
        #expect(cachesFolder.path.hasPrefix(URL.homeDirectory.path + "/"))
    }
}
