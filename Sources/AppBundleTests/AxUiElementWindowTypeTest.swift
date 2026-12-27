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

    /// Every attribute of a window and of its buttons, one after the other, isn't answered: MarSpace says so, or it didn't need it. It never takes the window for something else
    @Test(arguments: ["finder", "calculator", "ghostty_check_for_updates_2_alert", "xcode_settings", "intellij_native_open_window"])
    func testWithoutAnAnswerAWindowIsNotTakenForSomethingElse(_ name: String) throws {
        let dump = try AxDump(projectRoot.appending(path: "axDumps/\(name).json5"))
        func facts(_ window: [String: Json]) -> Result<NewWindowFacts, NoAnswer> {
            NoAnswers.none { window.newWindowFacts(axApp: dump.app, dump.appBundleId, dump.activationPolicy, dump.windowLevel) }
        }
        let expected = try facts(dump.window).get()
        var unknown: [String] = []
        for (key, value) in dump.window where !key.hasPrefix("Aero.") {
            var silent = [(key, dump.window.merging([key: .noAnswer]) { $1 })]
            if case .object(var button) = value, button[kAXEnabledAttribute] != nil {
                button[kAXEnabledAttribute] = .noAnswer
                silent.append(("\(key).\(kAXEnabledAttribute)", dump.window.merging([key: .object(button)]) { $1 }))
            }
            for (key, window) in silent {
                switch facts(window) {
                    case .success(let facts):
                        assertEquals(facts.type, expected.type, additionalMsg: key)
                        assertEquals(facts.dialog, expected.dialog, additionalMsg: key)
                    case .failure: unknown.append(key)
                }
            }
        }
        #expect(unknown.contains(kAXSubroleAttribute))
        if name == "finder" { #expect(unknown.contains("\(kAXFullScreenButtonAttribute).\(kAXEnabledAttribute)")) }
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

extension Json {
    /// The app isn't reached when it's asked for this one
    static let noAnswer = Json.string("no answer")
}

extension [String: Json]: AxUiElementMock {
    public func ask<Attr: ReadableAttr>(_ attr: Attr) -> AxAnswer<Attr.T> {
        guard let value = self[attr.key] else {
            return isSynthetic ? dieT("\(self) doesn't contain \(attr.key)") : .noValue
        }
        if value == .noAnswer { return .noAnswer(.notReached) }
        guard let raw = value.rawValue else { return .noValue }
        if let answer = attr.getter(raw as AnyObject) { return .value(answer) }
        if case .object(["Aero.windowId_native": .noAnswer]) = value { return .noValue } // The getter asked for the id
        return dieT("Value \(value) (of type \(Swift.type(of: value))) isn't convertible to \(attr.key)")
    }

    public func askAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> AxAnswer<(First.T?, repeat (each Rest).T?)> {
        var reason: NoAnswer? = nil
        func part<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? {
            let answer = ask(attr)
            if case .noAnswer(let why) = answer { reason = why }
            return answer.value
        }
        let parts = (part(first), repeat part(each rest))
        return reason.map(AxAnswer.noAnswer) ?? .value(parts)
    }

    private var isSynthetic: Bool { self[kAXAeroSynthetic] != nil }

    public func askWindowId() -> AxAnswer<CGWindowID> {
        if self["Aero.windowId_native"] == .noAnswer { return .noAnswer(.notReached) }
        let windowId = self["Aero.windowId_native"]?.asInt64OrNil ?? dieT()
        return .value(UInt32(exactly: windowId).orDie())
    }

    public func actionNames() -> [String] { (self["Aero.actionNames"]?.rawValue as? [Json] ?? []).compactMap { $0.rawValue as? String } }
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
