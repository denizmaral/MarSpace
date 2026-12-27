@testable import AppBundle
@testable import Common
import Foundation
import Network
import Synchronization
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ClientServerTest {
    @Test func testSocketBytesAreTheLeastSignificantFirst() {
        #expect(UInt32(0x0403_0201).socketBytes == Data([1, 2, 3, 4]))
        #expect(UInt32(socketBytes: Data([1, 2, 3, 4])) == 0x0403_0201)
        #expect(UInt32(socketBytes: Data([9, 1, 2, 3, 4]).dropFirst()) == 0x0403_0201) // A slice: doesn't start at 0
        #expect(UInt32(socketBytes: UInt32.max.socketBytes) == .max)
    }

    @Test func testClientRequestJsonV1_decoding() {
        let data = """
            { "command": "deprecated", "args": ["foo", "bar"], "stdin": "stdin" }
            """.data(using: .utf8)!
        let expected = ClientRequest(args: ["foo", "bar"], stdin: "stdin", windowId: nil, workspace: nil)
            .with(\.windowId, nil)
            .with(\.workspace, nil)
        assertSucc(ClientRequest.decodeJson(data), expected)
    }

    @Test func testClientRequestJsonV2_decoding() {
        let data = """
            { "args": ["foo", "bar"], "stdin": "stdin" }
            """.data(using: .utf8)!
        let expected = ClientRequest(args: ["foo", "bar"], stdin: "stdin", windowId: nil, workspace: nil)
            .with(\.windowId, nil)
            .with(\.workspace, nil)
        assertSucc(ClientRequest.decodeJson(data), expected)
    }

    @Test func testClientRequestJsonV3_decoding() {
        let data = """
            { "args": ["foo", "bar"], "stdin": "stdin", "windowId": null, "workspace": null }
            """.data(using: .utf8)!
        let expected = ClientRequest(args: ["foo", "bar"], stdin: "stdin", windowId: nil, workspace: nil)
        assertSucc(ClientRequest.decodeJson(data), expected)
    }

    @Test func testClientRequestJsonV3_decoding2() {
        let data = """
            { "args": ["foo", "bar"], "stdin": "stdin", "windowId": 1, "workspace": "foo" }
            """.data(using: .utf8)!
        let expected = ClientRequest(args: ["foo", "bar"], stdin: "stdin", windowId: 1, workspace: "foo")
        assertSucc(ClientRequest.decodeJson(data), expected)
    }

    @Test func testClientRequestJsonV9999_decoding() {
        let data = """
            { "args": ["foo", "bar"], "stdin": "stdin", "yet another future field": 1 }
            """.data(using: .utf8)!
        assertSucc(ClientRequest.decodeJson(data))
    }

    @Test func testClientRequestJsonCompatibility_encoding() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let testData = [
            (ClientRequest(args: ["args"], stdin: "stdin", windowId: 0, workspace: "foo"), """
                {"args":["args"],"stdin":"stdin","windowId":0,"workspace":"foo"}
                """),
            (ClientRequest(args: ["args"], stdin: "stdin", windowId: nil, workspace: nil), """
                {"args":["args"],"stdin":"stdin","windowId":null,"workspace":null}
                """),
        ]
        for (req, expectedJson) in testData {
            let data = try! encoder.encode(req)
            let str = String.init(data: data, encoding: .utf8)!
            assertEquals(str, expectedJson)
        }
    }

    @Test func testServerEventEncoding() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let testData: [(ServerEvent, String)] = [
            (.focusChanged(windowId: 123, workspace: "1"),
             #"{"_event":"focus-changed","windowId":123,"workspace":"1"}"#),

            (.focusedMonitorChanged(workspace: "2", monitorId_oneBased: 1),
             #"{"_event":"focused-monitor-changed","monitorId":1,"workspace":"2"}"#),

            (.workspaceChanged(workspace: "2", prevWorkspace: "1"),
             #"{"_event":"focused-workspace-changed","prevWorkspace":"1","workspace":"2"}"#),

            (.modeChanged(mode: "resize"),
             #"{"_event":"mode-changed","mode":"resize"}"#),

            (.windowDetected(windowId: 456, workspace: "1", appBundleId: "com.example", appName: "Example"),
             #"{"_event":"window-detected","appBundleId":"com.example","appName":"Example","windowId":456,"workspace":"1"}"#),

            (.bindingTriggered(mode: "main", binding: "alt-h"),
             #"{"_event":"binding-triggered","binding":"alt-h","mode":"main"}"#),
        ]
        for (event, expectedJson) in testData {
            let data = try! encoder.encode(event)
            let str = String(data: data, encoding: .utf8)!
            assertEquals(str, expectedJson)
        }
    }

    @Test func testServerEventDecoding() {
        let testData: [(String, ServerEventType)] = [
            (#"{"_event":"focus-changed","windowId":123,"workspace":"1","monitorId":1}"#, .focusChanged),
            (#"{"_event":"focused-monitor-changed","workspace":"2","monitorId":1}"#, .focusedMonitorChanged),
            (#"{"_event":"focused-workspace-changed","workspace":"2","prevWorkspace":"1"}"#, .workspaceChanged),
            (#"{"_event":"mode-changed","mode":"resize"}"#, .modeChanged),
            (#"{"_event":"window-detected","windowId":456}"#, .windowDetected),
            (#"{"_event":"binding-triggered","mode":"main","binding":"alt-h"}"#, .bindingTriggered),
        ]
        for (json, expectedEventType) in testData {
            let data = json.data(using: .utf8)!
            let event = try! JSONDecoder().decode(ServerEvent.self, from: data)
            assertEquals(event.eventType, expectedEventType)
        }
    }

    /// A folder with the paths of servers, like /tmp
    @MainActor
    private final class Place {
        let folder = FileManager.default.temporaryDirectory.appending(path: String(UUID().uuidString.prefix(8)))
        var path: String { folder.appending(path: "m.sock").path }
        private var listeners: [NWListener] = []

        init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }

        func remove() {
            for listener in listeners { listener.cancel() }
            try? FileManager.default.removeItem(at: folder)
        }

        @discardableResult
        func start() -> NWListener {
            let listener = startUnixSocketServer(at: path)
            listeners.append(listener)
            return listener
        }

        /// It listens at its path, and the folder that it began in is gone
        func startAndWait() async throws -> NWListener {
            let before = Self.inode(path)
            let listener = start()
            try await ClientServerTest.wait { Self.inode(path) != before && files == ["m.sock"] }
            return listener
        }

        var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

        nonisolated static func inode(_ path: String) -> Int? { attribute(.systemFileNumber, path) }
        /// nil: there is no file
        nonisolated static func permissions(_ path: String) -> Int? { attribute(.posixPermissions, path) }

        private nonisolated static func attribute(_ key: FileAttributeKey, _ path: String) -> Int? {
            ((try? FileManager.default.attributesOfItem(atPath: path))?[key] as? NSNumber)?.intValue
        }
    }

    fileprivate static func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The umask of who starts MarSpace doesn't decide who may send commands to it, not even for a moment
    @Test func testOnlyTheUserMayConnectFromTheBeginning() async throws {
        for _ in 0 ..< 20 {
            let place = try Place()
            defer { place.remove() }
            let path = place.path
            let first = Task.detached { () -> Int? in // Looks without a pause
                let deadline = ContinuousClock.now + .seconds(10)
                while ContinuousClock.now < deadline { if let permissions = Place.permissions(path) { return permissions } }
                return nil
            }
            place.start()
            let permissions = await first.value
            #expect(permissions == 0o600)
        }
    }

    /// An update starts the new version while the old one may still be ending
    @Test func testTheNextServerTakesThePlaceOfTheOneBefore() async throws {
        let place = try Place()
        defer { place.remove() }
        let path = place.path
        let old = try await place.startAndWait()
        let gaps = Task.detached { () -> Int in
            var gaps = 0
            while !Task.isCancelled { if Place.inode(path) == nil { gaps += 1 } }
            return gaps
        }
        try await Task.sleep(for: .milliseconds(20))
        _ = try await place.startAndWait()
        gaps.cancel()
        let count = await gaps.value
        #expect(count == 0) // Somebody else could make the file then

        old.cancel()
        try await Self.wait { old.state == .cancelled }
        let connection = try await ServerConnection.open(at: path).get()
        connection.close()
        #expect(place.files == ["m.sock"])
    }

    /// As with a file of another user in /tmp. A folder can't be replaced by a file either
    @Test func testNothingListensWithoutThePath() async throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createDirectory(atPath: place.path, withIntermediateDirectories: false)
        let listener = place.start()
        try await Self.wait { listener.state == .cancelled && place.files == ["m.sock"] }
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).isEmpty)
    }

    /// Another user can be the first to make a file at the path in /tmp
    @Test func testTheClientDoesntConnectToTheServerOfAnotherUser() async throws {
        let place = try Place()
        defer { place.remove() }
        let server = try await place.startAndWait()
        let connections = Mutex(0)
        server.newConnectionHandler = { connection in
            connections.withLock { $0 += 1 }
            connection.cancel()
        }
        let refused = await ServerConnection.open(at: place.path, ofUser: getuid() + 1) // For somebody else, the server here is the one of another user
        guard case .failure(.refused(let message)) = refused else {
            Issue.record("not refused: \(refused)")
            return
        }
        #expect(message.contains(place.path))
        _ = await ServerConnection.open(at: place.path) // The connections come in their order: this one is the first
        #expect(connections.withLock { $0 } == 1)
    }

    /// The file is the user's, what listens isn't. Here it's a link of the user to a socket of macOS
    @Test func testTheClientAsksWhoIsAtTheOtherEnd() async throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createSymbolicLink(atPath: place.path, withDestinationPath: "/var/run/mDNSResponder")
        let refused = await ServerConnection.open(at: place.path)
        guard case .failure(.refused(let message)) = refused else {
            Issue.record("not refused: \(refused)")
            return
        }
        #expect(message.contains("belongs to another user"))
    }

    /// The older one has to be restarted: MarSpace after its update, or a `marspace mcp` that was there before it
    @Test(arguments: [(SOCKET_PROTOCOL_VERSION + 1, ServerConnection.clientIsOlder), (SOCKET_PROTOCOL_VERSION - 1, ServerConnection.serverIsOlder)])
    func testTheClientSaysWhichOneIsOlder(serverVersion: UInt32, text: String) async throws {
        let place = try Place()
        defer { place.remove() }
        let server = try await place.startAndWait()
        server.newConnectionHandler = { connection in
            Task.startUnstructured {
                defer { connection.cancel() }
                connection.start(queue: .global())
                #expect((try? await connection.readUInt32().get()) == SOCKET_PROTOCOL_VERSION)
                #expect(await connection.writeUInt32(serverVersion).error == nil)
            }
        }
        let refused = await ServerConnection.open(at: place.path)
        guard case .failure(.refused(let message)) = refused else {
            Issue.record("not refused: \(refused)")
            return
        }
        #expect(message.contains("Server SOCKET_PROTOCOL_VERSION: \(serverVersion)"))
        #expect(message.contains(text))
    }

    /// Another user can make it a moment after the look. The error is the one of macOS: it's what `marspace` says while MarSpace isn't running
    @Test func testTheClientDoesntConnectWhereNoFileIs() async throws {
        let place = try Place()
        defer { place.remove() }
        #expect(await errorOfOpening(place) == .ENOENT)
    }

    /// Who its owner is can't be told: the folder can't be opened
    @Test func testTheClientDoesntConnectToAnUnknownOwner() async throws {
        let place = try Place()
        defer { place.remove() }
        _ = try await place.startAndWait()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: place.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.folder.path) }
        #expect(await errorOfOpening(place) == .EACCES)
    }

    /// It ended without removing its socket
    @Test func testNoConnectionToAServerThatIsGone() async throws {
        let place = try Place()
        defer { place.remove() }
        let server = try await place.startAndWait()
        server.cancel()
        try await Self.wait { server.state == .cancelled }
        #expect(await errorOfOpening(place) == .ECONNREFUSED)
    }

    /// The debug app turns the installed one off while it runs. Only that none is running needs no word
    @Test func testWhyTheInstalledAppIsNotTurnedOff() async throws {
        let place = try Place()
        defer { place.remove() }
        #expect(await whyNotTurned(.off, serverAt: place.path) == nil)
        let server = try await place.startAndWait()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: place.folder.path)
        #expect(await whyNotTurned(.off, serverAt: place.path) == POSIXError(.EACCES).localizedDescription)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.folder.path)
        server.cancel()
        try await Self.wait { server.state == .cancelled }
        #expect(await whyNotTurned(.off, serverAt: place.path) == nil)
    }

    private func errorOfOpening(_ place: Place) async -> POSIXErrorCode? {
        if case .failure(.system(let error)) = await ServerConnection.open(at: place.path) { error.code } else { nil }
    }

    /// The whole way of a request: the client, the socket and the answer
    @Test func testARequestIsAnswered() async throws {
        setUpWorkspacesForTests()
        let place = try Place()
        defer { place.remove() }
        _ = try await place.startAndWait()
        let connection = try await ServerConnection.open(at: place.path).get()
        defer { connection.close() }
        let count = try await connection.answer(to: request(["list-windows", "--all", "--count"])).get()
        #expect((count.exitCode, count.stdout, count.stderr, count.serverVersionAndHash) == (0, "0", "", versionAndHash))
        let refused = try await connection.answer(to: request(["foo"])).get() // The same connection
        #expect((refused.exitCode, refused.stderr) == (2, "Unrecognized subcommand 'foo'"))

        #expect(await connection.send(request(["subscribe", "focus-changed"])).error == nil)
        let event = try await JSONDecoder().decode(ServerEvent.self, from: connection.nextMessage().get())
        #expect(event.eventType == .focusChanged)
    }

    private func request(_ args: [String]) -> ClientRequest { ClientRequest(args: args, stdin: "", windowId: nil, workspace: nil) }
}
