@testable import AppBundle
import AppKit
import Common
import HotKey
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

    /// "Go to", the layout and the monitor beside a workspace, ↩ and what the search found all go this way
    @Test func testTheUserIsToldWhyNothingHappened() async throws {
        func refusal(_ action: DeskAction) async throws -> String? {
            let model = WindowModel()
            model.run(action)
            for _ in 0 ..< 100 where model.refusal == nil { try await Task.sleep(for: .milliseconds(20)) }
            return model.refusal
        }
        assertEquals(try await refusal(.moveWorkspace("a", toMonitor: MonitorPosition(topLeftCorner: CGPoint(x: 9999, y: 0)))), DeskAction.Refusal.monitorIsGone.message)
        EngineState.shared.isEnabled = false
        defer { EngineState.shared.isEnabled = true }
        assertEquals(try await refusal(.goToWorkspace("b")), DeskAction.Refusal.marSpaceIsOff.message)
        assertEquals(try await refusal(.setLayout(.scrolling, ofWorkspace: "a")), DeskAction.Refusal.marSpaceIsOff.message)
    }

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

    private func key(_ characters: String) -> WorkspaceKey { WorkspaceKey(characters: characters, []).orDie() }

    /// From the map to a workspace, along the others as one reads the map, and back
    @Test func testKeysOnTheMap() {
        let model = WindowModel()
        #expect(!model.press(.right)) // Beside what?
        #expect(!model.press(.return))
        #expect(!model.press(.workspace(key("?"))))
        #expect(model.press(.workspace(key("A"))))
        let order = MapPlan.order(picture)
        #expect(order.count > 1)
        for name in order.dropFirst(order.firstIndex(of: "a")! + 1) + order.prefix(through: order.firstIndex(of: "a")!) {
            #expect(model.press(.right))
            assertEquals(model.closeTo(picture)?.name, name)
        }
        #expect(model.press(.left))
        #expect(model.press(.escape))
        #expect(model.closeTo(picture) == nil)
        #expect(!model.press(.escape)) // macOS may have a use for it
    }

    /// Letters are typed into the search, and mean keys beside the keyboard
    @Test func testKeysElsewhere() {
        let model = WindowModel()
        model.toggleSearch()
        #expect(!model.press(.workspace(key("A"))))
        #expect(model.press(.escape))
        #expect(model.search == nil)
        model.go(to: .shortcuts)
        #expect(!model.press(.workspace(key("A"))))
        #expect(model.press(.escape))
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

    /// It may have a rule that runs once it's left
    @Test func testLeavingAPageClosesWhatIsOpenBesideIt() {
        let model = WindowModel()
        model.go(to: .rules)
        model.rules.show(.event(.startup))
        #expect(model.isClose(picture))
        model.go(to: .behavior)
        assertEquals(model.rules.open, nil)
        #expect(!model.isClose(picture))
    }

    /// From a workspace to the keys that lead to it, and to the rule of an app
    @Test func testAWorkspaceLeadsToItsKeysAndRules() throws {
        let model = WindowModel(store: SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }))
        let chord = KeyChord([.control, .option], .b)
        model.comeCloser(to: "b")
        model.show(chord)
        assertEquals(model.place, .shortcuts)
        assertEquals(model.keyboard.open, .chord(chord))
        model.rules.open("com.apple.mail", on: "b")
        let rule = try #require(model.store.settings.windowRules.lastId)
        model.show(rule: rule)
        assertEquals(model.place, .rules)
        assertEquals(model.keyboard.open, nil)
        assertEquals(model.rules.open, .rule(rule))
    }

    /// Its changes are seen on a workspace that is on the screen. For an empty one see `DeskPictureTest`
    @Test func testLookIsCloseToTheFocusedWorkspace() {
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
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
