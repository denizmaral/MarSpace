import Common
import Foundation

/// A message of the client, by JSON-RPC 2.0
enum Message: Equatable {
    case request(RequestId, method: String, params: Json)
    case notification(method: String, params: Json)
    /// It's answered with an error, with the id if one could be read
    case malformed(RequestId?, McpError)

    init(_ line: Data) {
        guard let json = try? Json(parsing: line) else {
            self = .malformed(nil, McpError(.parseError, "This isn't JSON"))
            return
        }
        let id = json["id"]
        let requestId = id.flatMap(RequestId.init)
        guard case .object = json, json["jsonrpc"]?.string == "2.0", let method = json["method"]?.string, id == nil || requestId != nil else {
            self = .malformed(requestId, McpError(.invalidRequest, "This isn't a request or notification of JSON-RPC 2.0"))
            return
        }
        let params = json["params"] ?? [:]
        guard case .object = params else {
            self = .malformed(requestId, McpError(.invalidParams, "params isn't an object"))
            return
        }
        self = if let requestId { .request(requestId, method: method, params: params) } else { .notification(method: method, params: params) }
    }
}

/// A text or a whole number, never null
enum RequestId: Hashable {
    case string(String)
    case int(Int64)

    init?(_ json: Json) {
        switch json {
            case .string(let value): self = .string(value)
            case .int(let value): self = .int(value)
            default: return nil
        }
    }

    var json: Json {
        switch self {
            case .string(let value): .string(value)
            case .int(let value): .int(value)
        }
    }
}

struct McpError: Error, Equatable {
    enum Code: Int64 {
        case parseError = -32700
        case invalidRequest = -32600
        case methodNotFound = -32601
        case invalidParams = -32602
        case internalError = -32603
        case unsupportedProtocolVersion = -32022
        /// Until 2025-11-25. Newer revisions say `invalidParams`
        case resourceNotFound = -32002
    }

    let code: Code
    let message: String
    let data: Json?

    init(_ code: Code, _ message: String, data: Json? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    fileprivate var json: Json {
        var fields: [String: Json] = ["code": .int(code.rawValue), "message": .string(message)]
        fields["data"] = data
        return .object(fields)
    }
}

/// What the client gets for a request
func response(to id: RequestId?, _ result: Result<Json, McpError>) -> Json {
    var fields: [String: Json] = ["jsonrpc": .string("2.0")]
    fields["id"] = id?.json
    switch result {
        case .success(let result): fields["result"] = result
        case .failure(let error): fields["error"] = error.json
    }
    return .object(fields)
}
