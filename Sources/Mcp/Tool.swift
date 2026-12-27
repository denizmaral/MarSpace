import Common
import Foundation

/// A command as agents see it. All of it comes from the declaration of the command (`AgentCall`)
struct Tool {
    let call: AgentCall

    /// In the order of the commands, always the same
    static let all: [Tool] = AgentCall.all.map(Tool.init)

    static func named(_ name: String) -> Tool? { all.first { $0.name == name } }

    var name: String { call.command.rawValue.replacing("-", with: "_") }

    var json: Json {
        var fields: [String: Json] = [
            "name": .string(name),
            "description": .string(([call.purpose] + call.rules).joined(separator: " ")),
            "inputSchema": inputSchema,
            "annotations": call.command.agentUse.annotations,
        ]
        fields["outputSchema"] = call.objects?.schemaOfList
        return .object(fields)
    }

    private var inputSchema: Json {
        let properties = call.arguments.map { argument -> (String, Json) in
            guard case .object(var schema) = argument.form.schema else { return (argument.property, argument.form.schema) }
            schema["description"] = .string(argument.description)
            return (argument.property, .object(schema))
        }
        var fields: [String: Json] = ["type": .string("object"), "additionalProperties": .bool(false)]
        if !properties.isEmpty { fields["properties"] = .object(Dictionary(uniqueKeysWithValues: properties)) }
        let required = call.arguments.filter(\.isRequired).map(\.property)
        if !required.isEmpty { fields["required"] = .strings(required) }
        return .object(fields)
    }

    /// The words of the command line. Only what the schema has can be written. Everything else about the values is for the app to judge
    /// - Parameter given: the arguments of the tool
    func words(_ given: [String: Json]) -> Result<[String], Refusal> {
        if let unknown = given.keys.filter({ name in !call.arguments.contains { $0.property == name } }).min() {
            return .failure(Refusal("\(name) has no argument \(unknown.singleQuoted)"))
        }
        var words = [call.command.rawValue]
        for argument in call.arguments {
            guard let value = given[argument.property] else { continue }
            if let flag = value.everyString.first(where: \.isCliDashFlag) { // The parser would take it for one
                return .failure(Refusal("\(argument.property) can't have the value \(flag.singleQuoted): no value can begin with a dash"))
            }
            guard let written = argument.form.words(argument.word, value) else {
                return .failure(Refusal("\(argument.property) can't be \(value.text). It has to fit \(argument.form.schema.text)"))
            }
            words += written
        }
        return .success(words)
    }
}

/// Why a call didn't do what it should, for the agent and its user
struct Refusal: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

extension AgentUse {
    /// Each is written: without them, a client has to assume that a tool destroys and reaches the internet
    fileprivate var annotations: Json {
        switch self {
            case .look: hints(readOnly: true, destructive: false, idempotent: true, openWorld: false)
            case .arrange: hints(readOnly: false, destructive: false, idempotent: false, openWorld: false)
            case .close: hints(readOnly: false, destructive: true, idempotent: false, openWorld: false)
            case .shortcuts: hints(readOnly: false, destructive: true, idempotent: false, openWorld: true)
            case .listen, .never: die("It's no tool: \(self)")
        }
    }

    private func hints(readOnly: Bool, destructive: Bool, idempotent: Bool, openWorld: Bool) -> Json {
        ["readOnlyHint": .bool(readOnly), "destructiveHint": .bool(destructive), "idempotentHint": .bool(idempotent), "openWorldHint": .bool(openWorld)]
    }
}

extension Json {
    /// Those in a list or an object too
    fileprivate var everyString: [String] {
        switch self {
            case .string(let text): [text]
            case .array(let values): values.flatMap(\.everyString)
            case .object(let fields): fields.sorted { $0.key < $1.key }.flatMap { $0.value.everyString }
            case .null, .bool, .int, .double: []
        }
    }
}

extension ArgForm {
    fileprivate var schema: Json {
        switch self {
            case .flag, .flagOrNo: ["type": .string("boolean")]
            case .value(let form): form.schema
        }
    }

    /// - Returns: nil if the value doesn't fit the schema
    fileprivate func words(_ word: String, _ value: Json) -> [String]? {
        switch (self, value) {
            case (.flag, .bool(let isOn)): isOn ? [word] : []
            case (.flagOrNo, .bool(let isOn)): isOn ? [word] : [word, "no"]
            case (.flag, _), (.flagOrNo, _): nil
            case (.value(let form), _): form.words(value).map { [word] + $0 }
        }
    }
}

extension ValueForm {
    var schema: Json {
        switch self {
            case .text, .workspaceName: return ["type": .string("string")]
            case .integer(nil): return ["type": .string("integer")]
            case .integer(let range?): return ["type": .string("integer"), "minimum": .int(Int64(range.lowerBound)), "maximum": .int(Int64(range.upperBound))]
            case .oneOf(let words, nil): return ["type": .string("string"), "enum": .strings(words)]
            case .oneOf(let words, let other?): return ["anyOf": [["type": .string("string"), "enum": .strings(words)], other.schema]]
            case .list(let element): return ["type": .string("array"), "items": element.schema, "minItems": .int(1)]
            case .word(let word, let value):
                return ["type": .string("object"), "properties": [word: value.schema], "required": [.string(word)], "additionalProperties": .bool(false)]
        }
    }

    /// - Returns: nil if the value doesn't fit the schema
    func words(_ value: Json) -> [String]? {
        switch (self, value) {
            case (.text, .string(let text)), (.workspaceName, .string(let text)): [text]
            case (.integer(let range), .int(let number)): Int(exactly: number).flatMap { range?.contains($0) ?? true ? [String($0)] : nil }
            case (.oneOf(let words, let other), _): value.string.flatMap { words.contains($0) ? [$0] : nil } ?? other?.words(value)
            case (.list(let element), .array(let values)):
                values.isEmpty ? nil : values.reduce(into: [String]?([])) { all, value in all = all.flatMap { all in element.words(value).map { all + $0 } } }
            case (.word(let word, let form), .object(let fields)): fields.count == 1 ? fields[word].flatMap(form.words).map { [word] + $0 } : nil
            case (.text, _), (.workspaceName, _), (.integer, _), (.list, _), (.word, _): nil
        }
    }
}
