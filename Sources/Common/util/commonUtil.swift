import AppKit
import Darwin
import Foundation

public let socketPath = "/tmp/\(aeroSpaceAppId)-\(unixUserName).sock"
public let unixUserName = NSUserName()
/// What MarSpace writes for itself. Of the user, unlike /tmp: another user can have made a folder there before, and reads what is written into it
public let cachesFolder = URL.cachesDirectory.appending(path: aeroSpaceAppId, directoryHint: .isDirectory)
public let mainModeId = "main"

@TaskLocal
public var refreshSessionEvent: RefreshSessionEvent? = nil

/// The error that ends the process, while ``beforeEnding(with:_:tell:)`` does what comes before that, and the errors on the way
@TaskLocal
private var errorsThatEndTheProcess: [ErrorText] = []

/// An error for each of its readers
struct ErrorText: Sendable {
    /// For the user, who can post it. With the arguments of the command that ran, which can be what makes the error
    let report: String
    /// For the message with which the process ends: the Swift runtime writes it into the system log too. The same, but of the command it has the name only
    let systemLog: String

    func with(earlier: ErrorText) -> ErrorText {
        func both(_ later: String, _ first: String) -> String { "\(later)\n\nIt happened while the process was about to end because of this error:\n\n\(first)" }
        return ErrorText(report: both(report, earlier.report), systemLog: both(systemLog, earlier.systemLog))
    }
}

/// - Returns: a text for who ran the command. Not for the system log
public func bugPrompt(_ message: String = "", fileId: MyFileId = #myFileId) -> String {
    errorText(message, isDie: false, fileId: fileId).report
}

func errorText(_ __message: String, isDie: Bool, fileId: MyFileId = #myFileId) -> ErrorText {
    let stackTrace = StackTrace.now
    let now = Date.now
    func text(_ event: String?) -> String { errorText(__message, event: event, isDie: isDie, fileId: fileId, now: now, stackTrace: "\(stackTrace)") }
    return ErrorText(report: text(refreshSessionEvent?.descriptionWithArguments), systemLog: text(refreshSessionEvent?.description))
}

private func errorText(_ __message: String, event: String?, isDie: Bool, fileId: MyFileId, now: Date, stackTrace: String) -> String {
    let _message = __message.contains("\n") ? "\n" + __message.prefixLines(with: "    ") : __message
    let thread = Thread.current
    return """
        Please report to:
            https://github.com/\(marSpaceRepository)/issues
            Please describe what you did to trigger this error

        Message: \(_message)
        Version: \(aeroSpaceAppVersion)
        Git hash: \(gitHash)
        refreshSessionEvent: \(event.prettyDescription)
        Date: \(now)
        Thread name: \(thread.name.prettyDescription)
        Is main thread: \(thread.isMainThread)
        axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken.prettyDescription)
        macOS version: \(ProcessInfo().operatingSystemVersionString)
        Coordinate: \(fileId.file):\(fileId.line):\(fileId.column) \(fileId.function)
        While ending because of an earlier error: \(!errorsThatEndTheProcess.isEmpty)
        cli: \(isCli)
        die: \(isDie)
        Monitor count: \(NSScreen.screens.count)
        Displays have separate spaces: \(NSScreen.screensHaveSeparateSpaces)

        Stacktrace:
        \(stackTrace)
        """
}

public func dieT<T>(_ __message: String = "", fileId: MyFileId = #myFileId) -> T {
    let message = beforeEnding(with: errorText(__message, isDie: true, fileId: fileId), terminationHandler) { report, isDuringTermination in
        if isUnitTest || !isServer { return }
        showMessageInGui(
            filenameIfConsoleApp: isDuringTermination
                ? "aerospace-runtime-error-recursion.txt"
                : "aerospace-runtime-error.txt",
            title: "\(aeroSpaceAppName) Runtime Error",
            message: report,
        )
    }
    fatalError("\n" + message, file: fileId.file, line: fileId.line)
}

/// The windows come back to the screen first: nothing else does that for the user. To tell the error writes a file and opens an app, which can fail, or take
/// its time.
///
/// An error in here doesn't begin again: it's told together with the first one, which nobody would hear of otherwise. If even that fails, only the crash report
/// of macOS has it
/// - Parameters:
///   - tell: the report for the user, and whether it's of an error in here
/// - Returns: the message to end with, which the system log gets
func beforeEnding(with error: ErrorText, _ handler: (any TerminationHandler)?, tell: (_ report: String, _ isDuringTermination: Bool) -> Void) -> String {
    let earlier = errorsThatEndTheProcess
    let text = earlier.last.map(error.with(earlier:)) ?? error
    let errors = earlier + [text]
    if earlier.isEmpty, let handler {
        MainActor.runSync { // Not a task: the errors are set in there
            $errorsThatEndTheProcess.withValue(errors) { handler.beforeTermination() }
        }
    }
    if earlier.count < 2 {
        $errorsThatEndTheProcess.withValue(errors) { tell(text.report, !earlier.isEmpty) }
    }
    return text.systemLog
}

extension MainActor {
    static func runSync(block: @escaping @MainActor () -> ()) {
        switch Thread.isMainThread {
            case true: MainActor.assumeIsolated(block)
            case false: DispatchQueue.main.asyncAndWait { block() }
        }
    }
}

public enum RefreshSessionEvent: Sendable, CustomStringConvertible {
    case globalObserver(String)
    case globalObserverLeftMouseUp
    case menuBarButton
    /// A click, a drop or a key on a picture of the desk
    /// - Parameter keepsTheKeyboard: the user goes on in the window of MarSpace: a window that gets the focus of MarSpace doesn't come to
    ///   the front. It gets the keyboard when that window closes
    case deskAction(keepsTheKeyboard: Bool)
    case settingsChanged
    case hotkeyBinding
    case startup
    case socketServer(any CmdArgs)
    case resetManipulatedWithMouse
    case ax(String)
    case focusFollowsMouse
    case popupRecheck
    case frameReadBack
    case trackpadScroll
    /// An app that didn't answer in time answers again, see `MacApp.answerDeadline`
    case appAnswered

    public var isStartup: Bool {
        if case .startup = self { return true } else { return false }
    }

    public var isFocusFollowsMouse: Bool {
        if case .focusFollowsMouse = self { return true } else { return false }
    }

    public var keepsTheKeyboard: Bool {
        if case .deskAction(keepsTheKeyboard: true) = self { return true } else { return false }
    }

    /// For the system log, which every administrator of the Mac can read, and which is sent along with a diagnostic report: a command has its name only. Its
    /// arguments are what the user, or a script of theirs, wrote. Which command is slow is told by its name and the numbers of its session.
    ///
    /// No `default`: whoever adds an event decides here whether its text is the user's
    public var description: String {
        switch self {
            case .ax(let str): "ax(\(str))"
            case .globalObserver(let str): "globalObserver(\(str))"
            case .globalObserverLeftMouseUp: "globalObserverLeftMouseUp"
            case .hotkeyBinding: "hotkeyBinding"
            case .menuBarButton: "menuBarButton"
            case .deskAction: "deskAction"
            case .settingsChanged: "settingsChanged"
            case .resetManipulatedWithMouse: "resetManipulatedWithMouse"
            case .socketServer(let args): "socketServer: \(type(of: args).info.kind.rawValue)"
            case .startup: "startup"
            case .focusFollowsMouse: "focusFollowsMouse"
            case .popupRecheck: "popupRecheck"
            case .frameReadBack: "frameReadBack"
            case .trackpadScroll: "trackpadScroll"
            case .appAnswered: "appAnswered"
        }
    }

    /// For the user only, never for a log
    var descriptionWithArguments: String {
        if case .socketServer(let args) = self { "socketServer: \(args)" } else { description }
    }
}

@inlinable public func die(_ message: String = "", fileId: MyFileId = #myFileId) -> Never {
    dieT(message, fileId: fileId)
}

public func check(_ condition: Bool, _ message: @autoclosure () -> String = "", fileId: MyFileId = #myFileId) {
    if !condition {
        die(message(), fileId: fileId)
    }
}

extension CaseIterable where Self: RawRepresentable, RawValue == String {
    public static var cliArgsCases: [String] { allCases.map(\.rawValue) }
    public static var unionLiteral: String { cliArgsCases.joinedCliArgs }
}

extension [String] {
    public var joinedCliArgs: String { "(" + self.joined(separator: "|") + ")" }
}

extension Int {
    public func toDouble() -> Double { Double(self) }
}

extension String {
    public func removePrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }

    public func prependLines(_ prefix: String) -> String {
        split(separator: "\n").map { prefix + $0 }.joined(separator: "\n")
    }
}

extension Bool {
    /// Implication
    /// | a     | b     | a.implies(b) |
    /// |-------|-------|--------------|
    /// | false | false | true         |
    /// | false | true  | true         |
    /// | true  | false | false        |
    /// | true  | true  | true         |
    public func implies(_ mustHold: @autoclosure () -> Bool) -> Bool { !self || mustHold() }
}

extension URL {
    public func open(with url: URL) {
        NSWorkspace.shared.open([self], withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

public func eprint(_ msg: String) {
    try? FileHandle.standardError.write(contentsOf: Data((msg + "\n").utf8)) // Like fputs: a closed stderr isn't an error
}

public func exit(_ exitCode: Int32, out: String? = nil, err: String? = nil) -> Never {
    exitT(exitCode, out: out, err: err)
}

public func exitT<T>(_ exitCode: Int32, out: String? = nil, err: String? = nil) -> T {
    if let out { print(out) }
    if let err { eprint(err) }
    exit(exitCode)
}

/// 'id' stands for 'identity'. It's a common name in functional programming
public func id<T>(_ t: T) -> T { t }

@inlinable public func zipIfCountsAreEqual<C1, C2>(_ c1: C1, _ c2: C2) -> Zip2Sequence<C1, C2>? where C1: Collection, C2: Collection {
    switch c1.count == c2.count {
        case true: zip(c1, c2)
        case false: nil
    }
}
