@testable import AppBundle
@testable import Common
import Foundation
import Network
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

    /// A server at a path of its own, and what stops it
    private func server() -> (path: String, stop: () -> Void) {
        let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString.prefix(8)).sock").path
        let listener = startUnixSocketServer(at: path)
        return (path, {
            listener.cancel()
            try? FileManager.default.removeItem(atPath: path)
        })
    }

    /// 0: it isn't there
    private func permissions(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
    }

    /// The umask of who starts MarSpace doesn't decide who may send commands to it
    @Test func testOnlyTheUserMayConnect() async throws {
        let (path, stop) = server()
        defer { stop() }
        let deadline = ContinuousClock.now + .seconds(10)
        while permissions(path) != 0o600, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(permissions(path) == 0o600)
    }

    /// Another user can be the first to make a file at the path in /tmp
    @Test func testTheClientSendsNothingToTheServerOfAnotherUser() async throws {
        let (path, stop) = server()
        defer { stop() }
        let deadline = ContinuousClock.now + .seconds(10)
        while permissions(path) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }

        let refused = NWConnection(to: .unix(path: path), using: .tcp)
        defer { refused.cancel() }
        let error = await refused.initConnection(toServerOf: getuid() + 1).error // For somebody else, the server here is the one of another user
        guard case .customError(let message) = error else {
            Issue.record("not refused: \(String(describing: error))")
            return
        }
        #expect(message.contains(path))
        #expect(refused.state == .setup) // Never started

        let own = NWConnection(to: .unix(path: path), using: .tcp)
        defer { own.cancel() }
        let ownError = await own.initConnection().error
        #expect(ownError == nil)
    }
}
