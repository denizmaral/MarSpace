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

func toggleReleaseServerIfDebug(_ state: EnableCmdArgs.State) async {
    if serverArgs.options.isReadOnly { return }
    if !isDebug { return }
    if let reason = await whyNotTurned(state, serverAt: serverSocketPath(app: stableAeroSpaceAppId)) {
        eprint("Can't turn the installed MarSpace \(state.rawValue): \(reason)")
    }
}

/// nil: it's turned, or none is running
func whyNotTurned(_ state: EnableCmdArgs.State, serverAt path: String) async -> String? {
    switch await ServerConnection.open(at: path) {
        case .failure(let error) where error.nobodyListens: return nil
        case .failure(.system(let error)): return error.localizedDescription
        case .failure(.refused(let reason)): return reason
        case .success(let connection):
            defer { connection.close() }
            return switch await connection.answer(to: ClientRequest(args: ["enable", state.rawValue], stdin: "", windowId: nil, workspace: nil)) {
                case .success(let answer): answer.exitCode == EXIT_CODE_ZERO ? nil : answer.stderr
                case .failure(let error): error.message
            }
    }
}

private func newConnection(_ connection: NWConnection) async { // todo add exit codes
    guard let clientVersion = await connection.readUInt32().getIgnoringErrorsOrNil() else { return }
    // The server unconditionally answers with the only version it supports
    if await connection.writeUInt32(SOCKET_PROTOCOL_VERSION).error != nil { return }
    if clientVersion != SOCKET_PROTOCOL_VERSION { return }

    while true {
        guard let rawRequest = await connection.readNonAtomic().getOrNil(onFailure: { err in
            _ = await connection.writeAtomic(ServerAnswer.refusal("Error: \(err)"))
        }) else { return }
        guard let request = await ClientRequest.decodeJson(rawRequest).getOrNil(onFailure: { err in
            _ = await connection.writeAtomic(ServerAnswer.refusal(
                """
                Can't parse request \(String(describing: String(data: rawRequest, encoding: .utf8)).singleQuoted).
                Error: \(err)
                """,
            ))
        }) else { continue }
        switch await reply(to: request) {
            case .answer(let answer): _ = await connection.writeAtomic(answer)
            case .events(let args): await handleSubscribeAndWaitTillError(connection, args)
        }
    }
}

enum ServerReply {
    case answer(ServerAnswer)
    /// One message after the other, until the client goes
    case events(SubscribeCmdArgs)
}

extension ServerAnswer {
    fileprivate init(_ exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.init(exitCode: exitCode, stdout: stdout, stderr: stderr, serverVersionAndHash: versionAndHash)
    }

    static func refusal(_ reason: String) -> Self { Self(EXIT_CODE_TWO, stderr: reason) }
}

let serverIsDisabled = "\(aeroSpaceAppName) server is disabled and doesn't accept commands. You can use '\(cliName) enable on' to enable the server"

/// Everything between a request and its answer, without the socket
func reply(to request: ClientRequest) async -> ServerReply {
    // Before everything else: what an agent asks for goes no other way
    if let agent = request.agent { return .answer(await answer(to: agent)) }
    // Handle subscribe before parseCommand (subscribe doesn't have a Command impl)
    if request.args.first == "subscribe" {
        return switch parseSubscribeCmdArgs(request.args.slice(1...).orDie()) {
            case .cmd(let args): .events(args)
            case .help(let help): .answer(ServerAnswer(EXIT_CODE_ZERO, stdout: help))
            case .failure(let err): .answer(ServerAnswer(err.exitCode, stderr: err.msg))
        }
    }
    let parsedCmd = parseCommand(request.args)
    guard let token: RunSessionGuard = await .isServerEnabled(orIsEnableCommand: parsedCmd.cmdOrNil) else {
        return .answer(.refusal(serverIsDisabled))
    }
    switch parsedCmd {
        case .help(let help): return .answer(ServerAnswer(EXIT_CODE_ZERO, stdout: help))
        case .failure(let err): return .answer(ServerAnswer(err.exitCode, stderr: err.msg))
        case .cmd(let command):
            let env = CmdEnv(windowId: request.windowId.flattenOptional(), workspaceName: request.workspace.flattenOptional())
            var answer = await run(command, env, stdin: request.stdin, token)
            if request.windowId == nil || request.workspace == nil {
                answer.stderr += "\n\nThe client has sent an incomplete JSON request. 'windowId' or/and 'workspace' fields are missing. Please forward your AEROSPACE_WINDOW_ID and AEROSPACE_WORKSPACE environment variables to these JSON fields. If the appropriate environment variables are empty, pass explicit 'null' in the JSON."
            }
            return .answer(answer)
    }
}

func run(_ command: any Command, _ env: CmdEnv, stdin: String, _ token: RunSessionGuard) async -> ServerAnswer {
    await Result {
        try await runLightSession(.socketServer(command.args), token, readOnly: command.isReadOnly) { () throws in
            let result = await command.run(env, CmdStdin(stdin))
            return ServerAnswer(result.exitCode.rawValue, stdout: result.stdout.joined(separator: "\n"), stderr: result.stderr.joined(separator: "\n"))
        }
    }
    .get { err in ServerAnswer(command.args.failExitCode, stderr: "Fail to await main thread. \(err.localizedDescription)") }
}
