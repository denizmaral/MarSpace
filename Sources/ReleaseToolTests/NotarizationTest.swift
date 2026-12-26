import AppUpdate
import Foundation
@testable import ReleaseTool
import Testing

/// The answers are written after the format of notarytool, none was recorded: there's no Developer ID certificate yet
struct NotarizationTest {
    private static let accepted = """
        {"id": "00000000-0000-0000-0000-000000000000", "status": "Accepted", "message": "Processing complete"}
        """

    /// The first words of the commands, as they ran
    private func publish(
        answer: String,
        exitStatus: Int32 = 0,
        failing: String? = nil,
        notarization: Notarization = .byApple(profile: "profile"),
        imageIdentifier: String = "test.app",
        _ publication: Publication = .create,
        stapling: (URL) throws -> Void = { _ in },
    ) async throws -> (ran: [String], error: ReleaseError?) {
        let fixture = try Fixture()
        defer { fixture.remove() }
        // The image satisfies the requirement of the app, both signed ad hoc
        let app = try fixture.app("app", identifier: "test.app", requirement: "identifier \"test.app\"")
        let image = fixture.folder.appending(path: "image.dmg")
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: image)
        try codesign(image, "-", .local, ["--identifier", imageIdentifier])
        let identity = try CodeIdentity(of: app)
        var ran: [String] = []
        do {
            try await createRelease(of: image, identity, notarization, ["gh", "release", "create"], publication) { command in
                let name = command.prefix(3).joined(separator: " ")
                ran.append(name)
                if name == "xcrun stapler staple" { try stapling(image) }
                let isSubmit = name == "xcrun notarytool submit"
                return CommandResult(status: name == failing ? 1 : isSubmit ? exitStatus : 0, output: isSubmit ? answer : "the log")
            }
        } catch {
            return (ran, error as? ReleaseError)
        }
        return (ran, nil)
    }

    private static let submitAndStaple = ["xcrun notarytool submit", "xcrun stapler staple", "xcrun stapler validate"]

    @Test func anAcceptedImageIsStapledAndPublished() async throws {
        let (ran, error) = try await publish(answer: Self.accepted)
        #expect(ran == Self.submitAndStaple + ["gh release create"])
        #expect(error == nil)
    }

    @Test func anImageThatFailsTheCheckAfterStaplingIsNotPublished() async throws {
        let (ran, error) = try await publish(answer: Self.accepted) { image in
            try codesign(image, "-", .local, ["--identifier", "test.other"])
        }
        #expect(ran == Self.submitAndStaple)
        #expect(error?.description.contains("doesn't accept its disk image") == true)
    }

    @Test func aDryRunPublishesNothing() async throws {
        let (ran, error) = try await publish(answer: Self.accepted, .dryRun)
        #expect(ran == Self.submitAndStaple)
        #expect(error == nil)
    }

    @Test func withoutNotarizationAppleIsNotAsked() async throws {
        let (ran, error) = try await publish(answer: "", notarization: .without)
        #expect(ran == ["gh release create"])
        #expect(error == nil)
    }

    @Test func withoutNotarizationTheImageIsCheckedAllTheSame() async throws {
        let (ran, error) = try await publish(answer: "", notarization: .without, imageIdentifier: "test.other")
        #expect(ran == [])
        #expect(error?.description.contains("doesn't accept its disk image") == true)
    }

    @Test func aPrereleaseIsCreated() async throws {
        let (ran, error) = try await publish(answer: "", notarization: .without, .prerelease)
        #expect(ran == ["gh release create"])
        #expect(error == nil)
    }

    @Test func aDryRunWithoutNotarizationPublishesNothing() async throws {
        let (ran, error) = try await publish(answer: "", notarization: .without, .dryRun)
        #expect(ran == [])
        #expect(error == nil)
    }

    /// Only the hardened runtime and the timestamp, which notarization asks for, go with it
    @Test func whatNotarizationAsksOfTheIdentity() async throws {
        #expect(Notarization.byApple(profile: "profile").signing == .release)
        await #expect(throws: ReleaseError.self) { try await requireIdentity("-", for: .byApple(profile: "profile")) }
        #expect(Notarization.without.signing == .local)
        try await requireIdentity("-", for: .without)
    }

    @Test(arguments: ["Invalid", "Rejected", "In Progress"])
    func anotherStatusPrintsTheLogAndStops(_ status: String) async throws {
        let (ran, error) = try await publish(answer: Self.accepted.replacing("Accepted", with: status))
        #expect(ran == ["xcrun notarytool submit", "xcrun notarytool log"])
        #expect(error != nil)
    }

    @Test func aFailureOfNotarytoolStops() async throws {
        let (ran, error) = try await publish(answer: Self.accepted, exitStatus: 1)
        #expect(ran == ["xcrun notarytool submit", "xcrun notarytool log"])
        #expect(error != nil)
    }

    @Test(arguments: ["", "Error: no keychain item", "{}"])
    func anAnswerWithoutSubmission(_ answer: String) async throws {
        let (ran, error) = try await publish(answer: answer)
        #expect(ran == ["xcrun notarytool submit"])
        #expect(error != nil)
    }

    @Test(arguments: ["xcrun stapler staple", "xcrun stapler validate"])
    func withoutTicketNothingIsPublished(_ failing: String) async throws {
        let (ran, error) = try await publish(answer: Self.accepted, failing: failing)
        #expect(ran.last == failing)
        #expect(error != nil)
    }
}
