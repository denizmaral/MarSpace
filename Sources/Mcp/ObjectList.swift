import Common
import Foundation

/// What agents get from the commands that list something: an object with one field, since a revision before 2026-07-28 allows no array there
extension AeroObjKind {
    /// The name of the field, and of the resource
    var plural: String {
        switch self {
            case .app: "apps"
            case .monitor: "monitors"
            case .window: "windows"
            case .workspace: "workspaces"
        }
    }

    /// It allows fields that it doesn't name: MarSpace can be updated while this process runs
    var schemaOfList: Json {
        let variables = formatVars(of: self)
        let properties = variables.map { variable -> (String, Json) in
            let type = Json.string(variable.type.nameInSchema)
            return (variable.rawValue, ["type": variable.canBeMissing(in: self) ? [type, .string("null")] : type])
        }
        let object: Json = [
            "type": .string("object"),
            "properties": .object(Dictionary(uniqueKeysWithValues: properties)),
            "required": .strings(variables.map(\.rawValue)),
        ]
        return ["type": .string("object"), "properties": [plural: ["type": .string("array"), "items": object]], "required": [.string(plural)]]
    }

    /// - Parameter output: what the command printed
    /// - Returns: nil if it isn't a list
    func list(_ output: String) -> Json? {
        guard let data = output.data(using: .utf8), let list = try? Json(parsing: data), case .array = list else { return nil }
        return [plural: list]
    }
}

extension ValueType {
    fileprivate var nameInSchema: String {
        switch self {
            case .bool: "boolean"
            case .int: "integer"
            case .string: "string"
        }
    }
}

/// The lists that need no argument can be read as a resource too: the user attaches it, and no model has to call anything
struct Resource {
    let objects: AeroObjKind
    let tool: Tool

    static let all: [Resource] = Tool.all.compactMap { tool in tool.call.objects.map { Resource(objects: $0, tool: tool) } }

    static func at(_ uri: String) -> Resource? { all.first { $0.uri == uri } }

    var uri: String { "\(cliName)://\(objects.plural)" }

    var json: Json {
        ["uri": .string(uri), "name": .string(objects.plural), "description": .string(tool.call.purpose), "mimeType": .string(Self.mimeType)]
    }

    func contents(_ list: Json) -> Json { ["uri": .string(uri), "mimeType": .string(Self.mimeType), "text": .string(list.text)] }

    private static let mimeType = "application/json"
}
