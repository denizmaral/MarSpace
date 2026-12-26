@testable import AppBundle
import Common
import CoreGraphics
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TreeNodeTest {
    /// The containers of a workspace are created by the first one who reads them, e.g. the panel in every session: the focus
    /// of the workspace went to its first window, not to the last one used
    @Test(arguments: [true, false])
    func testAContainerThatIsCreatedByReadingItDoesntTakeTheFocus(isFloating: Bool) {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: name)
        for id in 1 ... 3 {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: isFloating ? workspace.floatingWindowsContainer : workspace.rootTilingContainer)
        }
        _ = (workspace.rootTilingContainer, workspace.floatingWindowsContainer, workspace.macOsNativeFullscreenWindowsContainer)
        assertEquals(workspace.toLiveFocus().windowOrNil?.windowId, 3)
        TestWindow.new(id: 4, parent: isFloating ? workspace.rootTilingContainer : workspace.floatingWindowsContainer)
        assertEquals(workspace.toLiveFocus().windowOrNil?.windowId, 4)
    }

    /// Only the containers of a workspace are created by reading them. A container in the tiling tree is the most recent child
    /// when it's bound, with or without windows
    @Test func testANewTilingContainerIsTheMostRecentChild() {
        setUpWorkspacesForTests()
        let root = Workspace.get(byName: name).rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        #expect(root.mostRecentChild === column)
    }

    /// A new workspace is empty, and the most recent one of its monitor (`workspaceToShowInstead` picks by that)
    @Test func testANewWorkspaceIsTheMostRecentOfItsMonitor() throws {
        setUpWorkspacesForTests()
        TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let empty = Workspace.get(byName: "b")
        let container = try #require(empty.parent as? WorkspacesContainer)
        #expect(container.mostRecentChild === empty)
        TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        #expect(container.mostRecentChild === Workspace.get(byName: "a"))
        _ = (empty.rootTilingContainer, empty.floatingWindowsContainer) // Read, not used
        #expect(container.mostRecentChild === Workspace.get(byName: "a"))
    }

    init() { setUpWorkspacesForTests() }

    @Test func testChildParentCyclicReferenceMemoryLeak() {
        let workspace = Workspace.get(byName: name) // Don't cache root node
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        #expect(window.parent != nil)
        workspace.rootTilingContainer.unbindFromParent()
        #expect(window.parent == nil)
    }

    @Test func testIsEffectivelyEmpty() {
        let workspace = Workspace.get(byName: name)

        #expect(workspace.isEffectivelyEmpty)
        weak let window: TestWindow? = .new(id: 1, parent: workspace.rootTilingContainer)
        #expect(window != nil)
        #expect(!workspace.isEffectivelyEmpty)
        window!.unbindFromParent()
        #expect(workspace.isEffectivelyEmpty)

        // Don't save to local variable
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(!workspace.isEffectivelyEmpty)
    }

    @Test func testBindWeightAuto_skipsTombstones() {
        let root = Workspace.get(byName: name).rootTilingContainer
        TestWindow.new(id: 1, parent: root, adaptiveWeight: 2)
        TestWindow.new(id: 2, parent: root, adaptiveWeight: 10).lifeStatus = .onHiddenSpace
        TestWindow.new(id: 3, parent: root, adaptiveWeight: 4)
        TilingContainer.newVTiles(parent: root, adaptiveWeight: 20).lifeStatus = .deadOrInvisible

        let window = TestWindow.new(id: 4, parent: root, adaptiveWeight: WEIGHT_AUTO)
        assertEquals(window.getWeight(root.orientation), 3) // (2 + 4) / 2
    }

    @Test func testBindWeightAuto_onlyTombstoneSiblings() {
        let root = Workspace.get(byName: name).rootTilingContainer
        TestWindow.new(id: 1, parent: root, adaptiveWeight: 10).lifeStatus = .dead

        let window = TestWindow.new(id: 2, parent: root, adaptiveWeight: WEIGHT_AUTO)
        assertEquals(window.getWeight(root.orientation), 1)
    }

    @Test func testNormalizeContainers_dontRemoveRoot() {
        let workspace = Workspace.get(byName: name)
        weak let root = workspace.rootTilingContainer
        func test() {
            #expect(root != nil)
            #expect(root!.isEffectivelyEmpty)
            workspace.normalizeContainers()
            #expect(root != nil)
        }
        test()

        config.enableNormalizationFlattenContainers = true
        test()
    }

    @Test func testNormalizeContainers_singleWindowChild() {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 1, parent: $0)
            }
        }
        workspace.normalizeContainers()
        assertEquals(
            .h_tiles([.window(0), .window(1)]),
            workspace.rootTilingContainer.layoutDescription,
        )
    }

    @Test func testNormalizeContainers_rootSingleContainerChild() {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        var window3: TestWindow!
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
            window3 = TestWindow.new(id: 3, parent: $0)
        }
        window3.unbindFromParent()
        workspace.normalizeContainers()
        assertEquals(
            workspace.rootTilingContainer.layoutDescription,
            .v_tiles([.window(1), .window(2)]),
        )
    }

    /// The single child of the root was left mustBeFlattened by the previous normalization (e.g. an empty sibling was
    /// removed in the same pass). The root takes its place, and a single-child grandchild is flattened into the root
    @Test func testNormalizeContainers_rootTakesMustBeFlattenedChild() {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        var child: TilingContainer!
        workspace.rootTilingContainer.apply {
            child = TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 1, parent: $0)
                }
            }
        }
        child.lifeStatus = .mustBeFlattened
        workspace.normalizeContainers() // Binding to the root that took the lifeStatus of the child crashed
        assertEquals(workspace.rootTilingContainer.lifeStatus, .alive)
        assertEquals(workspace.rootTilingContainer.children.map(\.layoutDescription), [.window(1)])
    }

    /// The windows, the last used one first
    private func orderOfUse(_ node: TreeNode) -> [UInt64] { node.windowsMostRecentFirst.map(\.windowId.rawId) }

    /// h[1, v[2, 3, 4]] and 1 goes: the root takes the children of the column. A dialog was used last, and stays that
    @Test(arguments: [false, true])
    func testNormalizeContainers_rootKeepsTheOrderOfUse(isDialogFocused: Bool) {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let window1 = TestWindow.new(id: 1, parent: root)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let windows = (2 ... 4).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: column, adaptiveWeight: CGFloat($0)) }
        let dialog = TestWindow.new(id: 5, parent: workspace.floatingWindowsContainer)
        for window in [windows[2], windows[0], windows[1]] + (isDialogFocused ? [dialog] : []) { #expect(window.focusWindow()) }
        window1.unbindFromParent()
        let before = orderOfUse(workspace)
        assertEquals(before, isDialogFocused ? [5, 3, 2, 4] : [3, 2, 4, 5])
        workspace.normalizeContainers()
        assertEquals(root.layoutDescription, .v_tiles([.window(2), .window(3), .window(4)]))
        assertEquals(root.children.map { $0.getWeight(.v) }, [2, 3, 4])
        assertEquals(orderOfUse(workspace), before)
    }

    /// h[1, v[2, 3], 4] and 3 goes, while another window has the focus: 2 comes to the place of the column, and wasn't used
    @Test(arguments: [false, true])
    func testNormalizeContainers_aColumnThatGoesKeepsTheOrderOfUse(isDialogFocused: Bool) {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let window1 = TestWindow.new(id: 1, parent: root)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 7)
        TestWindow.new(id: 2, parent: column)
        let window3 = TestWindow.new(id: 3, parent: column)
        let window4 = TestWindow.new(id: 4, parent: root)
        let dialog = TestWindow.new(id: 5, parent: workspace.floatingWindowsContainer)
        for window in [window4, window1] + (isDialogFocused ? [dialog] : []) { #expect(window.focusWindow()) }
        window3.unbindFromParent()
        let before = orderOfUse(workspace)
        assertEquals(before, isDialogFocused ? [5, 1, 4, 2] : [1, 4, 2, 5])
        workspace.normalizeContainers()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(4)]))
        assertEquals(root.children.map { $0.getWeight(.h) }, [1, 7, 1])
        assertEquals(orderOfUse(workspace), before)
    }

    /// Its app quit while another workspace was shown
    @Test func testAWorkspaceComesBackWithTheWindowThatWasUsedLast() {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        let window1 = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let column = TilingContainer.newVTiles(parent: workspace.rootTilingContainer, adaptiveWeight: 1)
        let window2 = TestWindow.new(id: 2, parent: column)
        TestWindow.new(id: 3, parent: column)
        #expect(window2.focusWindow())
        #expect(Workspace.get(byName: "other").focusWorkspace())
        window1.unbindFromParent()
        settleWindows()
        #expect(workspace.focusWorkspace())
        assertEquals(globalFocus.windowOrNil, window2)
    }

    @Test func testNormalizeContainers_removeEffectivelyEmpty() {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                _ = TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1)
            }
        }
        assertEquals(workspace.rootTilingContainer.children.count, 1)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.children.count, 0)
    }

    @Test func testNormalizeContainers_flattenContainers() {
        let workspace = Workspace.get(byName: name) // Don't cache root node
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 1, parent: $0, adaptiveWeight: 1)
            }
        }
        workspace.normalizeContainers()
        #expect(workspace.rootTilingContainer.children.singleOrNil() is TilingContainer)

        config.enableNormalizationFlattenContainers = true
        workspace.normalizeContainers()
        #expect(workspace.rootTilingContainer.children.singleOrNil() is TestWindow)
    }

    @Test func testParentsGoUpToTheRoot() {
        let workspace = Workspace.get(byName: name)
        let container = TilingContainer.newVTiles(parent: workspace.rootTilingContainer, adaptiveWeight: 1)
        let window = TestWindow.new(id: 1, parent: container)

        let parents = window.parents
        #expect(parents.prefix(3).map { $0 as TreeNode } == [container, workspace.rootTilingContainer, workspace])
        #expect(parents.last?.parent == nil)
        #expect(window.parentsWithSelf == [window] + parents.map { $0 as TreeNode })
        #expect(workspace.rootTilingContainer.parents.first === workspace)
    }
}
