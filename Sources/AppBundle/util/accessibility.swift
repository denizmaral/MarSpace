import AppKit
import Common
import PrivateApi

@MainActor
func waitForAccessibilityPermission_nonCancellable() async {
    var isFirstRequest = true
    while !WindowControlPermission.isGranted() {
        // At first, and again from the panel of the menu bar item
        if TrayMenuModel.shared.axPermissionStatus == .waitingWithPrompt {
            // macOS asks, and offers to allow all apps, only while the list has no entry of the app. An entry stays when
            // the signature of the app changes (switched on, but not valid), or when only some apps were allowed
            await resetAccessibility()
            WindowControlPermission.request()
            TrayMenuModel.shared.axPermissionStatus = .waiting
            let list = WindowControlPermission.List.ofThisMac
            if isFirstRequest, let instructions = list.instructions { WindowControlPermission.explain(list, instructions: instructions) }
            isFirstRequest = false
        }
        try? await Task.sleep(for: .seconds(1))
    }
    TrayMenuModel.shared.axPermissionStatus = .granted
}

private func resetAccessibility() async {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/tccutil")
    process.arguments = ["reset", "Accessibility", aeroSpaceAppId]
    await withCheckedContinuation { continuation in
        process.terminationHandler = { _ in continuation.resume() }
        if (try? process.run()) == nil { continuation.resume() }
    }
}

protocol ReadableAttr: Sendable {
    associatedtype T
    var getter: @Sendable (AnyObject) -> T? { get }
    var key: String { get }
}

protocol WritableAttr: ReadableAttr, Sendable {
    var setter: @Sendable (T) -> CFTypeRef? { get }
}

// Quick reference:
//
// // informational attributes
// kAXRoleAttribute
// kAXSubroleAttribute
// kAXRoleDescriptionAttribute
// kAXTitleAttribute
// kAXDescriptionAttribute
// kAXHelpAttribute
//
// // hierarchy or relationship attributes
// kAXParentAttribute
// kAXChildrenAttribute
// kAXSelectedChildrenAttribute
// kAXVisibleChildrenAttribute
// kAXWindowAttribute
// kAXTopLevelUIElementAttribute
// kAXTitleUIElementAttribute
// kAXServesAsTitleForUIElementsAttribute
// kAXLinkedUIElementsAttribute
// kAXSharedFocusElementsAttribute
//
// // visual state attributes
// kAXEnabledAttribute
// kAXFocusedAttribute
// kAXPositionAttribute
// kAXSizeAttribute
//
// // value attributes
// kAXValueAttribute
// kAXValueDescriptionAttribute
// kAXMinValueAttribute
// kAXMaxValueAttribute
// kAXValueIncrementAttribute
// kAXValueWrapsAttribute
// kAXAllowedValuesAttribute
//
// // text-specific attributes
// kAXSelectedTextAttribute
// kAXSelectedTextRangeAttribute
// kAXSelectedTextRangesAttribute
// kAXVisibleCharacterRangeAttribute
// kAXNumberOfCharactersAttribute
// kAXSharedTextUIElementsAttribute
// kAXSharedCharacterRangeAttribute
//
// // window, sheet, or drawer-specific attributes
// kAXMainAttribute
// kAXMinimizedAttribute
// kAXCloseButtonAttribute
// kAXZoomButtonAttribute
// kAXMinimizeButtonAttribute
// kAXToolbarButtonAttribute
// kAXProxyAttribute
// kAXGrowAreaAttribute
// kAXModalAttribute
// kAXDefaultButtonAttribute
// kAXCancelButtonAttribute
//
// // menu or menu item-specific attributes
// kAXMenuItemCmdCharAttribute
// kAXMenuItemCmdVirtualKeyAttribute
// kAXMenuItemCmdGlyphAttribute
// kAXMenuItemCmdModifiersAttribute
// kAXMenuItemMarkCharAttribute
// kAXMenuItemPrimaryUIElementAttribute
//
// // application element-specific attributes
// kAXMenuBarAttribute
// kAXWindowsAttribute
// kAXFrontmostAttribute
// kAXHiddenAttribute
// kAXMainWindowAttribute
// kAXFocusedWindowAttribute
// kAXFocusedUIElementAttribute
// kAXExtrasMenuBarAttribute
//
// // date/time-specific attributes
// kAXHourFieldAttribute
// kAXMinuteFieldAttribute
// kAXSecondFieldAttribute
// kAXAMPMFieldAttribute
// kAXDayFieldAttribute
// kAXMonthFieldAttribute
// kAXYearFieldAttribute
//
// // table, outline, or browser-specific attributes
// kAXRowsAttribute
// kAXVisibleRowsAttribute
// kAXSelectedRowsAttribute
// kAXColumnsAttribute
// kAXVisibleColumnsAttribute
// kAXSelectedColumnsAttribute
// kAXSortDirectionAttribute
// kAXColumnHeaderUIElementsAttribute
// kAXIndexAttribute
// kAXDisclosingAttribute
// kAXDisclosedRowsAttribute
// kAXDisclosedByRowAttribute
//
// // matte-specific attributes
// kAXMatteHoleAttribute
// kAXMatteContentUIElementAttribute
//
// // ruler-specific attributes
// kAXMarkerUIElementsAttribute
// kAXUnitsAttribute
// kAXUnitDescriptionAttribute
// kAXMarkerTypeAttribute
// kAXMarkerTypeDescriptionAttribute
//
// // miscellaneous or role-specific attributes
// kAXHorizontalScrollBarAttribute
// kAXVerticalScrollBarAttribute
// kAXOrientationAttribute
// kAXHeaderAttribute
// kAXEditedAttribute
// kAXTabsAttribute
// kAXOverflowButtonAttribute
// kAXFilenameAttribute
// kAXExpandedAttribute
// kAXSelectedAttribute
// kAXSplittersAttribute
// kAXContentsAttribute
// kAXNextContentsAttribute
// kAXPreviousContentsAttribute
// kAXDocumentAttribute
// kAXIncrementorAttribute
// kAXDecrementButtonAttribute
// kAXIncrementButtonAttribute
// kAXColumnTitleAttribute
// kAXURLAttribute
// kAXLabelUIElementsAttribute
// kAXLabelValueAttribute
// kAXShownMenuUIElementAttribute
// kAXIsApplicationRunningAttribute
// kAXFocusedApplicationAttribute
// kAXElementBusyAttribute
// kAXAlternateUIVisibleAttribute
enum Ax {
    /// `kAXPressAction` and all the others. A custom action of an app is described instead, e.g. "Name:Delete\nTarget:…"
    static let standardActionPrefix = "AX"
    /// The role of web content in WebKit, Chromium and Gecko (Firefox). The SDK has no constant for it
    static let webAreaRole = "AXWebArea"

    struct ReadableAttrImpl<T>: ReadableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
    }

    struct WritableAttrImpl<T>: WritableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
        var setter: @Sendable (T) -> CFTypeRef?
    }

    static let parentWindowRecursive = ReadableAttrImpl<AXUIElement>(
        key: kAXWindowAttribute,
        getter: { ($0 as! AXUIElement) },
    )
    static let parentAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXParentAttribute,
        getter: castToAxUiElementMock,
    )
    /// Of a scroll area: none if it has no horizontal scroll bar, or hides it while its content fits
    static let horizontalScrollBarAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXHorizontalScrollBarAttribute,
        getter: castToAxUiElementMock,
    )
    static let titleAttr = WritableAttrImpl<String>(
        key: kAXTitleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let roleAttr = WritableAttrImpl<String>(
        key: kAXRoleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let subroleAttr = WritableAttrImpl<String>(
        key: kAXSubroleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let identifierAttr = ReadableAttrImpl<String>(
        key: kAXIdentifierAttribute,
        getter: { $0 as? String },
    )
    static let modalAttr = ReadableAttrImpl<Bool>(
        key: kAXModalAttribute,
        getter: { $0 as? Bool },
    )
    static let enabledAttr = ReadableAttrImpl<Bool>(
        key: kAXEnabledAttribute,
        getter: { $0 as? Bool },
    )
    static let enhancedUserInterfaceAttr = WritableAttrImpl<Bool>(
        key: "AXEnhancedUserInterface",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let minimizedAttr = WritableAttrImpl<Bool>(
        key: kAXMinimizedAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    //static let minimizedAttr = ReadableAttrImpl<Bool>(
    //    key: kAXMinimizedAttribute,
    //    getter: { $0 as? Bool }
    //)
    static let isFullscreenAttr = WritableAttrImpl<Bool>(
        key: "AXFullScreen",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let isFocused = ReadableAttrImpl<Bool>(
        key: kAXFocusedAttribute,
        getter: { $0 as? Bool },
    )
    static let isMainAttr = WritableAttrImpl<Bool>(
        key: kAXMainAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let sizeAttr = WritableAttrImpl<CGSize>(
        key: kAXSizeAttribute,
        getter: {
            var raw: CGSize = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgSize, &raw))
            return raw
        },
        setter: {
            var size = $0
            return unsafe AXValueCreate(.cgSize, &size) as CFTypeRef
        },
    )
    static let topLeftCornerAttr = WritableAttrImpl<CGPoint>(
        key: kAXPositionAttribute,
        getter: {
            var raw: CGPoint = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgPoint, &raw))
            return raw
        },
        setter: {
            var size = $0
            return unsafe AXValueCreate(.cgPoint, &size) as CFTypeRef
        },
    )
    /// Returns windows visible on all monitors
    /// If some windows are located on not active macOS Spaces then they won't be returned
    static let windowsAttr = ReadableAttrImpl<[WindowIdAndAxUiElement]>(
        key: kAXWindowsAttribute,
        getter: { ($0 as? NSArray)?.compactMap(windowOrNil).map { ($0.windowId, $0.ax.cast) } ?? [] },
    )
    static let focusedWindowAttr = ReadableAttrImpl<WindowIdAndAxUiElementMock>(
        key: kAXFocusedWindowAttribute,
        getter: windowOrNil,
    )
    static let mainWindowAttr = ReadableAttrImpl<WindowIdAndAxUiElementMock>(
        key: kAXMainWindowAttribute,
        getter: windowOrNil,
    )
    static let closeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXCloseButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // Note! fullscreen is not the same as "zoom" (green plus)
    static let fullscreenButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXFullScreenButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // green plus
    static let zoomButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXZoomButtonAttribute,
        getter: castToAxUiElementMock,
    )
    static let minimizeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXMinimizeButtonAttribute,
        getter: castToAxUiElementMock,
    )
    //static let growAreaAttr = ReadableAttrImpl<AXUIElement>(
    //    key: kAXGrowAreaAttribute,
    //    getter: { ($0 as! AXUIElement) }
    //)
}

let kAXAeroSynthetic = "Aero.synthetic"

private func castToAxUiElementMock(_ a: AnyObject) -> AxUiElementMock {
    if isUnitTest {
        if let str = a as? String, let commaIndex = str.firstIndex(of: ",") {
            let windowId = UInt32.init(String(str.prefix(upTo: commaIndex)).removePrefix("AXUIElement(windowId_native="))
            if let windowId {
                return castToAxUiElementMock([
                    "Aero.windowId_native": Json.int(windowId),
                    kAXAeroSynthetic: Json.bool(true),
                ] as AnyObject)
            }
        }
        if let dict = a as? [String: Json] { // Convert from _SwiftDeferredNSDictionary<String, Json>
            return dict as? AxUiElementMock ?? dieT("Cannot cast \(type(of: a)) to AxUiElementMock")
        }
        die("Can't convert \(a) to AxUiElementMock")
    }
    return a as! AXUIElement
}

typealias WindowIdAndAxUiElement = (windowId: UInt32, ax: AXUIElement)
typealias WindowIdAndAxUiElementMock = (windowId: UInt32, ax: AxUiElementMock)

private func windowOrNil(_ any: Any?) -> WindowIdAndAxUiElementMock? {
    guard let any else { return nil }
    let potentialWindow = castToAxUiElementMock(any as AnyObject)
    // Filter out non-window objects (e.g. Finder's desktop)
    return switch potentialWindow.containingNativeWindowId() {
        case let windowId?: (windowId, potentialWindow)
        case nil: nil
    }
}

extension AXUIElement: AxUiElementMock {
    func get<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? {
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        AxStats.record(.read)
        var raw: AnyObject?
        return unsafe AXUIElementCopyAttributeValue(self, attr.key as CFString, &raw) == .success
            ? raw.flatMap(attr.getter)
            : nil
    }

    /// One round trip to the app (`AXUIElementCopyMultipleAttributeValues`), instead of one per attribute
    func getAll<First: ReadableAttr, each Rest: ReadableAttr>(
        _ first: First,
        _ rest: repeat each Rest,
    ) -> (First.T?, repeat (each Rest).T?) {
        var keys = [first.key]
        for attr in repeat each rest { keys.append(attr.key) }
        let state = signposter.beginInterval(#function, "attrs: \(keys) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        AxStats.record(.batchedRead(additionalAttributes: keys.count - 1))
        var raw: CFArray?
        let error = unsafe AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &raw)
        let values: [AnyObject?]
        switch Ax.batchedValues(error, raw as [AnyObject]?, count: keys.count) {
            case .success(let answered): values = answered
            case .failure(let failure):
                AxStats.recordBatchedReadFailure(failure, attributes: keys)
                values = Array(repeating: nil, count: keys.count)
        }
        var index = 0
        func value<A: ReadableAttr>(_ attr: A) -> A.T? {
            defer { index += 1 }
            return values[index].flatMap(attr.getter)
        }
        return (value(first), repeat value(each rest))
    }

    @discardableResult func set<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) -> Bool {
        if serverArgs.isReadOnly { return false }
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        guard let value = attr.setter(value) else { return false }
        AxStats.record(.write)
        return AXUIElementSetAttributeValue(self, attr.key as CFString, value) == .success
    }

    func containingNativeWindowId() -> CGWindowID? {
        let state = signposter.beginInterval(#function, "axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        AxStats.record(.read)
        var cgWindowId = CGWindowID()
        return unsafe _AXUIElementGetWindow(self, &cgWindowId) == .success && cgWindowId != kCGNullWindowID
            ? cgWindowId
            : nil
    }

    func actionNames() -> [String] {
        let state = signposter.beginInterval(#function, "axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        AxStats.record(.read)
        var names: CFArray?
        return unsafe AXUIElementCopyActionNames(self, &names) == .success ? names as? [String] ?? [] : []
    }

    /// The element of any app at the location (top left origin)
    static func at(_ location: CGPoint) -> AXUIElement? {
        AxStats.record(.read)
        var element: AXUIElement?
        return unsafe AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(location.x), Float(location.y), &element) == .success
            ? element
            : nil
    }

    /// - Parameter action: e.g. `kAXRaiseAction`
    @discardableResult func perform(_ action: String) -> Bool {
        let state = signposter.beginInterval(#function, "action: \(action) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        AxStats.record(.action)
        return AXUIElementPerformAction(self, action as CFString) == .success
    }

    var pid: pid_t? {
        var pid: pid_t = 0
        return unsafe AXUIElementGetPid(self, &pid) == .success ? pid : nil
    }
}

/// Why a batched read has no values (see `AXUIElement.getAll(_:_:)`)
enum BatchedReadFailure: Error, Equatable {
    /// The element is gone: a window that was closed. Normal
    case elementGone
    /// The app answered something else than one value per attribute
    case wrongCount(Int)
    /// Another error: an app that doesn't support batched reads would lose the frames and the native states of its windows
    case other(AXError)
}

extension Ax {
    /// The values of `AXUIElementCopyMultipleAttributeValues`, one per attribute (nil: the element doesn't have it), or
    /// why there are none. Values that aren't one per attribute aren't taken: they could land on the wrong attributes
    static func batchedValues(_ error: AXError, _ values: [AnyObject]?, count: Int) -> Result<[AnyObject?], BatchedReadFailure> {
        switch error {
            case .success: break
            case .invalidUIElement: return .failure(.elementGone)
            default: return .failure(.other(error))
        }
        guard let values, values.count == count else { return .failure(.wrongCount(values?.count ?? 0)) }
        return .success(values.map(batchedValue))
    }

    /// A value of `AXUIElementCopyMultipleAttributeValues`: an attribute that the element doesn't have is an error value
    /// in the array (the getters of the attributes don't take it, the one of the position would fail its check)
    static func batchedValue(_ value: AnyObject) -> AnyObject? {
        if value is NSNull { return nil }
        if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(unsafe unsafeDowncast(value, to: AXValue.self)) == .axError { return nil }
        return value
    }
}

extension AXObserver {
    static func new(_ pid: pid_t, _ handler: AXObserverCallback) -> AXObserver? {
        var observer: AXObserver? = nil
        return unsafe AXObserverCreate(pid, handler, &observer) == .success ? observer : nil
    }
}
