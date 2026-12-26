import AppKit
import Common

struct CloseCommand: Command {
    let args: CloseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err("Empty workspace"))
        }
        // todo bug: getAxWindowsCount doesn't count for macos native fullscreen windows
        // Access ax directly. Not cool :(
        if await args.quitIfLastWindow.andAsync({ @MainActor @Sendable in (try? await window.app.getAxWindowsCount(.nonCancellable)) == 1 }) {
            guard window.app.askToQuit() else {
                return .fail(io.err("Failed to quit '\(window.app.name ?? "Unknown app")'"))
            }
            // They go when the app has quit. It may ask back first, and stay
            for other in Workspace.all.flatMap(\.allLeafWindowsRecursive) where other.app.pid == window.app.pid { other.noteCloseRequest() }
            return .succ
        } else {
            window.askToClose()
            return .succ
        }
    }
}
