import Foundation

/// How long notarytool waits for Apple. A submission that takes longer is finished by Apple all the same: publish runs
/// again
let notarizationTimeout = "30m"

/// What `notarytool submit --output-format json` answers
private struct NotaryAnswer: Decodable {
    let id: String?
    let status: String?
}

/// Notarizes the disk image, staples the ticket to it, and only then creates the release
///
/// - Parameter create: the command that creates the release
func notarizeAndCreateRelease(
    _ image: URL,
    _ notaryProfile: String,
    _ create: [String],
    _ publication: Publication,
    _ run: CommandRunner,
) async throws {
    try await step("Notarization") { try notarize(image, notaryProfile, run) }
    try await step("The ticket") {
        for action in ["staple", "validate"] {
            let command = ["xcrun", "stapler", action, image.path]
            let status = try run(command).status
            if status != 0 { throw ReleaseError.commandFailed(command: command.joined(separator: " "), status: status) }
        }
    }
    switch publication {
        case .dryRun:
            say("Dry run, not published: \(create.joined(separator: " "))")
        case .create:
            try await step("The release on GitHub") {
                let status = try run(create).status
                if status != 0 { throw ReleaseError.commandFailed(command: create.joined(separator: " "), status: status) }
            }
    }
}

private func notarize(_ image: URL, _ profile: String, _ run: CommandRunner) throws {
    let credentials = ["--keychain-profile", profile]
    let result = try run(
        ["xcrun", "notarytool", "submit", image.path] + credentials
            + ["--wait", "--timeout", notarizationTimeout, "--output-format", "json"],
    )
    let answer = try? JSONDecoder().decode(NotaryAnswer.self, from: Data(result.output.utf8))
    if result.status == 0, answer?.status == "Accepted" { return }
    // Apple's log says what is wrong
    if let id = answer?.id {
        say(try run(["xcrun", "notarytool", "log", id] + credentials).output)
    }
    throw ReleaseError.notNotarized("notarytool ended with status \(result.status): \(result.output)")
}
