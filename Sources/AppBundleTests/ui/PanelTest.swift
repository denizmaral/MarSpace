@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

/// The panel of the menu bar item: its height on the screen, the strip customized like a toolbar, what the styles show. What the mouse and the
/// keys do in it: ``PanelMouseTest``
@MainActor
@Suite(.serializedGlobally)
struct PanelTest {
    init() { setUpWorkspacesForTests() }

    // MARK: - The height

    /// The built-in display of a MacBook Pro 14" (1800×1169 points) with the Dock at the bottom: the item is in the menu
    /// bar of 40 points, the panel 2 points under it
    private let builtIn = (top: CGFloat(1127), visibleFrame: CGRect(x: 0, y: 90, width: 1800, height: 1039))

    @Test func testThePanelIsNotHigherThanTheScreenHasUnderTheItem() {
        let maxHeight = PanelFrame.maxHeight(top: builtIn.top, visibleFrame: builtIn.visibleFrame)
        #expect(maxHeight == 1029) // Down to the Dock, less the margin
        let topLeft = CGPoint(x: 1215, y: builtIn.top)
        // The content fits: the panel is as high as it. The top left corner stays under the item
        #expect(PanelFrame.frame(size: CGSize(width: 312, height: 423), topLeft: topLeft, maxHeight: maxHeight) == CGRect(x: 1215, y: 704, width: 312, height: 423))
        // It doesn't fit: the panel ends above the Dock
        let limited = PanelFrame.frame(size: CGSize(width: 312, height: 1235), topLeft: topLeft, maxHeight: maxHeight)
        #expect(limited == CGRect(x: 1215, y: 98, width: 312, height: 1029))
        #expect(limited.minY == builtIn.visibleFrame.minY + PanelFrame.bottomMargin)
        #expect(limited.maxY == topLeft.y)
    }

    /// The coordinates of a screen under or above the main one, and of one without a Dock
    @Test func testTheHeightOfThePanelOnOtherScreens() {
        // An external display of 2560×1707 above the built-in one, without a Dock: down to its bottom edge
        let above = CGRect(x: -380, y: 1169, width: 2560, height: 1667)
        #expect(PanelFrame.maxHeight(top: 1169 + 1707 - 42, visibleFrame: above) == 1657)
        // The same display below the main one: its coordinates are negative
        let below = CGRect(x: -380, y: -1707, width: 2560, height: 1667)
        #expect(PanelFrame.maxHeight(top: -42, visibleFrame: below) == 1657)
        let frame = PanelFrame.frame(size: CGSize(width: 312, height: 2000), topLeft: CGPoint(x: 100, y: -42), maxHeight: 1657)
        #expect(frame == CGRect(x: 100, y: -1699, width: 312, height: 1657))
        #expect(frame.minY == below.minY + PanelFrame.bottomMargin)
    }

    // MARK: - The place, and when it closes

    @Test func testThePanelHangsFromTheItemAndStaysOnItsScreen() {
        func x(_ itemMinX: CGFloat) -> CGPoint {
            PanelFrame.topLeft(below: CGRect(x: itemMinX, y: 1129, width: 35, height: 40), width: 312, visibleFrame: builtIn.visibleFrame)
        }
        assertEquals(x(1215), CGPoint(x: 1215, y: 1127))
        assertEquals(x(1700), CGPoint(x: 1482, y: 1127)) // 6 points beside the right edge
        assertEquals(x(0), CGPoint(x: 6, y: 1127))
    }

    /// At the launch: whatever macOS does with the item, the panel is on the screen
    @Test func testThePanelThatOpensByItselfIsUnderTheRightEndOfTheMenuBar() {
        for screen in [builtIn.visibleFrame, CGRect(x: -380, y: -1707, width: 2560, height: 1667)] {
            let topLeft = PanelFrame.topLeft(below: nil, width: PanelView.width, visibleFrame: screen)
            assertEquals(topLeft, CGPoint(x: screen.maxX - PanelView.width - 6, y: screen.maxY - 2))
            let maxHeight = PanelFrame.maxHeight(top: topLeft.y, visibleFrame: screen)
            #expect(screen.contains(PanelFrame.frame(size: CGSize(width: PanelView.width, height: 379), topLeft: topLeft, maxHeight: maxHeight)))
        }
    }

    /// System Settings takes the keyboard and the clicks while the user follows the steps there
    @Test func testThePanelStaysOnlyWhileItHasStepsToFollow() {
        func isClosed(mayControlWindows: Bool, _ procedure: WindowControlPermission.Procedure) -> Bool {
            let taken = ExitsForTest()
            PanelModel(exits: taken.exits).userLeft(.withoutTheKeyboard, mayControlWindows: mayControlWindows, procedure)
            return taken.list == [.close]
        }
        let list = WindowControlPermission.Procedure.list(allApps: nil)
        #expect(!isClosed(mayControlWindows: false, list))
        #expect(isClosed(mayControlWindows: true, list))
        #expect(isClosed(mayControlWindows: false, .dialog))
        #expect(isClosed(mayControlWindows: true, .dialog))
    }

    /// An item that isn't on any screen, or a screen that has nothing under the item: the panel still has a height
    @Test func testThePanelHasAHeightWithoutAScreen() {
        #expect(PanelFrame.maxHeight(top: 0, visibleFrame: .zero) == PanelFrame.minHeight)
        #expect(PanelFrame.maxHeight(top: 100, visibleFrame: CGRect(x: 0, y: 90, width: 1800, height: 50)) == PanelFrame.minHeight)
    }

    /// The height that the window of the panel gets: what its content asks for, once it's laid out
    private func panelHeight(_ page: PanelModel.Page = .workspaces, maxHeight: CGFloat = .infinity) -> CGFloat {
        let model = PanelModel(page: page, exits: ExitsForTest().exits)
        let host = NSHostingView(rootView: PanelWindow.content(model, maxHeight: maxHeight))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    /// Nothing scrolls on the built-in display. "The view is now too tall": with the styles open, a panel before this one was 1235 points high
    @Test func testThePanelFitsTheBuiltInDisplay() {
        let maxHeight = PanelFrame.maxHeight(top: builtIn.top, visibleFrame: builtIn.visibleFrame)
        for style in MenuBarStyle.allCases {
            withPanelDesk(style: style) {
                for page in [PanelModel.Page.workspaces, .menuBar] { #expect(panelHeight(page) <= maxHeight, "\(page) in \(style): \(panelHeight(page))") }
            }
        }
    }

    /// The details under the cards are of the style under the mouse: the panel is as high for one as for the other, its
    /// window doesn't move under the mouse
    @Test func testThePanelIsAsHighForEveryStyleUnderTheMouse() {
        let heights = MenuBarStyle.allCases.map { style in
            withPanelDesk {
                TrayMenuModel.shared.previewMenuBarStyle(style)
                defer { TrayMenuModel.shared.previewMenuBarStyle(nil) }
                return panelHeight(.menuBar)
            }
        }
        #expect(Set(heights).count == 1, "\(heights)")
    }

    /// Workspaces of the palette clicked one after the other: the first one replaces the nine workspaces with windows in
    /// the strip (two lines) by itself and the one you're on (one line). The palette didn't stay under the mouse, the
    /// second click hit the workspace above (seen in the real panel)
    @Test func testThePaletteStaysWhereItIsWhileItsWorkspacesArePicked() {
        let automatic = withPanelDesk(style: .pills) { panelHeight(.menuBar) }
        let picked = withPanelDesk(style: .pills, favorites: ["B"]) { panelHeight(.menuBar) }
        assertEquals(picked, automatic)
    }

    /// A screen that has less than the panel wants: the panel takes what there is (and scrolls between its head and its foot), in
    /// every state
    @Test func testThePanelIsNeverHigherThanItsMaxHeight() {
        withPanelDesk(style: .pills) {
            for page in [PanelModel.Page.workspaces, .menuBar] {
                assertEquals(panelHeight(page, maxHeight: 300), 300)
                // And not higher than its content on a screen that has more
                assertEquals(panelHeight(page, maxHeight: 3000), panelHeight(page))
            }
        }
    }

    // MARK: - The strip

    /// Dropped before another workspace, at the end, within the strip (reordered)
    @Test func testADroppedWorkspaceGoesWhereItIsDropped() {
        #expect(StripWell.favorites(dropping: "T", before: "X", in: ["1", "X"]) == ["1", "T", "X"])
        #expect(StripWell.favorites(dropping: "T", before: nil, in: ["1", "X"]) == ["1", "X", "T"])
        #expect(StripWell.favorites(dropping: "X", before: "1", in: ["1", "T", "X"]) == ["X", "1", "T"])
        #expect(StripWell.favorites(dropping: "1", before: nil, in: ["1", "T", "X"]) == ["T", "X", "1"])
        // Dropped before a workspace that isn't in the strip (the one shown only because it's focused): at the end
        #expect(StripWell.favorites(dropping: "T", before: "M", in: ["1", "X"]) == ["1", "X", "T"])
    }

    /// The last one dragged out: no favorites, the strip shows every workspace with windows again
    @Test func testADraggedOutWorkspaceIsGone() {
        #expect(StripWell.favorites(removing: "T", from: ["1", "T", "X"]) == ["1", "X"])
        #expect(StripWell.favorites(removing: "T", from: ["T"]) == [])
    }

    @Test func testWhatIsDraggedSurvivesTheString() {
        #expect(StripDrag(StripDrag.workspace("T").string) == .workspace("T"))
        #expect(StripDrag(StripDrag.stripWorkspace("T").string) == .stripWorkspace("T"))
        #expect(StripDrag("T") == nil) // Text dropped from another app
    }

    // MARK: - The styles

    /// Every style shows names, the ones that draw the windows or the apps say so
    @Test func testTheDetailsTellWhatAStyleShows() {
        for style in MenuBarStyle.allCases {
            #expect(style.encodings.contains(.names))
        }
        #expect(MenuBarStyle.panes.encodingsText == "names, windows, monitors")
        #expect(MenuBarStyle.workspaceApps.encodingsText == "names, apps")
        #expect(MenuBarStyle.panes.encodings.contains(.windowCount))
        #expect(MenuBarStyle.skyline.encodings.contains(.windowCount))
        #expect(!MenuBarStyle.pills.encodings.contains(.windowCount))
        #expect(MenuBarStyle.shelf.encodings.contains(.apps))
        #expect(MenuBarStyle.workspaceApps.encodings.contains(.apps))
        #expect(!MenuBarStyle.workspaceApps.encodings.contains(.monitors)) // Only the focused workspace
    }
}
