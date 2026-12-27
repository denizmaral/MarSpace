import AppKit
import Darwin
import Foundation

public let socketPath = serverSocketPath(app: aeroSpaceAppId)
public func serverSocketPath(app: String) -> String { "/tmp/\(app)-\(unixUserName).sock" }
public let unixUserName = NSUserName()
/// What MarSpace writes for itself. Of the user, unlike /tmp: another user can have made a folder there before, and reads what is written into it
public let cachesFolder = URL.cachesDirectory.appending(path: aeroSpaceAppId, directoryHint: .isDirectory)
public let mainModeId = "main"

@TaskLocal
public var refreshSessionEvent: RefreshSessionEvent? = nil

/// The error that ends the process, while ``beforeEnding(with:_:tell:)`` does what comes before that, and the errors on the way
@TaskLocal
private var errorsThatEndTheProcess: [String] = []

/// For the user, who is asked to post it, and for the message with which the process ends, which the Swift runtime writes into the system log too: of the command
/// that ran it has the name only
public func bugPrompt(_ __message: String = "", isDie: Bool = false, fileId: MyFileId = #myFileId) -> String {
    let _message = __message.contains("\n") ? "\n" + __message.prefixLines(with: "    ") : __message
    let thread = Thread.current
    return """
        Please report to:
            https://github.com/\(marSpaceRepository)/issues
            Please describe what you did to trigger this error

        Message: \(_message)
        Version: \(aeroSpaceAppVersion)
        Git hash: \(gitHash)
        refreshSessionEvent: \(refreshSessionEvent.prettyDescription)
        Date: \(Date.now)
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
        \(StackTrace.now)
        """
}

public func dieT<T>(_ __message: String = "", fileId: MyFileId = #myFileId) -> T {
    let message = beforeEnding(with: bugPrompt(__message, isDie: true, fileId: fileId), terminationHandler) { message, isDuringTermination in
        if isUnitTest || !isServer { return }
        showMessageInGui(
            filenameIfConsoleApp: isDuringTermination
                ? "aerospace-runtime-error-recursion.txt"
                : "aerospace-runtime-error.txt",
            title: "\(aeroSpaceAppName) Runtime Error",
            message: message,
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
///   - tell: the message, and whether it's of an error in here
/// - Returns: the message
func beforeEnding(with error: String, _ handler: (any TerminationHandler)?, tell: (_ message: String, _ isDuringTermination: Bool) -> Void) -> String {
    let earlier = errorsThatEndTheProcess
    let message = earlier.last.map { "\(error)\n\nIt happened while the process was about to end because of this error:\n\n\($0)" } ?? error
    let errors = earlier + [message]
    if earlier.isEmpty, let handler {
        MainActor.runSync { // Not a task: the errors are set in there
            $errorsThatEndTheProcess.withValue(errors) { handler.beforeTermination() }
        }
    }
    if earlier.count < 2 {
        $errorsThatEndTheProcess.withValue(errors) { tell(message, !earlier.isEmpty) }
    }
    return message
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
    /// The job that gave a floating window its frame failed
    case frameNotApplied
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

    /// For the system log, which every administrator of the Mac can read, and for the report of an error, which the user is asked to post: a command has its name only. Its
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
            case .frameNotApplied: "frameNotApplied"
            case .trackpadScroll: "trackpadScroll"
            case .appAnswered: "appAnswered"
        }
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
