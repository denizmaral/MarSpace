import Foundation

public let SOCKET_PROTOCOL_VERSION: UInt32 = 1

public struct ServerAnswer: Codable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public var stderr: String
    public let serverVersionAndHash: String
    /// Only of a request of an agent. nil there: a MarSpace that is older than agents
    public var agent: AgentOutcome? = nil

    public init(
        exitCode: Int32,
        stdout: String = "",
        stderr: String = "",
        serverVersionAndHash: String,
        agent: AgentOutcome? = nil,
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.serverVersionAndHash = serverVersionAndHash
        self.agent = agent
    }
}

/// What became of the request of an agent. The reason of a refusal is in `stderr`, for the agent and its user
public enum AgentOutcome: String, Codable, Sendable {
    /// The command ran. It can have failed
    case done
    case refused
}

/// A command that an agent asks for. It isn't in `ClientRequest.args`: an older MarSpace would run it without asking what agents may do. Like this, it finds an
/// empty command and refuses it
public struct AgentRequest: Codable, Sendable, Equatable {
    /// The program that the agent runs in, as it calls itself
    public let client: String
    /// The command and its arguments, as on the command line
    public let args: [String]

    public init(client: String, args: [String]) {
        self.client = client
        self.args = args
    }
}

public struct ClientRequest: Codable, Sendable, Withable, Equatable {
    // periphery:ignore - Unused. keep it for API compatibility with old servers for a couple of version
    public var command: String? = nil

    public let args: [String]
    public let stdin: String

    // Double Optional to encode explicit null into JSON
    public var windowId: OpaqueWindowId??  // Please forward AEROSPACE_WINDOW_ID env variable here
    public var workspace: String?? // Please forward AEROSPACE_WORKSPACE env variable here
    public var agent: AgentRequest? = nil

    public init(agent: AgentRequest) {
        self.init(args: [], stdin: "", windowId: nil, workspace: nil)
        self.agent = agent
    }

    public init(
        args: [String],
        stdin: String,
        windowId: OpaqueWindowId?,
        workspace: String?,
    ) {
        self.args = args
        self.stdin = stdin
        self.windowId = .some(windowId)
        self.workspace = .some(workspace)
    }

    public static func decodeJson(_ data: Data) -> Result<ClientRequest, String> {
        Result { try JSONDecoder().decode(Self.self, from: data) }.mapError { $0.localizedDescription }
    }

    enum CodingKeys: String, CodingKey {
        case args
        case stdin
        case windowId
        case workspace
        case agent
    }

    public init(from decoder: any Decoder) throws {
        let data = try ClientRequestData.init(from: decoder)
        var raw = ClientRequest(
            args: data.args,
            stdin: data.stdin,
            windowId: data.windowId.flattenOptional(),
            workspace: data.workspace.flattenOptional(),
        )
        raw.agent = data.agent
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if !container.contains(.windowId) { raw.windowId = nil }
        if !container.contains(.workspace) { raw.workspace = nil }
        self = raw
    }
}

private struct ClientRequestData: Codable, Sendable {
    var args: [String]
    var stdin: String
    var windowId: OpaqueWindowId??
    var workspace: String??
    var agent: AgentRequest?
}
