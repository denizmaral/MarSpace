import AppKit
import Common

struct SearchCommand: Command {
    let args: SearchCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        SearchPanel.shared.toggle()
        return .succ
    }
}
