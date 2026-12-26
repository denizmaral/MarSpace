import Foundation
import Network

/// A connection to the MarSpace that runs (dev-docs/socket-protocol.adoc). Everything that sends it requests has them from here
public struct ServerConnection: Sendable {
    private let connection: NWConnection

    public static func open(at path: String = socketPath) async -> Result<ServerConnection, NWConnection.InitConnectionError> {
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        if let error = await connection.initConnection().error {
            connection.cancel()
            return .failure(error)
        }
        return .success(ServerConnection(connection: connection))
    }

    public func close() { connection.cancel() }

    public func answer(to request: ClientRequest) async -> Result<ServerAnswer, RequestError> {
        if let error = await send(request).error { return .failure(error) }
        switch await connection.readNonAtomic() {
            case .success(let data):
                guard let answer = try? JSONDecoder().decode(ServerAnswer.self, from: data) else { return .failure(.notAnAnswer(data)) }
                return .success(answer)
            case .failure(let error): return .failure(.notReceived(error))
        }
    }

    /// For a request that is answered with one message after the other (``nextMessage()``)
    public func send(_ request: ClientRequest) async -> ((), error: RequestError?) {
        ((), await connection.writeAtomic(request).error.map(RequestError.notSent))
    }

    public func nextMessage() async -> Result<Data, NWError> { await connection.readNonAtomic() }

    public enum RequestError: Error {
        case notSent(NWError)
        case notReceived(NWError)
        case notAnAnswer(Data)

        public var message: String {
            switch self {
                case .notSent(let error): "Failed to write to server socket: \(error)"
                case .notReceived(let error): "Failed to read from server socket: \(error)"
                case .notAnAnswer(let data): "Failed to parse server response: \(String(data: data, encoding: .utf8).prettyDescription)"
            }
        }
    }
}
