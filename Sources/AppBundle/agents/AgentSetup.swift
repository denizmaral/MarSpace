import AppKit
import Common

/// How a client of agents gets to know MarSpace
enum AgentSetup {
    /// Claude Code runs the command line tool of this app from then on
    static func claudeCodeCommand(app: URL) -> String {
        "claude mcp add --scope user \(cliName) -- \(app.appending(path: cliPathInBundle).path.quotedForShell) \(CmdKind.mcp.rawValue)"
    }
}
