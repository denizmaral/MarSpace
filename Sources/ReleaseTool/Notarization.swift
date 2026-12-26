import AppUpdate
import Foundation

/// What `notarytool submit --output-format json` answers
private struct NotaryAnswer: Decodable {
    let id: String?
    let status: String?
}

/// Has the disk image notarized and staples the ticket to it (if it's notarized), checks the file that results, and only then creates the release
///
/// - Parameter identity: what the installed MarSpace checks the image against
/// - Parameter create: the command that creates the release
func createRelease(
    of image: URL,
    _ identity: CodeIdentity,
    _ notarization: Notarization,
    _ create: [String],
    _ publication: Publication,
    _ run: CommandRunner,
) async throws {
    if case .byApple(let profile) = notarization {
        try await step("Notarization") { try notarize(image, profile, run) }
        try await step("The ticket") {
            for action in ["staple", "validate"] {
                let command = ["xcrun", "stapler", action, image.path]
                let status = try run(command).status
                if status != 0 { throw ReleaseError.commandFailed(command: command.joined(separator: " "), status: status) }
            }
        }
    }
    // The file as it's uploaded: stapling has written into it
    do {
        try identity.verify(image)
    } catch {
        throw ReleaseError.invalidBuild("the app's requirement doesn't accept its disk image. \(error)")
    }
    switch publication {
        case .dryRun:
            say("Dry run, not published: \(create.joined(separator: " "))")
        case .create, .prerelease:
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
            + ["--wait", "--output-format", "json"],
    )
    let answer = try? JSONDecoder().decode(NotaryAnswer.self, from: Data(result.output.utf8))
    if result.status == 0, answer?.status == "Accepted" { return }
    // Apple's log says what is wrong
    if let id = answer?.id {
        say(try run(["xcrun", "notarytool", "log", id] + credentials).output)
    }
    throw ReleaseError.notNotarized("notarytool ended with status \(result.status): \(result.output)")
}
