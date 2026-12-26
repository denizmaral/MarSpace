@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// `resize width 1/3 1/2 2/3`: each time the next wider one, after the widest the narrowest. The screen is 1920x1080 (the layout height is 1079), no gaps
@MainActor
@Suite(.serializedGlobally)
struct ResizeThroughSharesTest {
    private let workspace: Workspace
    private var root: TilingContainer { workspace.rootTilingContainer }

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "here")
    }

    /// The length after each press, in whole pixels
    private func press(_ command: String, times: Int, _ length: () -> CGFloat?) async throws -> [CGFloat?] {
        var lengths: [CGFloat?] = []
        for _ in 0 ..< times {
            let result = try await runLightSession(.hotkeyBinding, .forceRun) { await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin) }
            assertEquals(result.stderr, [])
            lengths.append(length()?.rounded())
        }
        return lengths
    }

    // MARK: The command line

    @Test func testTheNotations() {
        func units(_ shares: (UInt, UInt)...) -> ResizeCmdArgs {
            .init(rawArgs: [], dimension: .width, units: .shares(shares.map { ResizeCmdArgs.Share($0.0, $0.1).orDie() }))
        }
        testParseSingleCommandSucc("resize width 1/3", units((1, 3)))
        testParseSingleCommandSucc("resize width 33%", units((33, 100)))
        testParseSingleCommandSucc("resize width 1/3 50% 1/1", units((1, 3), (50, 100), (1, 1)))
        testParseSingleCommandSucc("resize width 1/2 --window-id 7", units((1, 2)).with(\.windowId, 7))
    }

    @Test(arguments: ["0/3", "4/3", "1/0", "1/", "/3", "/", "1/2/3", "%", "0%", "101%", "+1/3", "1/+3", "-1/3", "1/3 0%", "٣%", "99999999999999999999/3"])
    func testWhatIsNoShare(_ args: String) {
        let wrong = args.split(separator: " ").last.orDie()
        testParseCommandFail("resize width \(args)", msg: "ERROR: Can't parse '\(wrong)'. A share is written like 1/3 or 33%. It's more than nothing, and at most the whole", exitCode: 2)
    }

    @Test(arguments: [("1/3 50", "50"), ("50 1/3", "50"), ("1/3 +50", "+50"), ("1/3 half", "half")])
    func testSharesAndPixelsArentMixed(_ args: String, _ wrong: String) {
        testParseCommandFail("resize width \(args)", msg: "ERROR: Either shares or a <number>: '\(wrong)' isn't a share like 1/3 or 33%", exitCode: 2)
    }

    @Test func testTooManyShares() {
        let shares = (1 ... 9).lazy.map { "\($0)/9" }.joined(separator: " ")
        testParseCommandFail("resize width \(shares)", msg: "ERROR: At most 8 shares, not 9", exitCode: 2)
    }

    // MARK: Columns

    private func columns(_ count: Int) -> [TestWindow] {
        root.layout = .scrolling
        let windows = (1 ... count).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: root) }
        #expect(windows[0].focusWindow())
        windows[0].landNativeFocusForTest()
        return windows
    }

    /// The length that the column has by itself: a single one fills the screen
    private func own(_ column: TreeNode) -> CGFloat { column.getWeight(.h) * 960 }

    /// It fills the screen all the time. Its own length changes, for when there is another column
    @Test func testASingleColumn() async throws {
        let column = columns(1)[0]
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 4) { own(column) }, [1280, 640, 960, 1280])
        assertEquals(column.lastAppliedLayoutPhysicalRect?.width, 1920)
    }

    @Test func testTheOthersKeepTheirLengths() async throws {
        let windows = columns(3)
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 3) { windows[0].lastAppliedLayoutPhysicalRect?.width }, [1280, 640, 960])
        assertEquals(windows.dropFirst().map(own), [960, 960])
    }

    @Test func testAHalfAndFullIsTheFullWidth() async throws {
        let windows = columns(2)
        assertEquals(try await press("resize width 1/2 1/1", times: 3) { windows[0].lastAppliedLayoutPhysicalRect?.width }, [1920, 960, 1920])
        #expect(windows[1].isParkedOffTheScreen)
    }

    /// No share of its own: the next wider one from there
    @Test func testFromALengthInBetween() async throws {
        let windows = columns(2)
        _ = try await press("resize width 1000", times: 1) { nil }
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 2) { own(windows[0]) }, [1280, 640])
    }

    @Test func testThreeThirdsFillTheScreen() async throws {
        let windows = columns(3)
        for window in windows {
            #expect(window.focusWindow())
            window.landNativeFocusForTest()
            _ = try await press("resize width 1/3", times: 1) { nil }
        }
        #expect(windows.allSatisfy { !$0.isParkedOffTheScreen })
        assertEquals(windows.map { $0.lastAppliedLayoutPhysicalRect?.minX.rounded() }, [0, 640, 1280])
        assertEquals(windows[2].lastAppliedLayoutPhysicalRect?.maxX.rounded(), 1920)
    }

    /// `h[1, v[2, 3]]`: the width is that of the column, the height that of the window in it
    @Test func testAWindowInAStack() async throws {
        let first = columns(1)[0]
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let windows = [2, 3].map { TestWindow.new(id: $0, parent: stack) }
        #expect(windows[0].focusWindow())
        windows[0].landNativeFocusForTest()
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 3) { own(stack) }, [1280, 640, 960])
        assertEquals(own(first), 960)
        assertEquals(try await press("resize height 1/3 1/2 2/3", times: 3) { windows[0].lastAppliedLayoutPhysicalRect?.height }, [719, 360, 540])
        assertEquals(own(stack), 960)
    }

    // MARK: Tiles

    private func tiles(_ weights: CGFloat...) -> [TestWindow] {
        let windows = weights.enumerated().map { TestWindow.new(id: OpaqueWindowId(UInt64($0.offset + 1)), parent: root, adaptiveWeight: $0.element) }
        #expect(windows[0].focusWindow())
        windows[0].landNativeFocusForTest()
        return windows
    }

    @Test(arguments: ["1/3 1/2 2/3", "2/3 1/3 1/2", "2/3 1/2 1/3 1/2"]) // They are a set
    func testTiles(_ shares: String) async throws {
        let windows = tiles(1, 1)
        assertEquals(try await press("resize width \(shares)", times: 4) { windows[0].lastAppliedLayoutPhysicalRect?.width }, [1280, 640, 960, 1280])
        assertEquals(windows[1].lastAppliedLayoutPhysicalRect?.width.rounded(), 640)
    }

    /// The neighbors keep a twentieth each, so it can have seven tenths at most: three quarters and all of it are the same
    @Test func testATileThatCantHaveTheShare() async throws {
        let windows = tiles(0.6, 0.1, 0.3)
        assertEquals(try await press("resize width 2/3 3/4 1/1", times: 4) { windows[0].lastAppliedLayoutPhysicalRect?.width }, [1280, 1344, 1280, 1344])
    }

    @Test func testATileWithoutANeighbor() async {
        _ = tiles(1)
        assertEquals(await parseCommand("resize width 1/3 1/2").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 2)
    }

    // MARK: Floating windows

    private func floating(_ width: CGFloat, _ height: CGFloat) -> TestWindow {
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: width, height: height))
        #expect(window.focusWindow())
        window.landNativeFocusForTest()
        return window
    }

    private func settle() async throws { try await runLightSession(.hotkeyBinding, .forceRun) {} }

    @Test func testAFloatingWindow() async throws {
        let window = floating(700, 600)
        try await settle()
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 4) { window.axRectForTest?.width }, [960, 1280, 640, 960])
        assertEquals(window.axRectForTest?.height, 600)
    }

    /// Nobody beside it tells `smart` a direction: the width says which share is next, and both sides get it
    @Test func testBothSidesOfAFloatingWindow() async throws {
        let window = floating(960, 972) // A half, and nine tenths
        try await settle()
        assertEquals(try await press("resize smart 1/2 1/1", times: 3) { window.axRectForTest?.width }, [1920, 960, 1920])
        _ = try await press("resize smart 1/2 1/1", times: 1) { nil }
        assertEquals(window.axRectForTest?.size, CGSize(width: 960, height: 540))
    }

    @Test func testAFloatingWindowWithAMinimum() async throws {
        let window = floating(1000, 600)
        window.minimumSizeForTest = CGSize(width: 864, height: 0)
        try await settle()
        // The third is 864 for this window
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 5) { window.axRectForTest?.width }, [1280, 864, 960, 1280, 864])
    }

    /// It has to be asked for each longer one once. After that it's known that there is none
    @Test func testAFloatingWindowWithAMaximum() async throws {
        let window = floating(700, 600)
        window.maximumSizeForTest = CGSize(width: 740, height: 1080)
        try await settle()
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 6) { window.axRectForTest?.width }, [740, 740, 640, 740, 640, 740])
    }

    /// None of the shares but the first, and as many as there can be: with fewer remembered answers it was asked for a forgotten one again and again
    @Test func testAFloatingWindowThatTakesOnlyTheNarrowestOfAllShares() async throws {
        let window = floating(500, 600)
        window.maximumSizeForTest = CGSize(width: 500, height: 1080)
        try await settle()
        let shares = (0 ..< ResizeCmdArgs.Units.maxShares).lazy.map { "\($0 + 5)/20" }.joined(separator: " ") // A quarter is 480
        let widths = try await press("resize width \(shares)", times: 16) { window.axRectForTest?.width }
        assertEquals(widths.suffix(8), [500, 480, 500, 480, 500, 480, 500, 480])
        #expect(Action.SizeShare.allCases.count <= ResizeCmdArgs.Units.maxShares)
    }

    /// Terminal takes whole characters: each share ends below what was asked, and the half would be the next wider one again and again
    @Test func testAFloatingWindowThatTakesWholeCharacters() async throws {
        let window = floating(700, 600)
        window.characterGridForTest = CGSize(width: 53, height: 1)
        try await settle()
        #expect([640, 960, 1280].allSatisfy { ($0 / 53.0).rounded() * 53 <= $0 - 1 })
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 5) { window.axRectForTest?.width }, [954, 1272, 636, 954, 1272])
        // Another font
        window.characterGridForTest = CGSize(width: 101, height: 1)
        assertEquals(try await press("resize width 1/3 1/2 2/3", times: 5) { window.axRectForTest?.width }, [606, 1010, 1313, 606, 1010])
    }

    /// The notification of the app comes before the answer to the frame: what the window made of it is known all the same
    @Test func testTheAppTellsThatItWasResizedBeforeItAnswers() async throws {
        let window = floating(700, 600)
        window.characterGridForTest = CGSize(width: 53, height: 1)
        try await settle()
        window.heldReadBacksForTest = []
        for width in [954, 1272, 636, 954] as [CGFloat] {
            assertEquals(try await press("resize width 1/3 1/2 2/3", times: 1) { window.axRectForTest?.width }, [width])
            window.invalidateSentFrame() // kAXResizedNotification
            window.deliverReadBacksForTest()
            try await settle() // What the notification asks for
        }
    }
}
