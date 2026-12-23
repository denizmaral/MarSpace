import Foundation

/// Where MarSpace is released
public let marSpaceRepository = "denizmaral/MarSpace"
/// The name of the released app bundle
public let appBundleName = "MarSpace.app"
/// Where the `aerospace` tool is in the app bundle. The release tool puts it there
public let cliPathInBundle = "Contents/Helpers/\(cliName)"
public let cliName = "aerospace"

/// The message with the advice to replace a copy of the CLI by a link to the one in the app, which is updated with the app
///
/// - Parameter executable: the running binary. No advice for another binary than the CLI, and none for the CLI of the
///   app, run directly or through a link
public func withCliLinkAdvice(_ message: String, executable: URL?) -> String {
    guard let executable, executable.lastPathComponent == cliName,
          !executable.resolvingSymlinksInPath().path.hasSuffix("/" + cliPathInBundle)
    else { return message }
    return """
        \(message)
          - If this \(cliName) is a copy, replace it by a link to the one in the app, which is updated with the app:
            ln -sf '/Applications/\(appBundleName)/\(cliPathInBundle)' '\(executable.path)'
        """
}
