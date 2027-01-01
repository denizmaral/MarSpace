@testable import AppBundle
import AppKit
import Common
import Foundation
import HotKey
import Testing

let projectRoot: URL = {
    var url = URL(filePath: #filePath).absoluteURL
    check(FileManager.default.fileExists(atPath: url.path))
    while !FileManager.default.fileExists(atPath: url.appending(component: ".git").path) {
        url.deleteLastPathComponent()
    }
    return url
}()

var name: String { Test.current.orDie().name }

extension Trait where Self == SerializedGloballyTrait {
    // todo: make tests parallel
    static var serializedGlobally: Self { SerializedGloballyTrait() }
}

struct SerializedGloballyTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    @concurrent func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        try await runExclusively(function)
    }
}

@MainActor private var previousTestCompletion: Task<Void, Never>? = nil

// todo: that's a cool serialization trick AI came up with.
// - I need to think if I need to serialize refreshing sessions like this
// - I also need to understand how it relates to AwaitableOneTimeLatch
@MainActor private func runExclusively(_ body: @concurrent @Sendable () async throws -> Void) async throws {
    let previous = previousTestCompletion
    let (completion, completionContinuation) = AsyncStream<Never>.makeStream()
    previousTestCompletion = Task.startUnstructured { for await _ in completion {} }
    defer { completionContinuation.finish() }
    await previous?.value
    try await body()
}

@MainActor
func setUpWorkspacesForTests() {
    config = Config()
    // A test may have changed the size of the screen, or added one
    resetTestMonitors()
    for workspace in Workspace.all { workspace.home = nil }
    gcMonitors()
    MonitorNodes.forgetThoseThatAreAway()
    config.enableNormalizationFlattenContainers = false // Make layout tests more predictable
    config.enableNormalizationOppositeOrientationForNestedContainers = false // Make layout tests more predictable
    config.defaultRootContainerOrientation = .horizontal // Make default layout predictable
    config.newWindowPlacement = .i3 // Make new windows placement predictable
    config.animatesScrolling = false // The frames are where they go right away

    workspaceLayoutMemories = [:]
    resetClosedWindowsCache() // The windows of another test have the same ids
    mouseLocationForTest = .zero
    isLeftMouseButtonDownForTest.store(false, ordering: .relaxed)
    theUserDidMoreThanMovingTheMouse()
    allAppsWereAsked(isScreenLocked: false)

    // Don't create any bindings and workspaces for tests
    config.modes = [mainModeId: Mode(bindings: [:])]
    config.persistentWorkspaces = []
    // `enable off` leaves no mode
    EngineState.shared.isEnabled = true
    activeMode = mainModeId

    WindowPlacementStore.startForTest(after: nil)
    for workspace in Workspace.all {
        for child in workspace.children {
            child.unbindFromParent()
        }
    }
    // Global containers aren't part of any workspace. Tests must not see windows of previous tests
    for container: NonLeafTreeNodeObject in [macosMinimizedWindowsContainer, macosPopupWindowsContainer] {
        for child in container.children {
            child.unbindFromParent()
        }
    }
    check(Workspace.get(byName: "setUpWorkspacesForTests").focusWorkspace())
    Workspace.garbageCollectUnusedWorkspaces()
    check(globalFocus.workspace.isEffectivelyEmpty)
    check(globalFocus.workspace === Workspace.all.singleOrNil(), Workspace.all.map(\.description).joined(separator: ", "))
    check(mainMonitorInfo.setVisibleWorkspace(globalFocus.workspace))

    macosFocus = MacosFocus()
    lastWorkspaceThatLostTheFocus = nil
    TestApp.shared.focusedWindow = nil
    TestApp.shared.windows = []

    global_layoutForNextDetectedWindow = nil
    lastInvisibleWindowsNativeStateCheck = nil
    currentlyManipulatedWithMouseWindowId = nil
    WindowDrag.shared.end()
    dwindleSplitQueue = []
    dialogsWithoutTheirWindow = [:]
    completeRefreshSessionsAskedForInTests = []
    completeRefreshScopesAskedForInTests = []
}

/// The last complete refresh session, whose windows are what MarSpace knows
@MainActor
func allAppsWereAsked(isScreenLocked: Bool) {
    let blindness = BlindPeriods.Snapshot(epoch: WindowServerBlindness.shared.epoch, isBlind: isScreenLocked)
    let plan = fullSweeps.begin(.everything, now: .now) { blindness }
    _ = fullSweeps.end(plan, now: .now) { blindness }
}

extension ParsedCmd {
    var errorOrNil: String? {
        return switch self {
            case .failure(let e): e.msg
            case .cmd, .help: nil
        }
    }

    var cmdOrDie: T { cmdOrNil ?? dieT("\(self)") }
}

func testParseCommandFail(_ command: String, msg expectedMsg: String, exitCode expectedExitCode: Int32, sourceLocation: SourceLocation = #_sourceLocation) {
    let parsed = parseCommand(command)
    switch parsed {
        case .cmd(let command): Issue.record(Comment(rawValue: "\(command) isn't supposed to be parcelable"))
        case .help: die() // todo test help
        case .failure(let failure):
            assertEquals(failure, .init(expectedMsg, expectedExitCode), sourceLocation: sourceLocation)
    }
}

extension WorkspaceCmdArgs {
    init(target: WorkspaceTarget, autoBackAndForth: Bool? = nil, wrapAround: Bool? = nil) {
        self = WorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._autoBackAndForth = autoBackAndForth
        self._wrapAround = wrapAround
    }
}

extension MoveNodeToWorkspaceCmdArgs {
    init(target: WorkspaceTarget, wrapAround: Bool? = nil) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._wrapAround = wrapAround
    }

    init(workspace: String) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(.direct(.parse(workspace).getOrDie()))
    }
}

extension HotkeyBinding {
    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>) {
        let descriptionWithKeyNotation = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.init(modifiers, keyCode, commands, descriptionWithKeyNotation: descriptionWithKeyNotation)
    }
}

func parseCommand(_ raw: String) -> ParsedCmd<Shell<any Command>> { parseCommand(raw, allowExecAndForget: true, allowEval: true) }

/// Everything of the tree that a drop, the normalization and the layout can change
@MainActor
func fingerprint(_ node: TreeNode, idOffset: UInt64 = 0, ignoringRects: Bool = false) -> String {
    var parts: [String] = []
    switch node {
        case let window as Window:
            parts.append("window \(window.windowId.rawId - idOffset) \(window.lifeStatus)")
            parts.append("anchor \((window.dwindleSplitAnchor as? Window).map { $0.windowId.rawId - idOffset }.map(String.init) ?? "-")")
            parts.append("fullscreen \(window.isFullscreen) parked \(window.isParkedOffTheScreen)")
        case let container as TilingContainer:
            parts.append("\(container.orientation) \(container.layout) \(container.lifeStatus)")
            parts.append("scroll \(container.scrollOffset) \(container.lastLayoutLength.map(String.init(describing:)) ?? "-")")
        default:
            parts.append("\(type(of: node))")
    }
    if let parent = node.parent as? TilingContainer { parts.append("weight \(node.getWeight(parent.orientation))") }
    parts.append("generation \(node.bindingGeneration)")
    parts.append("most recent \(node._mruChildren.map { child in node.children.firstIndex(of: child) ?? -1 })")
    if !ignoringRects {
        parts.append("rects \(String(describing: node.lastAppliedLayoutPhysicalRect)) \(String(describing: node.lastAppliedLayoutVirtualRect))")
    }
    let children = node.children.map { fingerprint($0, idOffset: idOffset, ignoringRects: ignoringRects) }
    return "(" + parts.joined(separator: ", ") + (children.isEmpty ? "" : " [" + children.joined(separator: " ") + "]") + ")"
}
