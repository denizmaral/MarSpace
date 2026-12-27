@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

/// The catalog of the settings: each one has a control, and a control writes its own setting
@MainActor
@Suite(.serializedGlobally)
struct SettingItemTest {
    init() { setUpWorkspacesForTests() }

    /// Every optional value is there, so that every field is encoded
    private let settings = {
        var settings = Settings.defaults
        settings.general.trackpadScrollModifier = .option
        return settings
    }()

    /// A new field of the settings without a control fails here, and so does a control that writes the setting of another one
    @Test func testEverySettingHasOneControl() throws {
        let before = try fields(of: settings)
        var items: [String: [SettingItem]] = [:]
        for item in SettingItem.allCases {
            var written: Set<String> = []
            for write in writes(through: item) {
                var changed = settings
                write(&changed)
                let after = try fields(of: changed)
                let differences = before.keys.filter { after[$0] != before[$0] }
                #expect(!differences.isEmpty, "\(item) writes nothing")
                written.formUnion(differences)
            }
            for field in written { items[field, default: []].append(item) }
        }
        assertEquals(before.keys.filter { items[$0] == nil }.sorted(), ["schemaVersion"]) // Not the user's
        assertEquals(items.filter { $0.value.count > 1 }.keys.sorted(), [])
    }

    /// What was chosen is shown as chosen, also what two fields say together
    @Test func testAChoiceShowsWhatWasChosen() {
        for item in SettingItem.allCases {
            let choice: SettingChoice
            switch item.control {
                case .choice(let offered), .updates(let offered), .agents(let offered): choice = offered
                default: continue
            }
            #expect(choice.chosen(settings) != nil, "\(item)")
            for index in choice.titles.indices {
                var changed = settings
                choice.choose(index, &changed)
                assertEquals(choice.chosen(changed), index)
            }
        }
    }

    @Test func testWhatDependsOnASettingIsThereWhileItIsOn() {
        var settings = settings
        settings.appearance.focusBorder.isEnabled = false
        settings.general.trackpadScrollsColumns = false
        assertEquals(SettingItem.allCases.filter { !$0.isShown(in: settings) }, [.borderColor, .borderWidth, .borderCorners, .trackpadModifier, .trackpadDirection])
        settings.appearance.focusBorder.isEnabled = true
        settings.general.trackpadScrollsColumns = true
        #expect(SettingItem.allCases.allSatisfy { $0.isShown(in: settings) })
    }

    /// Everything that the control of the item can write
    private func writes(through item: SettingItem) -> [(inout Settings) -> Void] {
        switch item.control {
            case .toggle(let isOn): [{ $0[keyPath: isOn].toggle() }]
            case .number(let value, let limits): [{ $0[keyPath: value] = another(limits, than: $0[keyPath: value]) }]
            case .sides(let sides, let limits): sides.map { side in { $0[keyPath: side.value] = another(limits, than: $0[keyPath: side.value]) } }
            case .choice(let choice), .updates(let choice), .agents(let choice): choice.titles.indices.filter { $0 != choice.chosen(settings) }.map { index in { choice.choose(index, &$0) } }
            case .placement(let placement): [{ settings in settings[keyPath: placement] = NewWindowPlacement.allCases.first { $0 != settings[keyPath: placement] }.orDie() }]
            case .color(let color): [{ $0[keyPath: color] = .solid(ARGB(0xFF01_0203)) }]
            case .persistentWorkspaces: [{ $0.workspaces.persistent.append("Mail") }]
            case .monitorAssignments: [{ $0.workspaces.monitorAssignments.append(.init(workspace: "Mail", monitors: [.main])) }]
            case .itsPlace: writes(inThePlaceOf: item)
        }
    }

    private func writes(inThePlaceOf item: SettingItem) -> [(inout Settings) -> Void] {
        switch item {
            case .shortcuts: [{ $0.modes.append(.init(name: "resize")) }]
            case .workspaceShortcuts:
                [{ $0.workspaceShortcuts.goTo = [.command] }, { $0.workspaceShortcuts.goToTogglesBack.toggle() }, { $0.workspaceShortcuts.moveWindowTo = [.command] }]
            case .windowRules: [{ $0.windowRules.append(.init(actions: [.balanceSizes])) }]
            case .automation: AutomationEvent.allCases.map { event in { $0.automation[keyPath: event.actions].append(.closeWindow) } }
            default: []
        }
    }

    private func another(_ limits: SettingLimits, than value: Int) -> Int {
        value == limits.range.lowerBound ? limits.range.upperBound : limits.range.lowerBound
    }

    /// The saved fields with their values. A list is one value
    private func fields(of settings: Settings) throws -> [String: NSObject] {
        var fields: [String: NSObject] = [:]
        func collect(_ value: Any, _ path: String) throws {
            if let dictionary = value as? [String: Any], !dictionary.isEmpty {
                for (key, value) in dictionary { try collect(value, path.isEmpty ? key : "\(path).\(key)") }
            } else {
                fields[path] = try #require(value as? NSObject)
            }
        }
        try collect(unsafe PropertyListSerialization.propertyList(from: PropertyListEncoder().encode(settings), format: nil), "")
        return fields
    }
}

/// A monitor that is chosen from the menu is found by its name again, whatever is in the name
struct MonitorNamePatternTest {
    @Test(arguments: ["Built-in Retina Display", "BenQ RD280UG", "LG HDR 4K (1)", "DELL U2720Q [2]", "C++ 27\"", "a.b*c?", "Écran"])
    func testANameAsAPattern(_ name: String) throws {
        let pattern = try CaseInsensitiveRegex.new(MonitorSelector.pattern(ofMonitorNamed: name)).get()
        #expect(name.contains(caseInsensitiveRegex: pattern))
    }
}
