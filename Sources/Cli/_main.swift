import Common
import Darwin
import Foundation
import Mcp

let usage =
    """
    USAGE: \(CommandLine.arguments.first ?? cliName) [-h|--help] [-v|--version] <subcommand> [<args>...]

    SUBCOMMANDS:
    \(cmdPurposes.map { ["  \($0.command)", $0.purpose] }.toPaddingTable(columnSeparator: "   ").joined(separator: "\n"))
    """

@main
struct Main {
    static func main() async {
        processRole = .cli
        let args = CommandLine.arguments.slice(1...) ?? []

        if args.isEmpty {
            exit(EXIT_CODE_TWO, err: usage)
        }
        if args.first == "--help" || args.first == "-h" {
            exit(EXIT_CODE_ZERO, out: usage)
        }

        if args.first == "--version" || args.first == "-v" {
            let serverVersionAndHash: String?
            switch await ServerConnection.open() {
                case .success(let connection):
                    let ans = await run(connection, ClientRequest(args: [], stdin: "", windowId: nil, workspace: nil), failExitCode: EXIT_CODE_TWO)
                    serverVersionAndHash = ans.serverVersionAndHash
                case .failure(.system(let e)):
                    eprint(e.localizedDescription)
                    serverVersionAndHash = nil
                case .failure(.refused(let msg)):
                    exit(EXIT_CODE_TWO, err: msg)
            }
            print(
                """
                \(cliName) CLI client version: \(versionAndHash)
                MarSpace.app server version: \(serverVersionAndHash ?? "Unknown. The server is not responding")
                """,
            )
            if serverVersionAndHash != nil && versionAndHash != serverVersionAndHash {
                eprint(withCliLinkAdvice(
                    """
                    Warning: the versions of the \(cliName) client and the MarSpace server don't match. Possible fixes:
                      - Restart MarSpace.app (server restart is required after each update)
                      - Reinstall and restart MarSpace (corrupted installation)
                    """,
                    executable: Bundle.main.executableURL,
                    app: runningAppBundle(),
                ))
            }
            exit(EXIT_CODE_ZERO)
        }

        let parsedArgs: any CmdArgs
        switch parseCmdArgs(args) {
            // Optimizations
            case .cmd(_ as TrueCmdArgs): exit(ConditionalExitCode._true.rawValue)
            case .cmd(_ as FalseCmdArgs): exit(ConditionalExitCode._false.rawValue)

            case .cmd(_ as McpCmdArgs):
                await serveStdio(askRunningApp)
                exit(EXIT_CODE_ZERO)

            case .cmd(let _parsedArgs): parsedArgs = _parsedArgs
            case .help(let help): exit(EXIT_CODE_ZERO, out: help)
            case .failure(let e): exit(e.exitCode, err: e.msg)
        }

        let failExitCode = parsedArgs.failExitCode

        let connection: ServerConnection
        switch await ServerConnection.open() {
            case .success(let opened): connection = opened
            case .failure(.refused(let msg)):
                exit(failExitCode, err: msg)
            case .failure(.system(let e)):
                exit(failExitCode, err: "Can't connect to MarSpace server. Is MarSpace.app running?\n\(e.localizedDescription)")
        }

        var stdin = ""
        if parsedArgs.commonState.explicitStdinFlag == true ||
            // todo: drop after a couple of versions
            (parsedArgs.commonState.explicitStdinFlag != false && (parsedArgs is WorkspaceCmdArgs && (parsedArgs as! WorkspaceCmdArgs).target.val.isRelatve || parsedArgs is MoveNodeToWorkspaceCmdArgs && (parsedArgs as! MoveNodeToWorkspaceCmdArgs).target.val.isRelatve) && hasStdin())
        {
            if parsedArgs is WorkspaceCmdArgs && parsedArgs.commonState.explicitStdinFlag == nil ||
                parsedArgs is MoveNodeToWorkspaceCmdArgs && parsedArgs.commonState.explicitStdinFlag == nil
            {
                exit(
                    failExitCode,
                    err: """
                        ERROR: Implicit stdin is detected (stdin is not TTY). Implicit stdin was forbidden in AeroSpace v0.20.0.
                        1. Please supply '--stdin' flag to make stdin explicit and preserve old AeroSpace behavior
                        2. You can also use '--no-stdin' flag to behave as if no stdin was supplied
                        Breaking change: AeroSpace issue #1683
                        """,
                )
            }
            var index = 0
            while let line = readLine(strippingNewline: false) {
                stdin += line
                index += 1
                if index > 1000 {
                    exit(failExitCode, err: "stdin number of lines limit is exceeded")
                }
            }
        }

        let windowId = ProcessInfo.processInfo.environment[AEROSPACE_WINDOW_ID].flatMap(UInt64.init).map(OpaqueWindowId.init)
        let workspace = ProcessInfo.processInfo.environment[AEROSPACE_WORKSPACE]

        let request = ClientRequest(args: args.toArray(), stdin: stdin, windowId: windowId, workspace: workspace)

        // Handle subscribe command specially
        if parsedArgs is SubscribeCmdArgs {
            await runSubscribe(connection, request, failExitCode: parsedArgs.failExitCode)
            exit(EXIT_CODE_ZERO) // Should not reach here
        }

        let ans = await run(connection, request, failExitCode: failExitCode)

        if !ans.stdout.isEmpty { print(ans.stdout.readable(on: STDOUT_FILENO)) }
        if !ans.stderr.isEmpty { eprint(ans.stderr.readable(on: STDERR_FILENO)) }
        if ans.exitCode != EXIT_CODE_ZERO && ans.serverVersionAndHash != versionAndHash {
            eprint(withCliLinkAdvice(
                """
                Warning: the versions of the \(cliName) client and the MarSpace server don't match
                  - \(cliName) CLI client version: \(versionAndHash)
                  - MarSpace.app server version: \(ans.serverVersionAndHash)
                  Possible fixes:
                  - Restart MarSpace.app (server restart is required after each update)
                  - Reinstall and restart MarSpace (corrupted installation)
                """,
                executable: Bundle.main.executableURL,
                app: runningAppBundle(),
            ))
        }
        exit(ans.exitCode)
    }
}

func runSubscribe(_ connection: ServerConnection, _ request: ClientRequest, failExitCode: Int32) async {
    if let error = await connection.send(request).error { exit(failExitCode, err: error.message) }

    while true {
        switch await connection.nextMessage() {
            case .success(let data):
                if let str = String(data: data, encoding: .utf8) {
                    print(str.readable(on: STDOUT_FILENO))
                    unsafe fflush(stdout)
                } else {
                    exit(failExitCode, err: "Can't convert bytes to utf8 String")
                }
            case .failure(let e):
                exit(failExitCode, err: "runSubscribe error: \(e.localizedDescription)")
        }
    }
}

func run(_ connection: ServerConnection, _ request: ClientRequest, failExitCode: Int32) async -> ServerAnswer {
    switch await connection.answer(to: request) {
        case .success(let answer): answer
        case .failure(let error):
            switch error {
                case .notSent, .notReceived: exit(failExitCode, err: error.message)
                case .notAnAnswer: exit(EXIT_CODE_TWO, err: error.message)
            }
    }
}
