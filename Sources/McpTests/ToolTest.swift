@testable import Common
import Foundation
@testable import Mcp
import Testing

struct ToolTest {
    /// Seen by every agent of every user: a change is deliberate
    @Test func testTheTools() {
        #expect(Tool.all.map(\.name) == ["list_apps", "list_monitors", "list_windows", "list_workspaces"])
    }

    /// As a client gets it: the same line each time, or it couldn't keep it
    @Test func testAToolIsOneLine() throws {
        #expect(try #require(Tool.named("list_apps")).json.text == #"""
            {"annotations":{"destructiveHint":false,"idempotentHint":true,"openWorldHint":false,"readOnlyHint":true},\#
            "description":"Print the list of running applications that appears in the Dock and may have a user interface.",\#
            "inputSchema":{"additionalProperties":false,"properties":{"macos_native_hidden":{\#
            "description":"Filter results to only print hidden applications. `[no]` inverts the condition","type":"boolean"}},"type":"object"},"name":"list_apps",\#
            "outputSchema":{"properties":{"apps":{"items":{"properties":{"app-bundle-id":{"type":["string","null"]},"app-bundle-path":{"type":["string","null"]},\#
            "app-exec-path":{"type":["string","null"]},"app-name":{"type":["string","null"]},"app-pid":{"type":"integer"}},\#
            "required":["app-bundle-id","app-name","app-pid","app-exec-path","app-bundle-path"],"type":"object"},"type":"array"}},"required":["apps"],"type":"object"}}
            """#)
    }

    @Test func testTheSchemaOfATool() throws {
        let json = try #require(Tool.named("list_workspaces")).json
        #expect(json["annotations"] == ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false])
        let schema = try #require(json["inputSchema"])
        #expect(schema["type"] == "object")
        #expect(schema["additionalProperties"] == false)
        #expect(schema["properties"]?["visible"]?["type"] == "boolean")
        #expect(schema["properties"]?["visible"]?["description"]?.string?.isEmpty == false)
        #expect(schema["properties"]?["format"] == nil)
        // Claude refuses a tool that has one of them at the top
        for word in ["anyOf", "oneOf", "allOf"] { #expect(schema[word] == nil) }
    }

    /// For every tool: each argument that the schema offers gets through the parser of MarSpace, with the value that was given
    @Test(arguments: Tool.all.map(\.name)) func testWhatTheSchemaOffersIsAccepted(name: String) throws {
        let tool = try #require(Tool.named(name))
        let smallest = Dictionary(uniqueKeysWithValues: tool.call.arguments.filter(\.isRequired).map { ($0.property, $0.form.sample) })
        for given in [smallest] + tool.call.arguments.map({ smallest.merging([$0.property: $0.form.sample]) { $1 } }) {
            let words = try tool.words(given).get()
            #expect(words.first == tool.call.command.rawValue)
            #expect(tool.call.parse(Array(words.dropFirst())).cmdOrNil != nil, "\(words)")
        }
    }

    @Test func testNoIsWritten() throws {
        let tool = try #require(Tool.named("list_workspaces"))
        #expect(tool.words(["visible": false, "focused": false]) == .success(["list-workspaces", "--visible", "no"]))
    }

    @Test func testTheOutputSchemaAllowsWhatCanBeMissing() throws {
        let object = try #require(Tool.named("list_windows")?.json["outputSchema"]?["properties"]?["windows"]?["items"])
        #expect(object["properties"]?["window-id"] == ["type": "integer"])
        #expect(object["properties"]?["workspace"] == ["type": ["string", "null"]])
        #expect(object["required"] == .strings(formatVars(of: .window).map(\.rawValue)))
    }

    /// The forms of the tools that come next
    @Test(arguments: [
        (.oneOf(["up", "down"], orElse: .word("set", followedBy: .integer(0 ... 100))), "up", ["up"]),
        (.oneOf(["up", "down"], orElse: .word("set", followedBy: .integer(0 ... 100))), ["set": 40], ["set", "40"]),
        (.oneOf(["up", "down"], orElse: .word("set", followedBy: .integer(0 ... 100))), ["set": 101], nil),
        (.oneOf(["up", "down"], orElse: .word("set", followedBy: .integer(0 ... 100))), ["set": 1, "x": 1], nil),
        (.oneOf(["up", "down"]), "left", nil), (.integer(nil), -7, ["-7"]), (.list(of: .integer(nil)), [1, "2"], nil), (.text, "", [""]),
    ] as [(ValueForm, Json, [String]?)])
    func testWords(form: ValueForm, value: Json, words: [String]?) { #expect(form.words(value) == words) }

    /// Where Claude Code cuts it: 4,096 characters
    @Test func testTheInstructionsAreReadToTheEnd() { #expect(instructions.count <= 4096) }
}

extension ArgForm {
    fileprivate var sample: Json {
        switch self {
            case .flag, .flagOrNo: true
            case .value(let form): form.sample
        }
    }
}

extension ValueForm {
    fileprivate var sample: Json {
        switch self {
            case .text, .workspaceName: "1"
            case .integer(let range): .int(Int64(range?.lowerBound ?? 1))
            case .oneOf(let words, _): .string(words[0])
            case .list(let element): [element.sample]
            case .word(let word, let value): [word: value.sample]
        }
    }
}
