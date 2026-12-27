@testable import AppBundle
import AppKit
import Common

final class TestWindow: Window, CustomStringConvertible {
    /// What the accessibility API reports as the frame of the window. A sent frame changes it like an app does
    var axRectForTest: Rect?
    /// The app refuses a smaller size, e.g. App Store is at least 1000 wide
    var minimumSizeForTest: CGSize? = nil
    /// The app refuses a bigger size, e.g. System Settings is at most 740 wide
    var maximumSizeForTest: CGSize? = nil
    /// It can't be resized, like many dialogs: every size fails, also the one that it has
    var isOfAFixedSizeForTest = false
    /// The app gives it no size that reaches beyond this screen from where the window is
    var screenItIsKeptOnForTest: Rect? = nil
    /// Terminal takes whole lines and characters: the size is rounded to whole cells of this size
    var characterGridForTest: CGSize? = nil
    /// A whole frame gets a line more than the same size asked alone (Terminal answered 785 to MarSpace's frame for
    /// 777.5, and 771 to the size)
    var frameAnswersALineMoreForTest = false
    /// The frames read back after sends, delivered by ``deliverReadBacksForTest()``. nil: delivered right away
    var heldReadBacksForTest: [(result: FrameJobResult, generation: UInt)]? = nil
    /// When the frames are read back. nil: now
    var readBackInstantForTest: ContinuousClock.Instant? = nil
    var isMacosFullscreenForTest = false
    var isMacosMinimizedForTest = false

    @MainActor
    private init(_ id: OpaqueWindowId, _ app: TestApp, _ parent: NonLeafTreeNodeObject, _ adaptiveWeight: CGFloat, _ rect: Rect?) {
        axRectForTest = rect
        super.init(id: id, app, lastFloatingSize: nil, parent: parent, adaptiveWeight: adaptiveWeight, index: INDEX_BIND_LAST)
    }

    @discardableResult
    @MainActor
    static func new(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat = 1, rect: Rect? = nil, app: TestApp? = nil) -> TestWindow {
        let app = app ?? .shared
        let wi = TestWindow(id, app, parent, adaptiveWeight, rect)
        app._windows.append(wi)
        return wi
    }

    nonisolated var description: String { "TestWindow(\(windowId))" }


    /// How far a request for the focus gets by itself
    enum NativeFocusForTest {
        case landed
        /// macOS knows it, and does it when ``landNativeFocusForTest()`` is called
        case told
        /// The app is still raising the window, macOS doesn't know it
        case raising
    }
    var nativeFocusForTest = NativeFocusForTest.landed
    private(set) var nativeFocusRequestsForTest = 0

    @MainActor
    override func sendNativeFocus() {
        nativeFocusRequestsForTest += 1
        if nativeFocusForTest == .raising { return }
        macosFocus.macosIsTold(of: windowId, of: app.pid) // Like `MacApp.activate`
        if nativeFocusForTest == .landed { landNativeFocusForTest() }
    }

    /// macOS focuses the window. On its own, it's the user or an app that did it
    @MainActor
    func landNativeFocusForTest() {
        appForTests = app
        (app as? TestApp).orDie().focusedWindow = self
    }

    /// Frames that actually reached the window (unchanged frames are filtered by ``Window/setAxFrame(_:_:readBack:fitting:)``)
    private(set) var sentFrames: [(topLeft: CGPoint?, size: CGSize?)] = []

    /// What macOS reported since ``takeFrameReportsForTest()``: a frame of MarSpace that changed where the window is. Each with where the
    /// window was when it was reported
    private var frameReportsForTest: [Rect] = []

    func takeFrameReportsForTest() -> [Rect] {
        defer { frameReportsForTest = [] }
        return frameReportsForTest
    }

    private func wasSet(to frame: Rect) {
        if frame != axRectForTest { frameReportsForTest.append(frame) }
        axRectForTest = frame
    }

    /// The app is busy: the last frame that was sent waits until it answers
    @MainActor var isBusyForTest = false {
        didSet { if !isBusyForTest { frameOnItsWay.take()?.arrive() } }
    }
    @MainActor private var frameOnItsWay: (generation: UInt, arrive: @MainActor () -> Void)? = nil
    @MainActor var generationOnItsWayForTest: UInt? { frameOnItsWay?.generation }

    /// macOS doesn't wait for the app any longer: the write failed. The app does it all the same when it answers again
    @MainActor func frameTimesOutForTest() {
        if let frameOnItsWay { frameJobDidEnd(.notApplied, generation: frameOnItsWay.generation) }
    }

    /// Like `MacApp.setPlaceAtQuit`. The app answers before MarSpace is gone
    override func sendPlaceAtQuit(_ place: PlaceAtQuit, _ monitors: [MonitorRects], _: DispatchGroup) {
        if place.replacesTheFrameOnItsWay { frameOnItsWay = nil }
        isBusyForTest = false
        switch place.request(from: axRectForTest, monitors) {
            case nil: break
            case .topLeft(let topLeft): sendAxFrame(topLeft, nil, generation: 0, readBack: false, fitting: nil)
            case .floating(let frame): sendFloatingFrame(frame, generation: 0)
            case .frame(let topLeft, let size): sendAxFrame(topLeft, size, generation: 0, readBack: false, fitting: nil)
        }
    }

    override func sendAxFrame(_ topLeft: CGPoint?, _ size: CGSize?, generation: UInt, readBack: Bool, fitting: TileFitting?) {
        if isBusyForTest {
            frameOnItsWay = (generation, { [weak self] in self?.sendAxFrame(topLeft, size, generation: generation, readBack: readBack, fitting: fitting) })
            return
        }
        sentFrames.append((topLeft, size))
        let origin = topLeft ?? axRectForTest?.topLeftCorner ?? .zero
        var applied = apply(size ?? axRectForTest?.size ?? .zero)
        if frameAnswersALineMoreForTest, let cell = characterGridForTest { applied.height += cell.height }
        var frame = Rect(topLeftX: origin.x, topLeftY: origin.y, width: applied.width, height: applied.height)
        var fitted: FittedFrame? = nil
        // Like the frame job of MacApp: the asks for less, and the place for what the window took
        if readBack, let fitting, let size, let negotiation = fitting.negotiate(sent: size, got: applied, { request in
            sizeAsksForTest.append(request)
            applied = apply(request)
            return applied
        }) {
            let placed = fitting.topLeft(for: negotiation.fit)
            frame = Rect(topLeftX: placed.x, topLeftY: placed.y, width: applied.width, height: applied.height)
            fitted = FittedFrame(negotiation: negotiation, topLeft: placed, duration: .zero)
        }
        wasSet(to: frame)
        if readBack { wasReadBack(.readBack(frame, fitted), generation) } else { frameJobDidEnd(.applied, generation: generation) }
    }

    @MainActor private func wasReadBack(_ result: FrameJobResult, _ generation: UInt) {
        if heldReadBacksForTest != nil {
            heldReadBacksForTest?.append((result, generation))
        } else {
            frameJobDidEnd(result, generation: generation, at: readBackInstantForTest ?? .now)
        }
    }

    override func sendFloatingFrame(_ frame: FloatingFrame, generation: UInt) {
        if isBusyForTest {
            frameOnItsWay = (generation, { [weak self] in self?.sendFloatingFrame(frame, generation: generation) })
            return
        }
        sentFrames.append((frame.rect.topLeftCorner, frame.rect.size))
        if isMacosFullscreenForTest { return frameJobDidEnd(.notApplied, generation: generation) } // It can't be moved there
        var now = axRectForTest ?? frame.rect
        let asks = frame.apply(
            resize: { size in
                if isOfAFixedSizeForTest { return false }
                now.width = apply(size).width
                now.height = apply(size).height
                if let screen = screenItIsKeptOnForTest {
                    now.width = min(now.width, screen.maxX - now.minX)
                    now.height = min(now.height, screen.maxY - now.minY)
                }
                return true
            },
            frame: { now },
            move: { topLeft in
                placesForTest.append(topLeft)
                now = Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: now.width, height: now.height)
                return true
            },
        )
        check(asks != nil)
        wasSet(to: now)
        wasReadBack(.readBack(now, floating: frame), generation)
    }

    /// Every place that the frames of the floating window put it at, one after the other
    private(set) var placesForTest: [CGPoint] = []

    /// The sizes that the window was asked for after the first one of a frame, to fit into its tile (see ``TileFitting``)
    private(set) var sizeAsksForTest: [CGSize] = []

    /// What the app makes of `size`
    private func apply(_ size: CGSize) -> CGSize {
        var applied = size
        if let minimum = minimumSizeForTest {
            applied = CGSize(width: max(applied.width, minimum.width), height: max(applied.height, minimum.height))
        }
        if let maximum = maximumSizeForTest {
            applied = CGSize(width: min(applied.width, maximum.width), height: min(applied.height, maximum.height))
        }
        if let cell = characterGridForTest {
            applied = CGSize(
                width: (applied.width / cell.width).rounded() * cell.width,
                height: (applied.height / cell.height).rounded() * cell.height,
            )
        }
        return applied
    }

    @MainActor
    func deliverReadBacksForTest() {
        let readBacks = heldReadBacksForTest ?? []
        heldReadBacksForTest = []
        for (result, generation) in readBacks { frameJobDidEnd(result, generation: generation, at: readBackInstantForTest ?? .now) }
    }

    /// The app doesn't have the window anymore, and the session has found that out: like `MacWindow.garbageCollect`
    @MainActor func closeForTest() { unbindAsClosed() }

    /// How often the app was asked to close the window. What it does then is up to the test: ``closeForTest()``, or nothing (it asks the user first)
    private(set) var closeRequestsForTest = 0

    override func sendCloseRequest(_ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        closeRequestsForTest += 1
        didAnswer()
    }

    /// What the app and macOS do with a request for a macOS state
    enum NativeStateForTest {
        /// Fullscreen: the state is there when the app answers, and macOS animates the window afterwards
        case atOnce
        /// Minimized: half a second after the answer. ``isMacosMinimizedForTest`` is set by the test then
        case later
        /// Some apps answer with an error, some take it and do nothing: MarSpace can't tell
        case refused
    }
    var nativeStateForTest = NativeStateForTest.atOnce
    private(set) var nativeStateRequestsForTest: [NativeStateRequest] = []
    /// The app is busy: it answers with ``answerNativeStateRequestsForTest()``
    var holdsNativeStateRequestsForTest = false
    private var heldNativeStateRequests: [@MainActor () -> Void] = []

    override func sendNativeStateRequest(_ request: NativeStateRequest, _ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        nativeStateRequestsForTest.append(request)
        let answer: @MainActor () -> Void = { [self] in
            if nativeStateForTest == .atOnce {
                switch request {
                    case .fullscreen(let value): isMacosFullscreenForTest = value
                    case .minimized(let value): isMacosMinimizedForTest = value
                }
            }
            didAnswer()
        }
        if holdsNativeStateRequestsForTest { heldNativeStateRequests.append(answer) } else { answer() }
    }

    @MainActor func answerNativeStateRequestsForTest() {
        for answer in heldNativeStateRequests { answer() }
        heldNativeStateRequests = []
    }

    /// What the app answers. nil: what tells the windows of a test apart
    var titleForTest: String? = nil
    /// The title is an accessibility round trip to the app
    var titleReadsForTest = 0

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { // todo change to not Optional
        axRectForTest
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        axRectForTest.map { CGSize(width: $0.width, height: $0.height) }
    }

    /// Runs at the await point of the next native state read (e.g. a notification arrives, or the session is canceled)
    var onNativeStateReadForTest: (@MainActor () throws -> Void)? = nil

    @MainActor override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool {
        if let hook = onNativeStateReadForTest {
            onNativeStateReadForTest = nil
            try hook()
        }
        return isMacosFullscreenForTest
    }

    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState {
        try await isMacosFullscreen(cm) ? .nativeFullscreen : isMacosMinimizedForTest ? .nativeMinimized : .normal
    }
}

extension OpaqueWindowId: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: UInt64) { self.init(value) }
}
