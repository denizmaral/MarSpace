import AppKit
import Common
import Network
import os

private let serverLogger = Logger(subsystem: aeroSpaceAppId, category: "server")

/// The socket gets its path only once nobody but the user can connect to it. macOS lets everybody connect who may write to a socket, and gives a new one the
/// permissions that the umask leaves, which isn't ours: until they are right, it's in a folder that only the user can open. Then it takes the place of the
/// one before in one step: a restarted MarSpace has the clients from there on, whether the old one is still there or not. If that fails, nothing listens
@discardableResult
func startUnixSocketServer(at path: String = socketPath) -> NWListener {
    // Beside the path: a file changes its name only on the same volume
    let folder = URL(filePath: path).deletingLastPathComponent().appending(path: "MarSpace-\(UUID().uuidString.prefix(8))").path
    let unpublished = folder + "/s" // Short: macOS takes at most 103 bytes for a socket, and this one must not be what exceeds them
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .unix(path: unpublished)
    let listener = Result { try NWListener(using: params) }.getOrDie()

    @Sendable func fail(_ reason: String) {
        serverLogger.error("no command reaches MarSpace, it can't listen at \(path, privacy: .public): \(reason, privacy: .public)")
    }
    guard unsafe mkdir(folder, 0o700) == 0 else {
        fail(lastPosixError())
        listener.cancel()
        return listener
    }
    listener.stateUpdateHandler = { state in // It keeps the listener until it's replaced below
        func giveUp(_ reason: String) {
            fail(reason)
            listener.stateUpdateHandler = nil
            listener.cancel()
        }
        switch state {
            case .ready:
                if unsafe chmod(unpublished, 0o600) == 0 && rename(unpublished, path) == 0 {
                    listener.stateUpdateHandler = { if case .failed(let error) = $0 { fail(error.localizedDescription) } }
                } else { // E.g. a file of another user is at the path
                    giveUp(lastPosixError())
                }
            case .failed(let error), .waiting(let error): giveUp(error.localizedDescription)
            case .setup, .cancelled: return
            @unknown default: return
        }
        try? FileManager.default.removeItem(atPath: folder)
    }
    listener.newConnectionHandler = { connection in
        Task.startUnstructured {
            defer { connection.cancel() }
            connection.start(queue: .global())
            await newConnection(connection)
        }
    }
    listener.start(queue: .global())
    return listener
}

/// Of the call just before
private func lastPosixError() -> String { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO).localizedDescription }

func toggleReleaseServerIfDebug(_ state: EnableCmdArgs.State) async {
    if serverArgs.options.isReadOnly { return }
    if !isDebug { return }
    let socketFile = "/tmp/\(stableAeroSpaceAppId)-\(unixUserName).sock"
    let connection = NWConnection(to: NWEndpoint.unix(path: socketFile), using: .tcp)
    defer { connection.cancel() }
    if await connection.initConnection().error != nil { // Can't connect, AeroSpace.app is not running
        return
    }

    let req = ClientRequest(args: ["enable", state.rawValue], stdin: "", windowId: nil, workspace: nil)
    _ = await connection.writeAtomic(req)
    _ = await connection.readNonAtomic()
}

private let serverVersionAndHash = "\(aeroSpaceAppVersion) \(gitHash)"

private func newConnection(_ connection: NWConnection) async { // todo add exit codes
    func answerToClient(exitCode: Int32, stdout: String = "", stderr: String = "") async {
        let ans = ServerAnswer(exitCode: exitCode, stdout: stdout, stderr: stderr, serverVersionAndHash: serverVersionAndHash)
        await answerToClient(ans)
    }
    func answerToClient(_ ans: ServerAnswer) async {
        _ = await connection.writeAtomic(ans)
    }

    guard let clientVersion = await connection.readUInt32().getIgnoringErrorsOrNil() else { return }
    // The server unconditionally answers with the only version it supports
    if await connection.writeUInt32(SOCKET_PROTOCOL_VERSION).error != nil { return }
    if clientVersion != SOCKET_PROTOCOL_VERSION { return }

    while true {
        guard let rawRequest = await connection.readNonAtomic().getOrNil(onFailure: { err in
            await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Error: \(err)")
        }) else { return }
        guard let request = await ClientRequest.decodeJson(rawRequest).getOrNil(onFailure: { err in
            let msg = """
                Can't parse request \(String(describing: String(data: rawRequest, encoding: .utf8)).singleQuoted).
                Error: \(err)
                """
            return await answerToClient(exitCode: EXIT_CODE_TWO, stderr: msg)
        }) else { continue }
        // Handle subscribe before parseCommand (subscribe doesn't have a Command impl)
        if request.args.first == "subscribe" {
            switch parseSubscribeCmdArgs(request.args.slice(1...).orDie()) {
                case .cmd(let subscribeArgs): await handleSubscribeAndWaitTillError(connection, subscribeArgs)
                case .help(let help): await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: help)
                case .failure(let err): await answerToClient(exitCode: err.exitCode, stderr: err.msg)
            }
            continue
        }
        let parsedCmd = parseCommand(request.args)
        guard let token: RunSessionGuard = await .isServerEnabled(orIsEnableCommand: parsedCmd.cmdOrNil) else {
            await answerToClient(
                exitCode: EXIT_CODE_TWO,
                stderr: "\(aeroSpaceAppName) server is disabled and doesn't accept commands. " +
                    "You can use '\(cliName) enable on' to enable the server",
            )
            continue
        }
        switch parsedCmd {
            case .help(let help):
                await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: help)
                continue
            case .failure(let err):
                await answerToClient(exitCode: err.exitCode, stderr: err.msg)
                continue
            case .cmd(let command):
                var answer: ServerAnswer =
                    await Result {
                        try await runLightSession(.socketServer(command.args), token, readOnly: command.isReadOnly) { () throws in
                            let env = CmdEnv.init(
                                windowId: request.windowId.flattenOptional(),
                                workspaceName: request.workspace.flattenOptional(),
                            )
                            let cmdResult = await command.run(env, CmdStdin(request.stdin))
                            return ServerAnswer(
                                exitCode: cmdResult.exitCode.rawValue,
                                stdout: cmdResult.stdout.joined(separator: "\n"),
                                stderr: cmdResult.stderr.joined(separator: "\n"),
                                serverVersionAndHash: serverVersionAndHash,
                            )
                        }
                    }
                    .get { err in
                        ServerAnswer(
                            exitCode: command.args.failExitCode,
                            stderr: "Fail to await main thread. \(err.localizedDescription)",
                            serverVersionAndHash: serverVersionAndHash,
                        )
                    }
                if request.windowId == nil || request.workspace == nil {
                    answer.stderr += "\n\nThe client has sent an incomplete JSON request. 'windowId' or/and 'workspace' fields are missing. Please forward your AEROSPACE_WINDOW_ID and AEROSPACE_WORKSPACE environment variables to these JSON fields. If the appropriate environment variables are empty, pass explicit 'null' in the JSON."
                }
                await answerToClient(answer)
                continue
        }
    }
}
