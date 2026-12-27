import AppKit

/// Where MarSpace is released
public let marSpaceRepository = "denizmaral/MarSpace"
/// The name of the released app bundle
public let appBundleName = "MarSpace.app"
/// Where the command line tool is in the app bundle. The release tool puts it there
public let cliPathInBundle = "\(cliFolderInBundle)/\(cliName)"
public let cliName = "marspace"
/// A link to the tool, beside it. That was its name, which is AeroSpace's: scripts, status bars and the links that users made still call it
public let formerCliPathInBundle = "\(cliFolderInBundle)/\(formerCliName)"
public let formerCliName = "aerospace"
public let cliFolderInBundle = "Contents/Helpers"

/// The bundle of the running server, the one that the CLI talks to
public func runningAppBundle() -> URL? {
    NSRunningApplication.runningApplications(withBundleIdentifier: aeroSpaceAppId).first?.bundleURL
}

/// The message with the advice to replace a copy of the CLI by a link to the one in the app, which is updated with the app
///
/// - Parameter executable: the running binary. No advice for another binary than the CLI, and none for the CLI of an
///   app, run directly or through a link
/// - Parameter app: the bundle of the running server. No advice without one, or if it has no CLI (an older app): a link
///   would replace a CLI that works by one that leads nowhere
public func withCliLinkAdvice(_ message: String, executable: URL?, app: URL?) -> String {
    guard let executable, [cliName, formerCliName].contains(executable.lastPathComponent),
          !executable.resolvingSymlinksInPath().path.hasSuffix("/" + cliPathInBundle),
          let cli = app?.appending(path: cliPathInBundle), FileManager.default.isExecutableFile(atPath: cli.path)
    else { return message }
    return """
        \(message)
          - If this \(executable.lastPathComponent) is a copy, replace it by a link to the one in the app, which is updated with the app:
            ln -sf \(cli.path.quotedForShell) \(executable.path.quotedForShell)
        """
}

extension String {
    /// One word for a shell, whatever is in it
    public var quotedForShell: String { "'" + replacing("'", with: "'\\''") + "'" }
}
