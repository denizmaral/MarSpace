@testable import AppBundle
import AppKit
import Common
import Testing

/// Several attributes in one round trip to the app (see `AxUiElementMock.askAll(_:_:)`)
@MainActor
@Suite(.serializedGlobally)
struct BatchedAxReadTest {
    init() { setUpWorkspacesForTests() }

    /// An attribute that the element doesn't have is an error value: nil, the getters of the attributes don't take it
    @Test func testAnErrorValueIsNoValue() throws {
        var error = AXError.attributeUnsupported
        let errorValue = try #require(unsafe AXValueCreate(.axError, &error))
        assertEquals(Ax.batchedValue(errorValue) == nil, true)
        assertEquals(Ax.batchedValue(NSNull()) == nil, true)
        assertEquals(Ax.batchedValue(kCFBooleanTrue).flatMap(Ax.minimizedAttr.getter), true)
        var point = CGPoint(x: 3, y: 4)
        let pointValue = try #require(unsafe AXValueCreate(.cgPoint, &point))
        assertEquals(Ax.batchedValue(pointValue).flatMap(Ax.topLeftCornerAttr.getter), point)
    }

    /// The app decides what it answers: MarSpace goes on without the frame
    @Test func testAFrameOfAnotherTypeIsNoFrame() throws {
        var size = CGSize(width: 30, height: 40)
        var noNumbers = (point: CGPoint(x: CGFloat.nan, y: 0), size: CGSize(width: 30, height: CGFloat.infinity))
        let sizeValue = try #require(unsafe AXValueCreate(.cgSize, &size))
        for value in ["30", 30 as NSNumber, sizeValue, try #require(unsafe AXValueCreate(.cgPoint, &noNumbers.point))] as [AnyObject] {
            assertEquals(Ax.topLeftCornerAttr.getter(value), nil)
        }
        for value in ["30", 30 as NSNumber, try #require(unsafe AXValueCreate(.cgSize, &noNumbers.size))] as [AnyObject] {
            assertEquals(Ax.sizeAttr.getter(value), nil)
        }
        assertEquals(axRect(of: CountingAxElement([kAXPositionAttribute: "1 2", kAXSizeAttribute: size])), nil)
        assertEquals(Ax.sizeAttr.getter(sizeValue), size)
    }

    @Test func testAnotherTypeIsNoElement() {
        let element = AXUIElementCreateSystemWide()
        assertEquals(Ax.parentWindowRecursive.getter(element), element)
        assertEquals(Ax.closeButtonAttr.getter(element)?.cast, element)
        assertEquals(Ax.childrenAttr.getter(["a button", 30, element] as NSArray)?.count, 1)
        for value in ["a button", 30 as NSNumber, true as NSNumber] as [AnyObject] {
            assertEquals(Ax.parentWindowRecursive.getter(value), nil)
            assertEquals(Ax.closeButtonAttr.getter(value) == nil, true)
            assertEquals(Ax.focusedWindowAttr.getter(value) == nil, true)
        }
    }

    /// One value per attribute, or none: values that aren't one per attribute could land on the wrong attributes
    @Test func testTheValuesAreOnePerAttributeOrNone() throws {
        var error = AXError.noValue
        let errorValue = try #require(unsafe AXValueCreate(.axError, &error))
        let values = try #require(Ax.batchedValues(.success, [kCFBooleanTrue, errorValue], count: 2).value)
        assertEquals(values.map { $0 == nil }, [false, true])
        func answer(_ error: AXError, _ values: [AnyObject]?) -> String { "\(Ax.batchedValues(error, values, count: 2))" }
        assertEquals(answer(.success, [kCFBooleanTrue]), "noValue")
        assertEquals(answer(.success, nil), "noValue")
        assertEquals(answer(.invalidUIElement, nil), "gone")
        assertEquals(answer(.cannotComplete, [kCFBooleanTrue, kCFBooleanTrue]), "noAnswer(AppBundle.NoAnswer.notReached)")
    }

    /// Only an app that isn't reached, and a missing permission, leave the question open
    @Test(arguments: [
        (AXError.success, "value(1)"), (.invalidUIElement, "gone"),
        (.cannotComplete, "noAnswer(AppBundle.NoAnswer.notReached)"), (.apiDisabled, "noAnswer(AppBundle.NoAnswer.notAllowed)"),
        (.failure, "noValue"), (.illegalArgument, "noValue"), (.attributeUnsupported, "noValue"), (.noValue, "noValue"), (.notImplemented, "noValue"),
    ])
    func testWhatTheErrorsMean(_ error: AXError, _ expected: String) {
        assertEquals("\(AxAnswer(error) { 1 })", expected)
        assertEquals("\(AxAnswer<String>(AxAnswer(error) { 1 }))", error == .success ? "noValue" : expected)
        assertEquals("\(AxAnswer(error) { Int?.none })", error == .success ? "noValue" : expected)
    }

    /// Whoever reads it, and also if they take it for "no value"
    @Test func testEveryReadWithoutAnAnswerIsCounted() {
        let cost = SessionAxCost(.sidewaysSwipe)
        AxStats.$session.withValue(cost) {
            let hung = FailingAxElement(error: .cannotComplete)
            assertEquals(hung.get(Ax.titleAttr), nil)
            assertEquals(axRect(of: hung), nil)
            assertEquals(hung.containingNativeWindowId(), nil)
            assertEquals(CountingAxElement([:]).get(Ax.titleAttr), nil)
        }
        assertEquals(cost.counters.noAnswers, 3)
    }

    @Test func testABatchedReadIsOneRead() {
        var counters = AxStats.Counters()
        counters.record(.batchedRead(additionalAttributes: 1))
        counters.record(.read)
        counters.record(.batchedReadOfGoneElement)
        counters.record(.batchedReadFailure)
        assertEquals(counters.reads, 2)
        assertEquals(counters.attributesCoalesced, 1)
        assertEquals(counters.batchedReadsOfGoneElements, 1)
        assertEquals(counters.batchedReadFailures, 1)
        assertEquals(counters.total, 2)
    }

    /// The counter goes by what `AxAnswer` makes of the error, whatever that is
    @Test(arguments: [AXError.invalidUIElement, .cannotComplete, .apiDisabled, .failure, .illegalArgument])
    func testAFailedBatchedReadIsCountedByItsAnswer(_ error: AXError) {
        let cost = SessionAxCost(.sidewaysSwipe)
        let answer = Ax.batchedValues(error, nil, count: 2)
        AxStats.$session.withValue(cost) { AxStats.recordBatchedReadFailure(answer, error: error, values: nil, attributes: []) }
        let isGone = if case .gone = answer { true } else { false }
        assertEquals(cost.counters.batchedReadsOfGoneElements, isGone ? 1 : 0)
        assertEquals(cost.counters.batchedReadFailures, isGone ? 0 : 1)
    }

    /// The frame is the position and the size in one round trip, nil without one of them
    @Test func testTheFrameIsOneRoundTrip() {
        let window = CountingAxElement([kAXPositionAttribute: CGPoint(x: 1, y: 2), kAXSizeAttribute: CGSize(width: 30, height: 40)])
        assertEquals(axRect(of: window), Rect(topLeftX: 1, topLeftY: 2, width: 30, height: 40))
        assertEquals(window.roundTrips, 1)
        assertEquals(axRect(of: CountingAxElement([kAXPositionAttribute: CGPoint(x: 1, y: 2)])), nil)
    }

    /// The native state is fullscreen and minimized in one round trip
    @Test func testTheNativeStateIsOneRoundTrip() {
        let fullscreen = CountingAxElement(["AXFullScreen": true, kAXMinimizedAttribute: false])
        assertEquals(nativeState(of: fullscreen).value, .nativeFullscreen)
        assertEquals(fullscreen.roundTrips, 1)
        assertEquals(nativeState(of: CountingAxElement([kAXMinimizedAttribute: true])).value, .nativeMinimized)
        assertEquals(nativeState(of: CountingAxElement([:])).value, .normal)
    }

    /// It was "normal": the window would have left the Dock or macOS fullscreen. A frame of an app that isn't reached isn't known either
    @Test func testWithoutAnAnswerNoNativeStateIsKnown() {
        let hung = FailingAxElement(error: .cannotComplete)
        #expect(throws: NoAnswer.notReached) { if case .noAnswer(let reason) = nativeState(of: hung) { throw reason } }
        #expect(throws: NoAnswer.notReached) { if case .noAnswer(let reason) = readAxRect(of: hung) { throw reason } }
    }

    /// The window stays in the Dock, or in fullscreen, while nothing is known, by the function that `MacApp` asks with. An app that has answered is believed
    @Test func testWithoutAnAnswerAWindowStaysInItsNativeState() {
        let workspace = Workspace.get(byName: "a")
        let minimized = TestWindow.new(id: 1, parent: macosMinimizedWindowsContainer)
        let fullscreen = TestWindow.new(id: 2, parent: workspace.macOsNativeFullscreenWindowsContainer)
        let tile = TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        for (window, known) in [(minimized, MacosWindowNativeState.nativeMinimized), (fullscreen, .nativeFullscreen), (tile, .normal)] {
            for error in [AXError.cannotComplete, .apiDisabled] {
                assertEquals(nativeState(of: FailingAxElement(error: error)).value(orKnown: { window.nativeStateAsKnown }), known)
            }
            for error in [AXError.invalidUIElement, .attributeUnsupported, .success] {
                assertEquals(nativeState(of: FailingAxElement(error: error)).value(orKnown: { window.nativeStateAsKnown }), nil)
            }
            assertEquals(nativeState(of: CountingAxElement([kAXMinimizedAttribute: false])).value(orKnown: { window.nativeStateAsKnown }), .normal)
        }
    }

    /// What a closed window says was measured on macOS 27.2 on 2026-12-27: `illegalArgument`. An app that isn't reached hasn't closed its windows
    @Test(arguments: [(AXError.cannotComplete, true), (.apiDisabled, true), (.illegalArgument, false), (.invalidUIElement, false), (.success, false)])
    func testAWindowExistsUntilItsAppSaysOtherwise(_ error: AXError, _ exists: Bool) {
        assertEquals(FailingAxElement(error: error).isStillAWindow, exists)
    }

    /// The window ids are asked for by the getter of the attribute: nobody sees that one was missing
    @Test func testAListWithAWindowWithoutAnAnswerIsNoList() {
        var app: [String: Json] = [kAXFocusedWindowAttribute: .object(["Aero.windowId_native": .int(7)])]
        #expect(throws: Never.self) { assertEquals(try NoAnswers.none { app.get(Ax.focusedWindowAttr)?.windowId }.get(), 7) }
        app = [kAXFocusedWindowAttribute: .object(["Aero.windowId_native": .noAnswer])]
        #expect(throws: NoAnswer.notReached) { try NoAnswers.none { app.get(Ax.focusedWindowAttr)?.windowId }.get() }
        assertEquals(app.get(Ax.focusedWindowAttr)?.windowId, nil) // Outside of such a job, as before
    }
}

/// The attributes of a window, and how many round trips to its app were made: each `get`, and each `getAll`
private final class CountingAxElement: AxUiElementMock {
    private let attributes: [String: Any]
    private(set) var roundTrips = 0

    init(_ attributes: [String: Any]) { self.attributes = attributes }

    func ask<Attr: ReadableAttr>(_ attr: Attr) -> AxAnswer<Attr.T> {
        roundTrips += 1
        return value(attr).map(AxAnswer.value) ?? .noValue
    }

    func askAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> AxAnswer<(First.T?, repeat (each Rest).T?)> {
        roundTrips += 1
        return .value((value(first), repeat value(each rest)))
    }

    private func value<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? {
        switch attributes[attr.key] {
            case var point as CGPoint: unsafe AXValueCreate(.cgPoint, &point).flatMap(attr.getter)
            case var size as CGSize: unsafe AXValueCreate(.cgSize, &size).flatMap(attr.getter)
            case let value?: attr.getter(value as AnyObject)
            case nil: nil
        }
    }

    func askWindowId() -> AxAnswer<CGWindowID> { .noValue }
    func actionNames() -> [String] { [] }
}

/// Every question to it ends with the error
private struct FailingAxElement: AxUiElementMock {
    let error: AXError

    func ask<Attr: ReadableAttr>(_ attr: Attr) -> AxAnswer<Attr.T> { AxAnswer(error) { nil } }
    func askAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> AxAnswer<(First.T?, repeat (each Rest).T?)> { AxAnswer(error) { nil } }
    func askWindowId() -> AxAnswer<CGWindowID> { AxAnswer(error) { nil } }
    func actionNames() -> [String] { [] }
}
