import Darwin
import Foundation

/// A connection to the MarSpace that runs (dev-docs/socket-protocol.adoc). Everything that sends it requests has them from here
public struct ServerConnection: Sendable {
    private let socket: UnixSocket

    /// Connects only to a socket that is known to be the user's. The path is in /tmp, where every user of the Mac can make a file, also before the server
    /// does. Who has the socket reads the commands and writes the answers, and the scripts of the user go on with them.
    ///
    /// The owner is asked twice: that of the file, so that there is no connection to somebody else at all, and that of the process at the other end, before anything
    /// is sent. In between, nobody but root could put another file there
    ///
    /// - Parameter user: whose server it has to be
    public static func open(at path: String = socketPath, ofUser user: uid_t = getuid()) async -> Result<ServerConnection, OpenError> {
        if let refusal = refusal(of: path, ofUser: user) { return .failure(refusal) }
        switch await UnixSocket.connect(to: path) {
            case .failure(let error): return .failure(.system(error))
            case .success(let socket):
                if let error = await handshake(socket, path, ofUser: user) {
                    socket.close()
                    return .failure(error)
                }
                return .success(ServerConnection(socket: socket))
        }
    }

    public func close() { socket.close() }

    public func answer(to request: ClientRequest) async -> Result<ServerAnswer, RequestError> {
        if let error = await send(request).error { return .failure(error) }
        return switch await nextMessage() {
            case .success(let data): Self.answer(in: data)
            case .failure(let error): .failure(.notReceived(error))
        }
    }

    static func answer(in message: Data) -> Result<ServerAnswer, RequestError> {
        Result { try JSONDecoder().decode(ServerAnswer.self, from: message) }.mapError { _ in .notAnAnswer(message) } // Who gets the error shows the message
    }

    /// For a request that is answered with one message after the other (``nextMessage()``)
    public func send(_ request: ClientRequest) async -> ((), error: RequestError?) {
        ((), await socket.write(socketMessage(request, JSONEncoder())).error.map(RequestError.notSent))
    }

    public func nextMessage() async -> Result<Data, POSIXError> {
        switch await socket.read(bytes: UInt32.socketSize) {
            case .success(let size): await socket.read(bytes: Int(UInt32(socketBytes: size)))
            case .failure(let error): .failure(error)
        }
    }

    /// The one that is older doesn't know what the other one says. Both can be: MarSpace runs on after its update until it's restarted, and so does a `marspace mcp`
    public static var serverIsOlder: String {
        withLinkAdvice("The \(aeroSpaceAppName) that runs is older than this \(cliName): it was started before the last update. \(aeroSpaceAppName) has to be restarted")
    }

    public static var clientIsOlder: String {
        withLinkAdvice("""
            This \(cliName) is older than the \(aeroSpaceAppName) that runs. If a program started it before the last update and uses it since then, as the program of an AI \
            agent does, that program has to be restarted
            """)
    }

    private static func withLinkAdvice(_ message: String) -> String {
        withCliLinkAdvice(message, executable: Bundle.main.executableURL, app: runningAppBundle())
    }

    public enum OpenError: Error {
        /// It's what `marspace` says while MarSpace isn't running
        case system(POSIXError)
        case refused(String)

        /// There is no socket, or the one who made it has ended without removing it. Every other error says nothing about whether MarSpace runs
        public var nobodyListens: Bool {
            switch self {
                case .system(let error): error.code == .ENOENT || error.code == .ECONNREFUSED
                case .refused: false
            }
        }
    }

    public enum RequestError: Error {
        case notSent(POSIXError)
        case notReceived(POSIXError)
        case notAnAnswer(Data)

        public var message: String {
            switch self {
                case .notSent(let error): "Failed to write to server socket: \(error.localizedDescription)"
                case .notReceived(let error): "Failed to read from server socket: \(error.localizedDescription)"
                case .notAnAnswer(let data): "Failed to parse server response: \(String(data: data, encoding: .utf8).prettyDescription)"
            }
        }
    }

    /// nil: the file is there, and it's the user's. Of a link, the link itself is meant, not what it leads to. A file whose owner can't be told is refused with the
    /// reason, also one that isn't there: another user can make it a moment later
    private static func refusal(of path: String, ofUser user: uid_t) -> OpenError? {
        var status = stat()
        guard unsafe lstat(path, &status) == 0 else { return .system(.last) }
        return status.st_uid == user ? nil : .isOf(status.st_uid, path)
    }

    private static func handshake(_ socket: UnixSocket, _ path: String, ofUser user: uid_t) async -> OpenError? {
        switch socket.owner {
            case .success(user): break
            case .success(let other): return .isOf(other, path)
            case .failure(let error): return .system(error)
        }
        if let error = await socket.write(SOCKET_PROTOCOL_VERSION.socketBytes).error { return .system(error) }
        switch await socket.read(bytes: UInt32.socketSize).map(UInt32.init(socketBytes:)) {
            case .success(SOCKET_PROTOCOL_VERSION): return nil
            case .success(let serverVersion):
                return .refused("""
                    Client SOCKET_PROTOCOL_VERSION: \(SOCKET_PROTOCOL_VERSION)
                    Server SOCKET_PROTOCOL_VERSION: \(serverVersion)

                    \(serverVersion > SOCKET_PROTOCOL_VERSION ? clientIsOlder : serverIsOlder)
                    """)
            case .failure(let error): return .system(error)
        }
    }
}

extension ServerConnection.OpenError {
    fileprivate static func isOf(_ other: uid_t, _ path: String) -> Self {
        .refused("\(path) belongs to another user of this Mac (\(other)): it isn't the socket of your MarSpace. Nothing was sent to it")
    }
}
