@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct AxWindowKindTest {
    @Test func test() throws {
        try checkAxDumpsRecursive(projectRoot.appending(path: "./axDumps"))
    }
}

func checkAxDumpsRecursive(_ dir: URL) throws {
    for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        if file.isDirectory {
            try checkAxDumpsRecursive(file)
            continue
        }
        if file.pathExtension == "md" { continue }

        let dump = try AxDump(file)
        assertEquals(
            dump.window.getWindowType(axApp: dump.app, dump.appBundleId, dump.activationPolicy, dump.windowLevel),
            AxUiElementWindowType(rawValue: dump.raw["Aero.AxUiElementWindowType"] as? String ?? dieT()),
            additionalMsg: "\(file.path()):0:0: AxUiElementWindowType doesn't match",
        )
        assertEquals(
            dump.window.isDialogHeuristic(dump.appBundleId, dump.windowLevel),
            dump.raw["Aero.AxUiElementWindowType_isDialogHeuristic"] as? Bool ?? dieT(),
            additionalMsg: "\(file.path()):0:0: AxUiElementWindowType_isDialogHeuristic doesn't match",
        )
    }
}

/// A window and its app as `debug-windows` recorded them (./axDumps in the repo root)
struct AxDump {
    let raw: [String: Any]
    let window: [String: Json]
    let app: [String: Json]
    let appBundleId: KnownBundleId?
    let windowLevel: MacOsWindowLevel?
    let activationPolicy: NSApplication.ActivationPolicy

    init(_ file: URL) throws {
        raw = try JSONSerialization.jsonObject(with: Data.init(contentsOf: file), options: [.json5Allowed]) as! [String: Any]
        window = Json.newOrDieRecursive(raw).asDictOrDie
        app = window["Aero.AXApp"]!.asDictOrDie
        appBundleId = (raw["Aero.App.appBundleId"] as? String).flatMap { KnownBundleId.init(rawValue: $0) }
        windowLevel = window["Aero.windowLevel"].map { MacOsWindowLevel.fromJson($0) ?? dieT() }
        activationPolicy = .from(string: raw["Aero.App.nsApp.activationPolicy"] as! String)
    }
}

extension [String: Json]: AxUiElementMock {
    public func get<Attr>(_ attr: Attr) -> Attr.T? where Attr: ReadableAttr {
        guard let value = self[attr.key] else {
            return isSynthetic ? dieT("\(self) doesn't contain \(attr.key)") : nil
        }
        if let value = value.rawValue {
            return attr.getter(value as AnyObject)
                ?? dieT("Value \(value) (of type \(Swift.type(of: value))) isn't convertible to \(attr.key)")
        } else {
            return nil
        }
    }

    private var isSynthetic: Bool { self[kAXAeroSynthetic] != nil }

    public func containingNativeWindowId() -> CGWindowID? { _containingNativeWindowId() }

    public func actionNames() -> [String] { (self["Aero.actionNames"]?.rawValue as? [Json] ?? []).compactMap { $0.rawValue as? String } }

    private func _containingNativeWindowId() -> CGWindowID {
        let windowId = self["Aero.windowId_native"]?.asInt64OrNil ?? dieT()
        return UInt32.init(exactly: windowId).orDie()
    }
}

extension NSApplication.ActivationPolicy {
    static func from(string: String) -> NSApplication.ActivationPolicy {
        switch string {
            case "regular": .regular
            case "accessory": .accessory
            case "prohibited": .prohibited
            default: dieT("Unknown ActivationPolicy \(string)")
        }
    }
}

extension URL {
    var isDirectory: Bool {
        (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}
