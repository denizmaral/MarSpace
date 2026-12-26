@testable import ReleaseTool
import Testing

struct ToolCommandTest {
    @Test func buildHasADefaultIdentity() throws {
        #expect(try ToolCommand(["build"]) == .build(BuildOptions(codesignIdentity: "aerospace-codesign-certificate", version: nil)))
        #expect(try ToolCommand(["build", "--codesign-identity", "id", "--build-version", "1.0.0"]) ==
            .build(BuildOptions(codesignIdentity: "id", version: "1.0.0")))
    }

    @Test func publish() throws {
        let publish = ["publish", "--notes", "notes.md", "--codesign-identity", "id", "--notary-profile", "profile"]
        #expect(try ToolCommand(publish) == .publish(PublishOptions(
            notes: "notes.md",
            codesignIdentity: "id",
            notarization: .byApple(profile: "profile"),
            publication: .create,
            signingIdentityChange: .refuse,
        )))
        let all = publish + ["--dry-run", "--accept-changed-signing-identity"]
        #expect(try ToolCommand(all) == .publish(PublishOptions(
            notes: "notes.md",
            codesignIdentity: "id",
            notarization: .byApple(profile: "profile"),
            publication: .dryRun,
            signingIdentityChange: .accept,
        )))
        #expect(try ToolCommand(["publish", "--notes", "notes.md", "--codesign-identity", "id", "--not-notarized", "--prerelease"]) == .publish(PublishOptions(
            notes: "notes.md",
            codesignIdentity: "id",
            notarization: .without,
            publication: .prerelease,
            signingIdentityChange: .refuse,
        )))
    }

    @Test(arguments: [
        [],
        ["release"],
        ["publish", "--notes", "notes.md", "--notary-profile", "profile"],
        ["publish", "--codesign-identity", "id", "--notary-profile", "profile"],
        ["publish", "--notes", "notes.md", "--codesign-identity", "id"],
        ["publish", "--notes", "--dry-run", "--codesign-identity", "id", "--notary-profile", "profile"],
        ["publish", "--notes", "notes.md", "--codesign-identity", "id", "--notary-profile", "profile", "--build-version", "1.0.0"],
        ["publish", "--notes", "notes.md", "--codesign-identity", "id", "--notary-profile", "profile", "--not-notarized"],
        ["publish", "--notes", "notes.md", "--codesign-identity", "id", "--not-notarized", "--dry-run", "--prerelease"],
        ["build", "--not-notarized"],
        ["build", "--dry-run"],
        ["build", "--codesign-identity"],
    ])
    func refused(_ arguments: [String]) {
        #expect(throws: ReleaseError.self) { try ToolCommand(arguments) }
    }
}
