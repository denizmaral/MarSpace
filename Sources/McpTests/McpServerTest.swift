@testable import Common
import Foundation
@testable import Mcp
import Synchronization
import Testing

/// Messages in, messages out. They are written by hand after the specification, except where another origin is said
struct McpServerTest {
    // MARK: - 2026-07-28

    @Test func testDiscover() async throws {
        let result = try #require(await answers(modern("server/discover")).first?["result"])
        #expect(result["resultType"] == "complete")
        #expect(result["supportedVersions"] == ["2026-07-28"])
        #expect(result["capabilities"] == ["tools": [:], "resources": [:]])
        #expect(result["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"] == "marspace")
        #expect(result["ttlMs"] == 0)
        #expect(result["cacheScope"] == "public")
    }

    @Test(arguments: [
        ("server/discover", #"{}"#, -32602),
        ("tools/list", #"{"_meta":{"io.modelcontextprotocol/clientCapabilities":{}}}"#, -32602),
        ("tools/list", #"{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}"#, -32602),
        ("tools/list", #"{"_meta":{"io.modelcontextprotocol/protocolVersion":7,"io.modelcontextprotocol/clientCapabilities":{}}}"#, -32022),
        ("tools/list", #"{"_meta":{"io.modelcontextprotocol/protocolVersion":"2025-11-25","io.modelcontextprotocol/clientCapabilities":{}}}"#, -32022),
        ("ping", modernMeta(), -32601), ("initialize", modernMeta(), -32601), ("prompts/list", modernMeta(), -32601), ("nothing", modernMeta(), -32601),
        ("tools/list", modernMeta(#""cursor":"x""#), -32602), ("resources/read", modernMeta(), -32602),
        ("resources/read", modernMeta(#""uri":"marspace://nothing""#), -32602),
        ("tools/call", modernMeta(), -32602), ("tools/call", modernMeta(#""name":"nothing""#), -32602),
        ("tools/call", modernMeta(#""name":"close""#), -32602), ("tools/call", modernMeta(#""name":"list_windows","arguments":[]"#), -32602),
    ])
    func testWhatIsAnError(method: String, params: String, code: Int64) async throws {
        let answer = try #require(await answers(#"{"jsonrpc":"2.0","id":"a","method":"\#(method)","params":\#(params)}"#).first)
        #expect(answer["id"] == "a")
        #expect(answer["error"]?["code"] == .int(code))
        #expect(answer["result"] == nil)
    }

    @Test func testAnUnsupportedVersionIsToldWithThoseThatAre() async {
        let request = modern("tools/list").replacing("2026-07-28", with: "2099-01-01")
        #expect(await answers(request).first?["error"]?["data"] == ["supported": ["2026-07-28"], "requested": "2099-01-01"])
    }

    // MARK: - The handshake

    @Test(arguments: [("2025-11-25", "2025-11-25"), ("2025-06-18", "2025-06-18"), ("2024-11-05", "2025-11-25"), ("2026-07-28", "2025-11-25")])
    func testHandshake(requested: String, settled: String) async {
        let all = await answers(
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"\#(requested)","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"server/discover"}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"resources/read","params":{"uri":"marspace://nothing"}}"#,
        )
        #expect(all.map { $0["id"] } == [0, 1, 2, 3, 4])
        #expect(all[0]["result"]?["protocolVersion"] == .string(settled))
        #expect(all[0]["result"]?["serverInfo"]?["name"] == "marspace")
        #expect(all[1]["result"] == [:])
        #expect(all[2]["result"]?["resultType"] == nil) // Only the newer revision has it
        #expect(all[2]["result"]?["tools"] != nil)
        #expect(all[3]["error"]?["code"] == -32601)
        #expect(all[4]["error"]?["code"] == -32002)
    }

    /// The specification allows both in one process
    @Test func testBothErasInOneProcess() async {
        let all = await answers(handshake, modern("tools/list"), #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        #expect(all.map { $0["result"]?["resultType"] } == [nil, "complete", nil])
    }

    // MARK: - JSON-RPC

    @Test(arguments: [
        ("{", nil, -32700), ("[]", nil, -32600), ("7", nil, -32600), (#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#, nil, -32600),
        (#"{"jsonrpc":"2.0","id":1.5,"method":"ping"}"#, nil, -32600), (#"{"id":1,"method":"ping"}"#, 1, -32600), (#"{"jsonrpc":"2.0","id":1}"#, 1, -32600),
        (#"{"jsonrpc":"2.0","id":"x","method":"ping","params":[]}"#, "x", -32602), (String(repeating: "[", count: 100_000), nil, -32700),
    ] as [(String, Json?, Int64)])
    func testWhatIsNoRequest(line: String, id: Json?, code: Int64) async throws {
        let answer = try #require(await answers(line).first)
        #expect(answer["id"] == id)
        #expect(answer["error"]?["code"] == .int(code))
    }

    @Test func testANotificationHasNoAnswer() async {
        #expect(await answers(
            #"{"jsonrpc":"2.0","method":"nothing"}"#, #"{"jsonrpc":"2.0","method":"notifications/cancelled"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"never sent"}}"#,
        ).isEmpty)
    }

    // MARK: - Calls

    private let oneWindow = #"[{"window-id":7,"window-title":"a\u2028b\n\"},{","window-layout":null}]"#

    @Test func testAListIsStructuredAndAText() async throws {
        let asked = Mutex<[AgentRequest]>([])
        let result = try #require(await answers(modern("tools/call", #""name":"list_windows","arguments":{"pid":42,"workspace":["1","visible"]}"#)) { request in
            asked.withLock { $0.append(request) }
            return .success(done(oneWindow))
        }.first?["result"])
        #expect(asked.withLock { $0 } == [AgentRequest(client: "test", args: ["list-windows", "--workspace", "1", "visible", "--pid", "42"])])
        let expected: Json = ["windows": [["window-id": 7, "window-title": "a\u{2028}b\n\"},{", "window-layout": .null]]]
        #expect(result["structuredContent"] == expected)
        #expect(result["isError"] == false)
        guard case .array(let content) = result["content"], let text = content.first?["text"]?.string else {
            Issue.record("no text")
            return
        }
        #expect(content.count == 1)
        #expect(try Json(parsing: Data(text.utf8)) == expected)
    }

    @Test func testAResourceIsTheListWithoutArguments() async throws {
        let list = try #require(await answers(modern("resources/list")).first?["result"]?["resources"])
        guard case .array(let resources) = list else {
            Issue.record("no list")
            return
        }
        #expect(resources.map { $0["uri"] } == ["marspace://apps", "marspace://monitors", "marspace://windows", "marspace://workspaces"])
        let result = try #require(await answers(modern("resources/read", #""uri":"marspace://windows""#)) { request in
            .success(request.args == ["list-windows"] ? done(oneWindow) : refused("not this"))
        }.first?["result"])
        #expect(result["cacheScope"] == "private")
        guard case .array(let contents) = result["contents"], let text = contents.first?["text"]?.string else {
            Issue.record("no contents")
            return
        }
        #expect(try Json(parsing: Data(text.utf8))["windows"] != nil)
    }

    @Test(arguments: [
        (.success(refused("The setting")), "The setting"),
        (.success(ServerAnswer(exitCode: 1, stderr: "No window is focused", serverVersionAndHash: "", agent: .done)), "No window is focused"),
        (.success(ServerAnswer(exitCode: 2, stderr: "empty command", serverVersionAndHash: "")),
         "Only the user can solve this. The \(aeroSpaceAppName) that runs is older than this marspace: it was started before the last update. \(aeroSpaceAppName) has to be restarted"),
        (.success(done("nonsense")), "\(aeroSpaceAppName) 9.9.9 gave no list of windows"),
        (.failure(AppFailure("not running", reason: "")), "not running"),
    ] as [(Result<ServerAnswer, AppFailure>, String)])
    func testWhatGoesWrong(answer: Result<ServerAnswer, AppFailure>, text: String) async {
        let all = await answers(modern("tools/call", #""name":"list_windows""#), modern("resources/read", #""uri":"marspace://windows""#, id: 2)) { _ in answer }
        #expect(all.count == 2)
        #expect(all.first?["result"]?["isError"] == true)
        #expect(all.first?["result"]?["structuredContent"] == nil)
        #expect(all.first?["result"]?["content"] == [["type": "text", "text": .string(text)]])
        #expect(all.last?["error"] == ["code": -32603, "message": .string(text)])
    }

    /// What isn't in the schema can't even be written: MarSpace isn't asked
    @Test(arguments: [
        #"{"nothing":1}"#, #"{"json":true}"#, #"{"format":"%{window-title}"}"#, #"{"focused":"yes"}"#, #"{"pid":"7"}"#, #"{"pid":1.5}"#, #"{"workspace":"1"}"#,
        #"{"workspace":[]}"#, #"{"focused":null}"#,
    ])
    func testAnArgumentThatDoesntFit(arguments: String) async {
        let all = await answers(modern("tools/call", #""name":"list_windows","arguments":\#(arguments)"#)) { _ in
            Issue.record("asked")
            return .success(done("[]"))
        }
        #expect(all.map { $0["result"]?["isError"] } == [true])
    }

    /// It fits the schema, so the text has to say what is wrong
    @Test(arguments: [(#"{"workspace":["1","--count"]}"#, "workspace", "--count"), (#"{"app_bundle_id":"-x"}"#, "app_bundle_id", "-x")])
    func testAValueThatBeginsWithADash(arguments: String, name: String, value: String) async {
        let all = await answers(modern("tools/call", #""name":"list_windows","arguments":\#(arguments)"#)) { _ in
            Issue.record("asked")
            return .success(done("[]"))
        }
        #expect(all.map { $0["result"]?["content"] } == [[["type": "text", "text": .string("\(name) can't have the value '\(value)': no value can begin with a dash")]]])
    }

    // MARK: - Several calls

    @Test func testCallsRunInTheirOrderAndListsDontWait() async {
        let firstMayEnd = AsyncStream.makeStream(of: Never.self)
        let client = TestClient { request in
            if request.args.contains("1") { for await _ in firstMayEnd.stream {} }
            return .success(done("[]"))
        }
        await client.send(modern("tools/call", #""name":"list_windows","arguments":{"pid":1}"#, id: 1))
        await client.send(modern("tools/call", #""name":"list_windows","arguments":{"pid":2}"#, id: 2))
        await client.send(modern("tools/list", id: 3))
        #expect(client.ids == [3])
        firstMayEnd.continuation.finish()
        await client.end()
        #expect(client.ids == [3, 1, 2])
    }

    @Test func testACancelledCallHasNoAnswer() async {
        let (firstRuns, firstRunsNow) = AsyncStream.makeStream(of: Never.self)
        let firstMayEnd = AsyncStream.makeStream(of: Never.self)
        let asked = Mutex<[String]>([])
        let client = TestClient { request in
            asked.withLock { $0 += request.args.suffix(1) }
            if request.args.contains("1") {
                firstRunsNow.finish()
                for await _ in firstMayEnd.stream {}
            }
            return .success(done("[]"))
        }
        for id in 1 ... 3 { await client.send(modern("tools/call", #""name":"list_windows","arguments":{"pid":\#(id)}"#, id: id)) }
        for await _ in firstRuns {}
        for id in 1 ... 2 { await client.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":\#(id),"reason":"x"}}"#) }
        firstMayEnd.continuation.finish()
        await client.end()
        #expect(client.ids == [3])
        #expect(asked.withLock { $0 } == ["1", "3"]) // The one that waited never reached MarSpace
        await client.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#) // Too late: nothing happens
        #expect(client.ids == [3])
    }

    /// Two answers with one id: the client couldn't tell them apart
    @Test func testAnIdIsOpenOnce() async {
        let mayEnd = AsyncStream.makeStream(of: Never.self)
        let client = TestClient { _ in
            for await _ in mayEnd.stream {}
            return .success(done("[]"))
        }
        await client.send(modern("tools/call", #""name":"list_windows""#))
        await client.send(modern("tools/call", #""name":"list_apps""#))
        #expect(client.answers.map { $0["error"]?["code"] } == [-32600])
        mayEnd.continuation.finish()
        await client.end()
        #expect(client.answers.count == 2)
    }

    // MARK: - Lines

    @Test func testLinesAreSplitAtTheLineFeedOnly() {
        var splitter = LineSplitter()
        #expect(splitter.add(Data("a\u{2028}b\u{85}".utf8)).isEmpty)
        #expect(splitter.add(Data("c\n\n{}\nrest".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["a\u{2028}b\u{85}c", "{}"])
        #expect(splitter.add(Data("\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["rest"])
    }

    /// In the middle of a character too, as a pipe does it
    @Test func testAMessageArrivesInPieces() {
        var splitter = LineSplitter()
        let lines = Array("é🪟\nü\n".utf8).flatMap { splitter.add(Data([$0])) }
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["é🪟", "ü"])
    }

    @Test func testAMessageIsOneLine() throws {
        let json: Json = ["a": "\n\r\u{2028}/", "b": [1, .double(1.5), true, .null, .int(.max)]]
        #expect(!json.line.contains(UInt8(ascii: "\n")))
        #expect(!json.line.contains(UInt8(ascii: "\r")))
        #expect(try Json(parsing: json.line) == json)
    }
}

// MARK: - The client

private final class TestClient: Sendable {
    private let received: Received
    private let server: McpServer

    init(_ ask: @escaping AskApp) {
        let received = Received()
        self.received = received
        server = McpServer(ask: ask) { received.add($0) }
    }

    var answers: [Json] { received.all }
    var ids: [Json?] { answers.map { $0["id"] } }

    func send(_ line: String) async { await server.receive(Data(line.utf8)) }

    /// After all calls
    func end() async { await server.callsDidRun() }
}

private final class Received: Sendable {
    private let answers = Mutex<[Json]>([])
    var all: [Json] { answers.withLock { $0 } }
    func add(_ answer: Json) { answers.withLock { $0.append(answer) } }
}

private func answers(_ lines: String..., ask: @escaping AskApp = { _ in .failure(AppFailure("not asked", reason: "")) }) async -> [Json] {
    let client = TestClient(ask)
    for line in lines { await client.send(line) }
    await client.end()
    return client.answers
}

private func modernMeta(_ params: String = "") -> String {
    #"{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"# +
        #""io.modelcontextprotocol/clientInfo":{"name":"test","version":"1"}}\#(params.isEmpty ? "" : ",")\#(params)}"#
}

private func modern(_ method: String, _ params: String = "", id: Int = 1) -> String {
    #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)","params":\#(modernMeta(params))}"#
}

private let handshake =
    #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#

private func done(_ stdout: String) -> ServerAnswer { ServerAnswer(exitCode: 0, stdout: stdout, serverVersionAndHash: "9.9.9", agent: .done) }
private func refused(_ reason: String) -> ServerAnswer { ServerAnswer(exitCode: 2, stderr: reason, serverVersionAndHash: "", agent: .refused) }

extension Json: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
}
