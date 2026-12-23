@testable import ReleaseTool
import Testing

struct ToolCommandTest {
    @Test func buildHasADefaultIdentity() throws {
        #expect(try ToolCommand(["build"]) == .build(BuildOptions(codesignIdentity: "aerospace-codesign-certificate", version: nil)))
        #expect(try ToolCommand(["build", "--codesign-identity", "id", "--build-version", "1.0.0"]) ==
            .build(BuildOptions(codesignIdentity: "id", version: "1.0.0")))
    }

    @Test func publish() throws {
        #expect(try ToolCommand(["publish", "--notes", "notes.md", "--codesign-identity", "id"]) == .publish(PublishOptions(
            notes: "notes.md",
            codesignIdentity: "id",
            isDryRun: false,
            signingIdentityChange: .refuse,
        )))
        let all = ["publish", "--dry-run", "--notes", "notes.md", "--codesign-identity", "id", "--accept-changed-signing-identity"]
        #expect(try ToolCommand(all) == .publish(PublishOptions(notes: "notes.md", codesignIdentity: "id", isDryRun: true, signingIdentityChange: .accept)))
    }

    @Test(arguments: [
        [],
        ["release"],
        ["publish", "--notes", "notes.md"],
        ["publish", "--codesign-identity", "id"],
        ["publish", "--notes", "--dry-run", "--codesign-identity", "id"],
        ["publish", "--notes", "notes.md", "--codesign-identity", "id", "--build-version", "1.0.0"],
        ["build", "--dry-run"],
        ["build", "--codesign-identity"],
    ])
    func refused(_ arguments: [String]) {
        #expect(throws: ReleaseError.self) { try ToolCommand(arguments) }
    }
}
