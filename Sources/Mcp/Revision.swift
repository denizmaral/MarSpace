import Common

/// The revisions of the specification (https://modelcontextprotocol.io/specification) that we speak. docs/rules/mcp.md
enum Revision: String, CaseIterable {
    case v2026_07_28 = "2026-07-28"
    case v2025_11_25 = "2025-11-25"
    case v2025_06_18 = "2025-06-18"

    enum Era {
        /// Each request says its revision
        case stateless
        /// `initialize` settles it for the process
        case handshake
    }

    var era: Era {
        switch self {
            case .v2026_07_28: .stateless
            case .v2025_11_25, .v2025_06_18: .handshake
        }
    }

    /// The newest first
    static func all(_ era: Era) -> [Revision] { allCases.filter { $0.era == era } }

    var codeOfUnknownResource: McpError.Code {
        switch self {
            case .v2026_07_28: .invalidParams
            case .v2025_11_25, .v2025_06_18: .resourceNotFound
        }
    }
}

enum Method: String {
    case discover = "server/discover"
    case initialize
    case ping
    case listTools = "tools/list"
    case callTool = "tools/call"
    case listResources = "resources/list"
    case listResourceTemplates = "resources/templates/list"
    case readResource = "resources/read"

    func exists(in era: Revision.Era) -> Bool {
        switch self {
            case .discover: era == .stateless
            case .initialize, .ping: era == .handshake
            case .listTools, .callTool, .listResources, .listResourceTemplates, .readResource: true
        }
    }
}

/// The names in `_meta`
enum MetaKey {
    static let protocolVersion = "io.modelcontextprotocol/protocolVersion"
    static let clientCapabilities = "io.modelcontextprotocol/clientCapabilities"
    static let clientInfo = "io.modelcontextprotocol/clientInfo"
    static let serverInfo = "io.modelcontextprotocol/serverInfo"
}

/// Whether an answer may be kept, and by whom
enum CacheScope: String {
    /// It's the same for everybody
    case `public`
    case `private`
}

/// Who asks, and how the answer has to look
struct Caller: Equatable {
    let revision: Revision
    let client: String

    static func name(ofClient info: Json?) -> String { info?["name"]?.string ?? "unknown" }

    /// - Parameter caching: only for the results that the specification names. The time is 0: the lists change with the program, but a client doesn't see
    ///   when it was updated, and asking again costs little here
    func complete(_ result: [String: Json], caching: CacheScope? = nil) -> Json {
        switch revision.era {
            case .handshake: return .object(result)
            case .stateless:
                var result = result
                result["resultType"] = .string("complete")
                result["_meta"] = [MetaKey.serverInfo: serverInfo]
                if let caching {
                    result["ttlMs"] = .int(0)
                    result["cacheScope"] = .string(caching.rawValue)
                }
                return .object(result)
        }
    }
}

let serverInfo: Json = ["name": .string(cliName), "title": .string(aeroSpaceAppName), "version": .string(aeroSpaceAppVersion)]
