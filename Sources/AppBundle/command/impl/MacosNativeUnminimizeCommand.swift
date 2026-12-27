import Common

/// It only asks, like ``MacosNativeMinimizeCommand``
struct MacosNativeUnminimizeCommand: Command {
    let args: MacosNativeUnminimizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let window = macosMinimizedWindowsContainer.nextToBringBack else { return .fail(io.err("No window is minimized")) }
        window.askToComeBackFromTheDock()
        return .succ
    }
}
