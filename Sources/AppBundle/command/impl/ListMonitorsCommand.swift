import AppKit
import Common

struct ListMonitorsCommand: Command {
    let args: ListMonitorsCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false
    /*conforms*/ let isReadOnly = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let focus = globalFocus
        var result = globalSortedMonitorInfos
        if let focused = args.focused {
            result = result.filter { (monitor) in (monitor.visibleWorkspace == focus.workspace) == focused }
        }
        if let mouse = args.mouse {
            let mouseWorkspace = mouseLocation.monitorApproximation.visibleWorkspace
            result = result.filter { (monitor) in (monitor.visibleWorkspace == mouseWorkspace) == mouse }
        }

        return await args.print(count: result.count, io) { result.map(AeroObj.monitor) }
    }
}
