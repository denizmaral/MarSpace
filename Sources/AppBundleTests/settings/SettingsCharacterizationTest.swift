@testable import AppBundle
import Common
import Foundation
import Testing

/// The user's real settings (test-fixtures/user-settings.marspace) compile to exactly the recorded result
/// (test-fixtures/user-settings.compiled.txt): every phase of the settings architecture must keep it
/// (dev-docs/settings-architecture.md). Delete the recorded file to record it again, on purpose only
@MainActor
@Suite(.serializedGlobally)
struct SettingsCharacterizationTest {
    init() { setUpWorkspacesForTests() }

    @Test func testTheUserSettingsCompileToTheRecordedResult() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SettingsCharacterizationTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: projectRoot.appending(path: "test-fixtures/user-settings.marspace"),
            to: directory.appending(path: "Settings.marspace"),
        )
        guard case .loaded(let settings) = SettingsRepository(directory: directory).load() else {
            Issue.record("The fixture can't be read")
            return
        }
        let snapshot = try Self.snapshot(of: settings)
        let recorded = projectRoot.appending(path: "test-fixtures/user-settings.compiled.txt")
        if let expected = try? String(contentsOf: recorded, encoding: .utf8) {
            assertEquals(snapshot, expected)
        } else {
            try snapshot.write(to: recorded, atomically: true, encoding: .utf8)
            Issue.record("Recorded \(recorded.path): check it and commit it")
        }
    }

    /// Everything the engine gets, in a stable order. The keys of the workspace shortcuts are those of a US keyboard
    static func snapshot(of settings: Settings) throws -> String {
        let (config, problems, _) = settings.compile(keyForCharacter: { keyNotationToKeyCode[$0.lowercased()] })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var lines = ["problems: \(problems.map(\.description))"]
        for (mode, bindings) in config.modes.sorted(by: { $0.key < $1.key }) {
            for (key, binding) in bindings.bindings.sorted(by: { $0.key < $1.key }) {
                let keyRepeat = switch binding.keyRepeat {
                    case .never: ""
                    case .always: " (repeats)"
                    case .ofFloatingWindow: " (repeats for a floating window)"
                }
                lines.append("binding \(mode) \(key): \(binding.commands.shellOfCommandsDescription)\(keyRepeat)")
            }
        }
        for callback in config.onWindowDetected {
            let json = String(decoding: try encoder.encode(callback.debugJson), as: UTF8.self)
            lines.append("rule: \(json) check further: \(callback.checkFurtherCallbacks)")
        }
        lines += [
            "after startup: \(config.afterStartupCommand.shellOfCommandsDescription)",
            "focus changed: \(config.onFocusChanged.shellOfCommandsDescription)",
            "focused monitor changed: \(config.onFocusedMonitorChanged.shellOfCommandsDescription)",
            "mode changed: \(config.onModeChanged.shellOfCommandsDescription)",
            "gaps: inner vertical \(config.gaps.inner.vertical) horizontal \(config.gaps.inner.horizontal), outer left \(config.gaps.outer.left) bottom \(config.gaps.outer.bottom) top \(config.gaps.outer.top) right \(config.gaps.outer.right)",
            "focus border: \(config.focusBorder)",
            "persistent workspaces: \(Array(config.persistentWorkspaces))",
            "monitors: \(config.workspaceToMonitorForceAssignment.sorted(by: { $0.key < $1.key }))",
            "start at login: \(config.startAtLogin)",
            "new versions: \(config.updatePolicy)",
            "agents: \(config.agentAccess)",
            "focus follows mouse: \(config.focusFollowsMouse)",
            "new window placement: \(config.newWindowPlacement)",
            "new dialog on hidden workspace: \(config.newDialogOnHiddenWorkspace)",
            "root: \(config.defaultRootContainerLayout) \(config.defaultRootContainerOrientation)",
            "normalization: \(config.enableNormalizationFlattenContainers) \(config.enableNormalizationOppositeOrientationForNestedContainers)",
            "columns: \(config.scrollingColumnWidth) of the screen, filling it \(config.columnsFillTheScreen), focused in the middle \(config.centersFocusedColumn)",
            "accordion padding: \(config.accordionPadding)",
            "unhide hidden apps: \(config.automaticallyUnhideMacosHiddenApps)",
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}
