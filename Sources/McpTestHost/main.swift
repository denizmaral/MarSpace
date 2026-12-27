import Common
import Foundation
import Mcp
import Network
import Synchronization

// The official conformance suite tests servers by a URL, and `marspace mcp` has none. This process serves the same `McpServer` over HTTP on 127.0.0.1, with
// answers of its own instead of those of MarSpace. Only ./test-mcp.sh starts it. It isn't in the app, and it isn't how MarSpace speaks to anybody

private let sessions = Mutex<[String: McpExchange]>([:])

private func respond(to request: HttpRequest) async -> HttpResponse {
    // A web page can have a name of its own that leads to this Mac
    guard let host = request.headers["host"], ["127.0.0.1", "localhost"].contains(host.prefix { $0 != ":" }) else { return HttpResponse(403) }
    let sessionId = request.headers["mcp-session-id"]
    if let sessionId, sessions.withLock({ $0[sessionId] }) == nil { return HttpResponse(404) }
    switch request.method {
        case "DELETE":
            let ended = sessionId.flatMap { id in sessions.withLock { $0.removeValue(forKey: id) } }
            return HttpResponse(ended == nil ? 400 : 200)
        case "POST":
            if let exchange = sessionId.flatMap({ id in sessions.withLock { $0[id] } }) {
                return await exchange.answer(request.body).map { HttpResponse(200, $0) } ?? HttpResponse(202)
            }
            let exchange = McpExchange()
            guard let answer = await exchange.answer(request.body) else { return HttpResponse(202) }
            if answer["result"]?["protocolVersion"] != nil { // Of `initialize`: the revisions with a session
                let id = UUID().uuidString
                sessions.withLock { $0[id] = exchange }
                return HttpResponse(200, answer, headers: ["Mcp-Session-Id": id])
            }
            return HttpResponse(status(ofStateless: answer), answer)
        default: return HttpResponse(405)
    }
}

/// By the specification of the transport of 2026-07-28
private func status(ofStateless answer: Json) -> Int {
    switch answer["error"]?["code"] {
        case nil: 200
        case .int(-32601): 404
        default: 400
    }
}

/// One `McpServer`, and the requests that wait for its answers
private final class McpExchange: Sendable {
    private let server: McpServer
    private let waiting: Waiting

    init() {
        let waiting = Waiting()
        let server = McpServer(ask: sampleAnswer) { waiting.answer($0) }
        self.waiting = waiting
        self.server = server
    }

    /// - Returns: nil for a notification
    func answer(_ body: Data) async -> Json? {
        let message = try? Json(parsing: body)
        if message?["method"] != nil && message?["id"] == nil {
            await server.receive(body)
            return nil
        }
        return await withCheckedContinuation { continuation in
            waiting.add(message?["id"], continuation)
            Task.startUnstructured { await self.server.receive(body) }
        }
    }
}

private final class Waiting: Sendable {
    private let requests = Mutex<[(id: Json?, answer: CheckedContinuation<Json?, Never>)]>([])

    func add(_ id: Json?, _ answer: CheckedContinuation<Json?, Never>) { requests.withLock { $0.append((id, answer)) } }

    func answer(_ message: Json) {
        let request = requests.withLock { requests in requests.firstIndex { $0.id == message["id"] }.map { requests.remove(at: $0) } }
        request?.answer.resume(returning: message)
    }
}

/// Two objects of each kind, by the declared variables: one with a value for each, one without those that can be missing
@Sendable
private func sampleAnswer(_ request: AgentRequest) async -> Result<ServerAnswer, AppFailure> {
    guard let objects = request.args.first.flatMap(AgentCall.of(command:))?.objects else { return .failure(AppFailure("There is no sample for it", reason: "test")) }
    let variables = formatVars(of: objects)
    let full = variables.map { ($0.rawValue, $0.type.sample) }
    let sparse = variables.map { ($0.rawValue, $0.canBeMissing(in: objects) ? Json.null : $0.type.sample) }
    let list = Json.array([full, sparse].map { .object(Dictionary(uniqueKeysWithValues: $0)) })
    return .success(ServerAnswer(exitCode: 0, stdout: String(decoding: list.line, as: UTF8.self), serverVersionAndHash: versionAndHash, agent: .done))
}

extension ValueType {
    fileprivate var sample: Json {
        switch self {
            case .bool: .bool(true)
            case .int: .int(1)
            case .string: .string("Sample \"text\"\u{2028}🪟")
        }
    }
}

// MARK: - As much HTTP as the suite needs

private struct HttpRequest {
    let method: String
    let headers: [String: String]
    let body: Data

    /// - Returns: nil if there is more to come
    init?(_ data: Data) {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        method = String(lines[0].prefix { $0 != " " })
        headers = Dictionary(lines.dropFirst().compactMap { line in
            line.firstIndex(of: ":").map { (line[..<$0].lowercased(), line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces)) }
        }, uniquingKeysWith: { $1 })
        body = data[end.upperBound...]
        if body.count < headers["content-length"].flatMap(Int.init) ?? 0 { return nil }
    }
}

private struct HttpResponse {
    let data: Data

    init(_ status: Int, _ body: Json? = nil, headers: [String: String] = [:]) {
        let body = body?.line ?? Data()
        var lines = ["HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))", "Content-Length: \(body.count)", "Connection: close"]
        if !body.isEmpty { lines.append("Content-Type: application/json") }
        lines += headers.map { "\($0.key): \($0.value)" }
        data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }
}

private func serve(_ connection: NWConnection) async {
    defer { connection.cancel() }
    connection.start(queue: .global())
    var received = Data()
    while true {
        let (more, isAtEnd) = await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                continuation.resume(returning: (data ?? Data(), isComplete || error != nil))
            }
        }
        received += more
        if let request = HttpRequest(received) {
            let response = await respond(to: request)
            await withCheckedContinuation { sent in connection.send(content: response.data, isComplete: true, completion: .contentProcessed { _ in sent.resume() }) }
            return
        }
        if isAtEnd { return }
    }
}

let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: parameters)
listener.newConnectionHandler = { connection in Task.startUnstructured { await serve(connection) } }
listener.stateUpdateHandler = { state in
    switch state {
        case .ready:
            // The script reads it
            print("http://127.0.0.1:\(listener.port?.rawValue ?? 0)/mcp")
            unsafe fflush(stdout)
        case .failed(let error): fatalError(error.localizedDescription)
        case .setup, .waiting, .cancelled: break
        @unknown default: break
    }
}
listener.start(queue: .global())
// It ends with the script that started it, whose end of the pipe closes
while readLine() != nil {}
