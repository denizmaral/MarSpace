import Common

/// Hands a command to MarSpace. A parameter of the server: the tests answer themselves
public typealias AskApp = @Sendable (AgentRequest) async -> Result<ServerAnswer, AppFailure>

public struct AppFailure: Error, Equatable {
    /// For the agent and its user
    let text: String
    public init(_ text: String) { self.text = text }
}

/// A connection for each request: there is nothing to restore after a restart of MarSpace, and between two requests it doesn't know that an agent is there
@Sendable
public func askRunningApp(_ request: AgentRequest) async -> Result<ServerAnswer, AppFailure> {
    switch await ServerConnection.open() {
        case .success(let connection):
            defer { connection.close() }
            return await connection.answer(to: ClientRequest(agent: request)).mapError { _ in
                AppFailure("\(aeroSpaceAppName) didn't answer. It may have quit meanwhile")
            }
        case .failure:
            if case .some = runningAppBundle() {
                return .failure(AppFailure("\(aeroSpaceAppName) isn't ready. It may be starting, or waiting for the user to allow it to control windows"))
            }
            return .failure(AppFailure("\(aeroSpaceAppName) isn't running. Ask the user to open it"))
    }
}
