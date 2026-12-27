import Common
import Foundation

/// MarSpace starts its own binary for what it can't do itself. Such a process does its job and ends: it manages no windows
enum SingleJob: Equatable {
    /// macOS may give a running process an old answer
    case answerPermission
    /// A process can't open its own app after its end
    case relaunch(RelaunchRequest)

    private static let permissionFlag = "--is-window-control-granted"

    /// - Parameter arguments: without the executable. nil: MarSpace itself
    init?(arguments: [String]) {
        switch arguments.first {
            case Self.permissionFlag where arguments.count == 1: self = .answerPermission
            case RelaunchRequest.flag:
                guard arguments.count == 2, let request = try? JSONDecoder().decode(RelaunchRequest.self, from: Data(arguments[1].utf8)) else { return nil }
                self = .relaunch(request)
            default: return nil
        }
    }

    static let answerPermissionArguments = [permissionFlag]

    @MainActor
    func run() -> Never {
        switch self {
            case .answerPermission: WindowControlPermission.exitWithAnswer()
            case .relaunch(let request):
                onlyDo(endingWith: EXIT_SUCCESS) { await request.run() }
        }
    }
}

/// For a process that never becomes an app
@MainActor
func onlyDo(endingWith exitCode: Int32, _ job: @escaping @MainActor () async -> Void) -> Never {
    Task.startUnstructured { @MainActor in
        await job()
        exit(exitCode)
    }
    dispatchMain()
}
