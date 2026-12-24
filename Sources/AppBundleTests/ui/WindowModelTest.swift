@testable import AppBundle
import AppKit
import Common
import Testing

/// Where the user is in the window, and where its parts stand
@MainActor
@Suite(.serializedGlobally)
struct WindowModelTest {
    private let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: Workspace.get(byName: "b").rootTilingContainer)
        Desk.shared.takePicture()
    }

    private var picture: DeskPicture { Desk.shared.picture }

    @Test func testBackIsOneStep() {
        let model = WindowModel()
        #expect(model.closeTo(picture) == nil)
        model.comeCloser(to: "b")
        assertEquals(model.closeTo(picture)?.name, "b")
        model.stepBack()
        #expect(model.closeTo(picture) == nil)
        model.go(to: .rules)
        model.stepBack()
        assertEquals(model.place, .workspaces)
    }

    /// What is open beside the keyboard is a step of its own
    @Test func testBackClosesTheKeyFirst() {
        let model = WindowModel()
        model.go(to: .shortcuts)
        #expect(!model.isClose(picture))
        model.keyboard.press(.a)
        #expect(model.isClose(picture))
        model.stepBack()
        #expect(!model.isClose(picture))
        assertEquals(model.place, .shortcuts)
        model.stepBack()
        assertEquals(model.place, .workspaces)
    }

    /// Its changes are seen on a workspace that is on the screen
    @Test func testLookIsCloseToTheFocusedWorkspace() {
        let model = WindowModel()
        model.comeCloser(to: "b")
        model.go(to: .look)
        assertEquals(model.closeTo(picture)?.name, "a")
        #expect(model.open(picture) == nil)
    }

    /// An empty workspace that nothing keeps is gone with the next session
    @Test func testAWorkspaceThatIsGoneWhileItIsOpen() {
        let model = WindowModel()
        model.comeCloser(to: "b")
        #expect(model.closeTo(DeskPicture(monitors: picture.monitors, workspaces: picture.workspaces.filter { $0.name != "b" })) == nil)
    }

    /// Without the window nobody pays for them
    @Test func testThePlacesOfAllWindowsAreThereWithTheWindow() {
        func places() -> Int? { picture.workspaces.first { $0.name == "b" }?.places?.count }
        #expect(places() == nil)
        do {
            let model = WindowModel()
            assertEquals(places(), 1)
            withExtendedLifetime(model) {}
        }
        Desk.shared.takePicture()
        #expect(places() == nil)
    }

    /// Also on a display on its side, and in the smallest window
    @Test(arguments: [CGSize(width: 1040, height: 700), CGSize(width: 1280, height: 860), CGSize(width: 2400, height: 1300)])
    func testAWorkspaceFromCloseByAndItsColumnFitIntoTheWindow(window: CGSize) throws {
        let geometry = WindowGeometry(size: window)
        for monitor in [CGSize(width: 1728, height: 1079), CGSize(width: 1080, height: 1895), CGSize(width: 3440, height: 1415)] {
            let screen = try #require(geometry.closeUp(of: MonitorPicture(name: "", size: monitor)))
            #expect(abs(screen.width / screen.height - monitor.width / monitor.height) < 0.001)
            let withColumn = CGRect(x: screen.minX, y: screen.minY, width: screen.width + WindowGeometry.margin + WindowGeometry.column, height: screen.height)
            let room = CGRect(x: 0, y: WindowGeometry.bar, width: window.width, height: window.height - WindowGeometry.bar)
            #expect(room.insetBy(dx: WindowGeometry.margin - 0.01, dy: WindowGeometry.margin - 0.01).contains(withColumn), "\(withColumn) in \(window)")
        }
        #expect(geometry.closeUp(of: MonitorPicture(name: "")) == nil) // A monitor that is just being plugged in
    }
}
