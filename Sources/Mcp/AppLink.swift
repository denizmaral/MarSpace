import Common
import Foundation

/// Hands a command to MarSpace. A parameter of the server: the tests answer themselves
public typealias AskApp = @Sendable (AgentRequest) async -> Result<ServerAnswer, AppFailure>

/// Why a call didn't do what it should
public struct AppFailure: Error, Equatable {
    /// For the agent and its user
    let text: String
    /// For the log, so it has nothing of what MarSpace answered
    let reason: String

    public init(_ text: String, reason: String) {
        self.text = text
        self.reason = reason
    }
}

/// A connection for each request: there is nothing to restore after a restart of MarSpace, and between two requests it doesn't know that an agent is there
@Sendable
public func askRunningApp(_ request: AgentRequest) async -> Result<ServerAnswer, AppFailure> {
    switch await ServerConnection.open() {
        case .success(let connection):
            defer { connection.close() }
            return await connection.answer(to: ClientRequest(agent: request)).mapError(AppFailure.init)
        case .failure(let error): return .failure(AppFailure(error, isAppRunning: runningAppBundle() != nil))
    }
}

extension AppFailure {
    init(_ error: ServerConnection.OpenError, isAppRunning: Bool) {
        switch error {
            case .refused(let message): self.init(Self.needsTheUser + message, reason: "refusedToConnect")
            case .system(let system) where !error.nobodyListens:
                self.init("The connection to \(aeroSpaceAppName) failed. If it fails again, tell the user the reason", system, reason: "notConnected")
            case .system(let error):
                let what = isAppRunning
                    ? "\(aeroSpaceAppName) isn't ready. It may be starting, or waiting for the user to allow it to control windows"
                    : "\(aeroSpaceAppName) isn't running. Ask the user to open it"
                self.init(what, error, reason: isAppRunning ? "notReady" : "notRunning")
        }
    }

    init(_ error: ServerConnection.RequestError) {
        let noAnswer = "\(aeroSpaceAppName) didn't answer. It may have quit meanwhile"
        switch error {
            case .notSent(let error): self.init(noAnswer, error, reason: "notSent")
            case .notReceived(let error): self.init(noAnswer, error, reason: "notReceived")
            // What an older MarSpace answers can always be read, but this process can be older than the one that runs
            case .notAnAnswer(let data): self.init(Self.needsTheUser + ServerConnection.clientIsOlder, reason: "notAnAnswer bytes=\(data.count)")
        }
    }

    /// It answers what commands get, but knows no agents
    static let isTooOld = AppFailure(needsTheUser + ServerConnection.serverIsOlder, reason: "knowsNoAgents")

    /// Without it, an agent with a shell tries it itself
    private static let needsTheUser = "Only the user can solve this. "

    private init(_ text: String, _ error: POSIXError, reason: String) {
        self.init("\(text) (\(error.localizedDescription))", reason: "\(reason) errno=\(error.code.rawValue)")
    }
}
