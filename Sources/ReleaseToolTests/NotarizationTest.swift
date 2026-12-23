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
        _ publication: Publication = .create,
    ) async -> (ran: [String], error: ReleaseError?) {
        var ran: [String] = []
        do {
            try await notarizeAndCreateRelease(URL(filePath: "/tmp/image.dmg"), "profile", ["gh", "release", "create"], publication) { command in
                let name = command.prefix(3).joined(separator: " ")
                ran.append(name)
                let isSubmit = name == "xcrun notarytool submit"
                return CommandResult(status: name == failing ? 1 : isSubmit ? exitStatus : 0, output: isSubmit ? answer : "the log")
            }
        } catch {
            return (ran, error as? ReleaseError)
        }
        return (ran, nil)
    }

    private static let submitAndStaple = ["xcrun notarytool submit", "xcrun stapler staple", "xcrun stapler validate"]

    @Test func anAcceptedImageIsStapledAndPublished() async {
        let (ran, error) = await publish(answer: Self.accepted)
        #expect(ran == Self.submitAndStaple + ["gh release create"])
        #expect(error == nil)
    }

    @Test func aDryRunPublishesNothing() async {
        let (ran, error) = await publish(answer: Self.accepted, .dryRun)
        #expect(ran == Self.submitAndStaple)
        #expect(error == nil)
    }

    @Test(arguments: ["Invalid", "Rejected", "In Progress"])
    func anotherStatusPrintsTheLogAndStops(_ status: String) async {
        let (ran, error) = await publish(answer: Self.accepted.replacing("Accepted", with: status))
        #expect(ran == ["xcrun notarytool submit", "xcrun notarytool log"])
        #expect(error != nil)
    }

    @Test func aFailureOfNotarytoolStops() async {
        let (ran, error) = await publish(answer: Self.accepted, exitStatus: 1)
        #expect(ran == ["xcrun notarytool submit", "xcrun notarytool log"])
        #expect(error != nil)
    }

    @Test(arguments: ["", "Error: no keychain item", "{}"])
    func anAnswerWithoutSubmission(_ answer: String) async {
        let (ran, error) = await publish(answer: answer)
        #expect(ran == ["xcrun notarytool submit"])
        #expect(error != nil)
    }

    @Test(arguments: ["xcrun stapler staple", "xcrun stapler validate"])
    func withoutTicketNothingIsPublished(_ failing: String) async {
        let (ran, error) = await publish(answer: Self.accepted, failing: failing)
        #expect(ran.last == failing)
        #expect(error != nil)
    }
}
