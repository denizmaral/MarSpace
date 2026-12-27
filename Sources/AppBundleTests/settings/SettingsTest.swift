@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

/// The settings compile to the config of the engine: typed actions build their commands, invalid parts are problems
@MainActor
@Suite(.serializedGlobally)
struct SettingsTest {
    /// The first one that is connected counts: a change of one keeps the others for when it isn't
    @Test func testAChangeOfOneMonitorKeepsTheOthers() {
        var assignment = Settings.MonitorAssignment(workspace: "1", monitors: [.nameMatching("BenQ"), .secondary, .main])
        assignment.replaceMonitor(at: 0, with: .number(2))
        assertEquals(assignment.monitors, [.number(2), .secondary, .main])
        assignment.removeMonitor(at: 1)
        assertEquals(assignment.monitors, [.number(2), .main])
        assignment.replaceMonitor(at: 2, with: .secondary) // Its menu was still open
        assignment.removeMonitor(at: 2)
        assertEquals(assignment.monitors, [.number(2), .main])
    }

    init() { setUpWorkspacesForTests() }

    /// A typed action builds its command without the parser: exactly the command that its command line parses to. What it
    /// prints (`marspace config`, the logs) reads back as the same command
    @Test func testTypedActionsBuildTheCommandsOfTheirCommandLines() {
        let actions: [Action] = [
            .focus(.left), .focus(.down), .move(.up), .move(.right), .joinWith(.left), .joinWith(.down),
            .cycleFocus(.next), .cycleFocus(.previous), .focusBackAndForth, .swap(.left), .swap(.up),
            .moveWindowToWorkspaceAndFollow("B"), .moveWindowToWorkspaceAndFollow("1#main"),
            .resize(.smart, .add(50)), .resize(.width, .subtract(50)), .resize(.height, .set(300)), .resize(.smartOpposite, .add(1)),
            .resizeThrough(.width, Action.SizeShare.allCases), .resizeThrough(.smart, [.full, .half]),
            .workspace("T"), .workspace("1#main"), .workspace("A+B"), .workspace("dev's"), .workspace("27\""), .workspaceBackAndForth, .toggleWorkspace("T"), .toggleWorkspace("1#main"),
            .moveWindowToWorkspace("B"), .moveWindowToWorkspace("1#main"), .moveWindowToWorkspace("a;b"), .moveWindowToWorkspace("a'\"#b"),
            .moveWorkspaceToMonitor(.next, wrapAround: false), .moveWorkspaceToMonitor(.prev, wrapAround: true),
            .layout([.tiles, .accordion]), .layout([.horizontal, .vertical]), .layout([.floating, .tiling]), .layout([.tiling]),
            .workspaceLayout([.tiling, .scrolling, .floating]), .workspaceLayout([.floating, .scrolling, .tiling]), .workspaceLayout([.scrolling]),
            .fullscreen(.marSpace), .fullscreen(.macOSNative), .enterFullscreen(.marSpace), .enterFullscreen(.macOSNative),
            .exitFullscreen(.marSpace), .exitFullscreen(.macOSNative), .pin(.toggle), .pin(.on), .pin(.off),
            .popOut(.toggle), .popOut(.on), .popOut(.off),
            .tileFloatingWindows, .flattenWorkspaceTree, .balanceSizes, .closeWindow, .closeAllWindowsButCurrent,
            .enterMode("service"), .enterMode("main"), .enterMode("it's a mode"),
            .search, .reloadSettings, .minimizeWindow, .unminimizeWindow, .focusMonitor(.next), .focusMonitor(.prev), .summonWorkspace("T"), .summonWorkspace("1#main"),
            .moveWindowToMonitor(.next, follows: false), .moveWindowToMonitor(.prev, follows: true),
        ] + MouseTarget.allCases.map(Action.moveMouse) + Action.VolumeStep.allCases.map(Action.volume)
        assertEquals(Set(actions.map(ActionKind.init)), Set(ActionKind.allCases).subtracting([.custom]))
        for action in actions {
            guard case .cmd(let built) = action.command,
                  case .cmd(let parsed) = parseCommand(action.commandLine, allowExecAndForget: true, allowEval: false)
            else {
                Issue.record("'\(action.commandLine)' isn't a command")
                continue
            }
            #expect(built.strictEquals(parsed), "\(action.commandLine)")
            // What `marspace config --get` prints is a command line too
            guard case .cmd(let described) = parseCommand(built.shellOfCommandsDescription, allowExecAndForget: true, allowEval: false) else {
                Issue.record("'\(built.shellOfCommandsDescription)' isn't a command")
                continue
            }
            #expect(built.strictEquals(described), "\(built.shellOfCommandsDescription)")
        }
        assertEquals(Action.workspace("1#main").commandLine, "workspace '1#main'") // Not a comment
        assertEquals(Action.resize(.width, .add(50)).commandLine, "resize width +50")
        assertEquals(Action.cycleFocus(.previous).commandLine, "focus --boundaries-action wrap-around-the-workspace dfs-prev")
        assertEquals(Action.moveWindowToWorkspaceAndFollow("T").commandLine, "move-node-to-workspace --focus-follows-window T")
        assertEquals(Action.move(.left).commandLine, "swap left || move --boundaries all-monitors-outer-frame left")
        guard case .failure = Action.layout([]).command else { Issue.record("A layout command without a layout"); return }
        assertEquals(Action.resizeThrough(.width, [.third, .full]).commandLine, "resize width 1/3 1/1")
        guard case .failure = Action.resizeThrough(.width, []).command else { Issue.record("No size to switch to"); return }
    }

    /// The control never offers it, but it may be saved: the limits were wider before. What is saved stays as it is
    @Test func testAValueBeyondItsLimitsCompilesToTheLimit() {
        func compiled(everyNumber value: Int) -> Config {
            var settings = Settings()
            settings.general.scrollingColumnWidth = value
            settings.general.accordionPadding = value
            settings.general.dragRearrangeDelay = value
            settings.appearance.gaps = Settings.Appearance.Gaps(
                innerHorizontal: value, innerVertical: value, outerLeft: value, outerRight: value, outerTop: value, outerBottom: value,
            )
            settings.appearance.focusBorder.width = value
            settings.appearance.focusBorder.radius = value
            return settings.compile().config
        }
        let low = compiled(everyNumber: -1)
        assertEquals(low.scrollingColumnWidth, 0.2)
        assertEquals(low.accordionPadding, 0)
        assertEquals(low.dragRearrangeDelay, .milliseconds(250))
        assertEquals(low.gaps, Gaps(inner: .init(vertical: 0, horizontal: 0), outer: .init(left: 0, bottom: 0, top: 0, right: 0)))
        assertEquals(low.focusBorder.width, 1)
        assertEquals(low.focusBorder.radius, 0)

        let high = compiled(everyNumber: 10000)
        assertEquals(high.scrollingColumnWidth, 1)
        assertEquals(high.accordionPadding, 100)
        assertEquals(high.dragRearrangeDelay, .milliseconds(2000))
        assertEquals(high.gaps, Gaps(inner: .init(vertical: 60, horizontal: 60), outer: .init(left: 60, bottom: 60, top: 60, right: 60)))
        assertEquals(high.focusBorder.width, 20)
        assertEquals(high.focusBorder.radius, 50)
    }

    @Test func testTheTrackpadDirectionCanBeReversed() {
        var settings = Settings()
        assertEquals(settings.compile().config.reversesTrackpadScrollDirection, false)
        settings.general.reverseTrackpadScrollDirection = true
        assertEquals(settings.compile().config.reversesTrackpadScrollDirection, true)
    }

    /// A custom command line is parsed: flags without a typed action, sequences, quoting
    @Test func testCustomCommandLinesAreParsed() {
        for line in ["focus --boundaries workspace left", "exec-and-forget open -a Terminal", "mode main; focus left", "workspace next"] {
            guard case .cmd(let parsed) = parseCommand(line, allowExecAndForget: true, allowEval: false),
                  case .cmd(let custom) = Action.custom(line).command
            else {
                Issue.record("'\(line)' isn't a command")
                continue
            }
            #expect(custom.strictEquals(parsed), "\(line)")
        }
        guard case .help = Action.custom("mode --help").command else { Issue.record("Not the help"); return }
    }

    /// A name that the command language refuses or reads as something else (a direction) is a problem, not a surprise
    @Test func testInvalidWorkspaceNamesAreProblems() {
        var settings = Settings()
        settings.workspaceShortcuts = .init(goTo: nil, moveWindowTo: nil)
        settings.workspaces.persistent = ["1", "Mail Box", "next"]
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [
            Settings.Shortcut(chord: KeyChord([.option], .n), actions: [.workspace("next")]),
            Settings.Shortcut(chord: KeyChord([.option], .m), actions: [.moveWindowToWorkspace("Mail Box")]),
        ])]
        let (config, problems, _) = settings.compile()
        assertEquals(problems.map(\.location), ["Workspaces › Mail Box", "Workspaces › next", "Shortcuts › main › alt-n", "Shortcuts › main › alt-m"])
        assertEquals(Array(config.persistentWorkspaces), ["1"])
        assertEquals(config.modes[mainModeId]?.bindings.count, 0)
    }

    /// A shortcut or a rule that was just added does nothing until an action is chosen: it doesn't take its keys, and the rule
    /// doesn't stop the next rules
    @Test func testAddedShortcutsAndRulesDoNothingYet() {
        var settings = Settings()
        settings.workspaceShortcuts = .init(goTo: nil, moveWindowTo: nil)
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [Settings.Shortcut(chord: KeyChord([.control, .option], .f1), actions: [])])]
        settings.windowRules = [Settings.WindowRule(), Settings.WindowRule(condition: .init(appBundleId: "com.apple.mail"), actions: [.moveWindowToWorkspace("M")])]
        let (config, problems, _) = settings.compile()
        assertEquals(problems, [])
        assertEquals(config.modes[mainModeId]?.bindings.count, 0)
        assertEquals(config.onWindowDetected.count, 1) // Only the Mail rule
    }

    /// The settings of the first launch: valid, everything a new user needs (⌃⌥ shortcuts, workspaces), in one mode
    @Test func testTheDefaults() {
        let (config, problems, _) = Settings.defaults.compile(keyForCharacter: { keyNotationToKeyCode[$0.lowercased()] })
        assertEquals(problems, [])
        assertEquals(config.modes.keys.sorted(), [mainModeId])
        assertEquals(config.modes[mainModeId]?.bindings.count, 17 + 35 + 35) // The shortcuts, going to and moving to 35 workspaces
        assertEquals(config.persistentWorkspaces.count, 35)
        let bindings = config.modes[mainModeId]?.bindings ?? [:]
        // The arrow keys, not H, J, K and L: those are workspaces like the other letters
        assertEquals(bindings["alt-ctrl-left"]?.commands.shellOfCommandsDescription, "focus --boundaries all-monitors-outer-frame left")
        // The window trades places with its neighbor. Without one it goes on to the next monitor, or takes the whole edge
        assertEquals(bindings["alt-ctrl-shift-down"]?.commands.shellOfCommandsDescription, "swap down || move --boundaries all-monitors-outer-frame down")
        assertEquals(bindings["alt-ctrl-h"]?.commands.shellOfCommandsDescription, "workspace H")
        assertEquals(bindings["alt-ctrl-shift-l"]?.commands.shellOfCommandsDescription, "move-node-to-workspace L")
    }

    @Test func testSettingsSurviveTheStorageFormat() throws {
        var settings = Settings.defaults
        settings.windowRules = [Settings.WindowRule(condition: .init(appBundleId: "com.apple.mail"), actions: [.moveWindowToWorkspace("M")])]
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        assertEquals(try PropertyListDecoder().decode(Settings.self, from: encoder.encode(settings)), settings)
    }

    @Test func testInvalidPartsAreReportedAndLeftOut() {
        var settings = Settings()
        settings.modes = [Settings.BindingMode(name: "main", shortcuts: [
            Settings.Shortcut(chord: KeyChord([.option], .h), actions: [.custom("focus nowhere")]),
            Settings.Shortcut(chord: KeyChord([.option], .j), actions: [.focus(.down)]),
        ])]
        settings.windowRules = [Settings.WindowRule(condition: .init(windowTitlePattern: "(unclosed"), actions: [.focus(.left)])]
        let (config, problems, _) = settings.compile()
        assertEquals(problems.map(\.location), ["Shortcuts › main › alt-h", "Window rules › 1"])
        assertEquals(config.modes["main"]?.bindings.keys.sorted(), ["alt-j"]) // alt-h is left out
        assertEquals(config.onWindowDetected.count, 0)
    }

    /// A shortcut that switches to a mode that doesn't exist (it was removed, the shortcut wasn't) would leave the user
    /// without any shortcut: it's a problem, shown where it is, and left out
    @Test func testSwitchingToAMissingModeIsAProblem() {
        var settings = Settings()
        settings.workspaceShortcuts = .init(goTo: nil, moveWindowTo: nil)
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [
            Settings.Shortcut(chord: KeyChord([.option], .s), actions: [.enterMode("service")]),
            Settings.Shortcut(chord: KeyChord([.option], .m), actions: [.focus(.left), .enterMode(mainModeId)]),
        ])]
        let (config, problems, _) = settings.compile()
        assertEquals(problems, [SettingsProblem(
            place: .shortcut(settings.modes[0].shortcuts.ids[0]), location: "Shortcuts › main › alt-s", message: "The 'service' mode doesn't exist",
        )])
        assertEquals(config.modes[mainModeId]?.bindings.keys.sorted(), ["alt-m"])
    }

    /// What Hyprland binds as cyclenext, focuscurrentorlast, swapwindow and movetoworkspace: actions of the window of MarSpace,
    /// run by the commands of the engine
    @Test func testFocusCyclesSwapsAndFollows() async throws {
        func run(_ action: Action) async throws {
            guard case .cmd(let command) = action.command else { throw CancellationError() }
            _ = await command.run(.defaultEnv, .emptyStdin)
        }
        let workspace = Workspace.get(byName: name)
        let windows = workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }.allLeafWindowsRecursive
        #expect(windows[2].focusWindow())

        try await run(.cycleFocus(.next)) // Around the end
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        try await run(.cycleFocus(.previous))
        assertEquals(globalFocus.windowOrNil?.windowId, 3)

        try await run(.swap(.left))
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3), .window(2)]))
        assertEquals(globalFocus.windowOrNil?.windowId, 3)

        try await run(.moveWindowToWorkspaceAndFollow("other"))
        assertEquals(globalFocus.workspace.name, "other")
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }
}
