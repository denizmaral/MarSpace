import AppKit
import Common

/// What the accessibility API says, as JSON: the record of a window, and the windows of the tests, which are such records
extension Json {
    static func newOrDieRecursive(_ value: Any?) -> Json {
        switch value {
            case let value as [String: Any?]: .object(value.mapValues(newOrDieRecursive))
            case let value as [Any?]: .array(value.map(newOrDieRecursive))
            default:
                newScalarOrNil(value)
                    ?? dieT("Can't parse \(String(describing: value)) (\(Swift.type(of: value))) to JSON")
        }
    }

    static func newScalarOrNil(_ value: Any?) -> Json? {
        switch value {
            case let value as Int64: .int(value)
            case let value as Int: .int(Int64(value))
            case let value as UInt32: .int(Int64(value))
            case let value as UInt: .int(Int64(value))
            case let value as Bool: .bool(value)
            case let value as String: .string(value)
            case nil, is NSNull: .null
            default: nil
        }
    }

    static func stringOrNull(_ str: String?) -> Json { str.map(Json.string) ?? .null }

    static func int(_ int: Int) -> Json { .int(Int64(exactly: int).orDie()) }
    static func int(_ int: UInt32) -> Json { .int(Int64(exactly: int).orDie()) }

    var rawValue: Any? {
        switch self {
            case .null: nil

            case .array(let x): x
            case .object(let x): x

            case .bool(let x): x
            case .int(let x): x
            case .double(let x): x
            case .string(let x): x
        }
    }

    var asDictOrDie: [String: Json] { asDictOrNil.orDie("\(self) is not a dict") }

    var asInt64OrNil: Int64? {
        if case .int(let value) = self { value } else { nil }
    }

    var asDictOrNil: [String: Json]? {
        if case .object(let value) = self { value } else { nil }
    }
}
