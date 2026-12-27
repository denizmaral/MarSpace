import Foundation

/// Any JSON value: the messages of agents, and what other apps say about their windows (`newOrDieRecursive`)
public enum Json: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([Json])
    case object([String: Json])

    public subscript(_ key: String) -> Json? {
        if case .object(let fields) = self { fields[key] } else { nil }
    }

    public var string: String? { if case .string(let value) = self { value } else { nil } }

    public static func strings(_ values: [String]) -> Json { .array(values.map(Json.string)) }

    public init(parsing data: Data) throws { self = try JSONDecoder().decode(Json.self, from: data) }

    /// On one line: a line break in a string is written as `\n`
    public var line: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(self)
        } catch {
            preconditionFailure("JSON of strings, finite numbers and their containers can always be written")
        }
    }

    public var text: String { String(decoding: line, as: UTF8.self) }
}

extension Json: Codable {
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        // The most frequent types first: each that doesn't fit costs an error
        if let string = try? value.decode(String.self) {
            self = .string(string)
        } else if value.decodeNil() {
            self = .null
        } else if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? value.decode(Int64.self) {
            self = .int(int)
        } else if let double = try? value.decode(Double.self) {
            self = .double(double)
        } else if let array = try? value.decode([Json].self) {
            self = .array(array)
        } else {
            self = try .object(value.decode([String: Json].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
            case .null: try container.encodeNil()
            case .bool(let value): try container.encode(value)
            case .int(let value): try container.encode(value)
            case .double(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .object(let value): try container.encode(value)
        }
    }
}

/// Texts, numbers and `true` have no literals: their protocols are 22 symbols more that dyld looks up at every start of `marspace`, for any command
extension Json: ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(arrayLiteral elements: Json...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, Json)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }
}
