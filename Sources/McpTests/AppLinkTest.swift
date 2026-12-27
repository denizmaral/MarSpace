@testable import Common
import Foundation
@testable import Mcp
import Testing

/// What an agent hears when MarSpace can't be asked. The switches of `AppFailure` have no default: a new case has to get a text, and a line here
struct AppLinkTest {
    private static let notReady = "\(aeroSpaceAppName) isn't ready. It may be starting, or waiting for the user to allow it to control windows"
    private static let notConnected = "The connection to \(aeroSpaceAppName) failed. If it fails again, tell the user the reason"
    private static let needsTheUser = "Only the user can solve this. "
    private static let refusal = "/tmp/m.sock belongs to another user of this Mac (502): it isn't the socket of your MarSpace. Nothing was sent to it"

    @Test(arguments: [
        (.system(POSIXError(.ENOENT)), false, "\(aeroSpaceAppName) isn't running. Ask the user to open it", "notRunning errno=2"),
        (.system(POSIXError(.ECONNREFUSED)), true, notReady, "notReady errno=61"),
        (.system(POSIXError(.EACCES)), true, notConnected, "notConnected errno=13"), (.system(POSIXError(.EACCES)), false, notConnected, "notConnected errno=13"),
        (.refused(refusal), true, needsTheUser + refusal, "refusedToConnect"), (.refused(refusal), false, needsTheUser + refusal, "refusedToConnect"),
    ] as [(ServerConnection.OpenError, Bool, String, String)])
    func testNoConnection(error: ServerConnection.OpenError, isAppRunning: Bool, text: String, reason: String) {
        let failure = AppFailure(error, isAppRunning: isAppRunning)
        if case .system(let system) = error { #expect(failure.text == "\(text) (\(system.localizedDescription))") } else { #expect(failure.text == text) }
        #expect(failure.reason == reason)
    }

    @Test(arguments: [(.notSent(POSIXError(.EPIPE)), .EPIPE, "notSent errno=32"), (.notReceived(POSIXError(.ECONNRESET)), .ECONNRESET, "notReceived errno=54")]
        as [(ServerConnection.RequestError, POSIXErrorCode, String)])
    func testNoAnswer(error: ServerConnection.RequestError, code: POSIXErrorCode, reason: String) {
        let text = "\(aeroSpaceAppName) didn't answer. It may have quit meanwhile (\(POSIXError(code).localizedDescription))"
        #expect(AppFailure(error) == AppFailure(text, reason: reason))
    }

    /// `marspace mcp` runs for days, also while MarSpace is updated. The reason in the log has nothing of the answer, which can have titles
    @Test func testAnAnswerOfALaterVersion() throws {
        let later = try #require(String(data: JSONEncoder().encode(ServerAnswer(exitCode: 0, stdout: "a title", serverVersionAndHash: "", agent: .done)), encoding: .utf8))
            .replacing(#""agent":"done""#, with: #""agent":"asksTheUser""#)
        #expect(later.contains("asksTheUser"))
        let error = try #require(ServerConnection.answer(in: Data(later.utf8)).failureOrNil)
        let failure = AppFailure(error)
        #expect(failure.text.hasPrefix("\(Self.needsTheUser)This marspace is older than the \(aeroSpaceAppName) that runs."))
        #expect(failure.text.contains("that program has to be restarted"))
        #expect(failure.reason == "notAnAnswer bytes=\(later.utf8.count)")
    }
}
