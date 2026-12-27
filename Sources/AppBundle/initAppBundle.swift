import AppKit
import AppUpdate
import Common
import Foundation
import Synchronization

@MainActor public func initAppBundle() {
    // One after the other, and before anything else: AppKit starts the menu bar item without waiting for the task below
    let arguments = Array(CommandLine.arguments.dropFirst())
    SingleJob(arguments: arguments)?.run()
    processRole = .server
    initServerArgs(arguments)
    SingleInstance.claimOrEnd()
    if !isDebug { CrashWatch.shared.start(serverArgs.options) }
    Task.startUnstructured {
        initTerminationHandler()
        if let version = serverArgs.failedUpdate { UpdateController.shared.cameBack(insteadOf: version) }
        await WindowControlPermission.shared.waitUntilGranted_nonCancellable()
        EngineState.shared.mayControlWindows = true
        if isDebug {
            await toggleReleaseServerIfDebug(.off)
            interceptTermination(SIGINT)
        }

        _ = await reloadConfig_nonCancellable()
        startObservingKeyboardLayout()

        WindowPlacementStore.restoreWorkspaceLayoutsOfPreviousRun() // Before the first window and the first command
        TrackpadColumnScrolling.start()
        startUnixSocketServer()
        GlobalObserver.initObserver()
        MissionControl.observe()
        Workspace.garbageCollectUnusedWorkspaces() // init workspaces
        for monitor in Monitor.all {
            _ = monitor.getWorkspacesContainerOrCreate().children.filterIsInstance(of: Workspace.self)
                .min()?
                .focusWorkspace()
        }
        // Before every other session: a hotkey that is pressed meanwhile waits (see SessionQueue)
        try? await SessionQueue.shared.exclusively(.startup, SessionName(.heavy, .startup)) {
            await runHeavyCompleteRefreshSession(
                .startup,
                // It's important for the first initialization to be non cancellable
                // to make sure that isStartup propagates to all places
                assumeCancellable: false,
                layoutWorkspaces: false,
            )
        }
        defer {
            RestartClock.stop()
            // The debug app isn't watched, and the record in their common folder is that of the release
            if !isDebug { Task.startUnstructured { @MainActor in await CrashWatch.tellAboutTheRestart() } }
        }
        try await runLightSession(.startup, .forceRun) {
            _ = await config.afterStartupCommand.run(.defaultEnv, .emptyStdin)
        }
    }
}

var isStartup: Bool { refreshSessionEvent?.isStartup == true }

struct ServerArgs: Equatable, Sendable {
    var options = LaunchOptions()
    /// The version that MarSpace should have come back as, see ``RelaunchRequest``. The user can't start it with this, only the version that is
    /// started with it does
    var failedUpdate: ReleaseVersion? = nil

    static let failedUpdateFlag = "--update-failed"

    enum Parsed: Equatable {
        case run(ServerArgs)
        case print(String)
        case refused(String)
    }

    static func parse(_ args: [String]) -> Parsed {
        if args.contains(where: { $0 == "-h" || $0 == "--help" }) { return .print(serverHelp) }
        var result = ServerArgs()
        var index = 0
        while index < args.count {
            let current = args[index]
            index += 1
            switch current {
                case "--version", "-v": return .print("\(aeroSpaceAppVersion) \(gitHash)")
                case LaunchOptions.readOnlyFlag: result.options.isReadOnly = true
                case failedUpdateFlag:
                    guard let version = args.getOrNil(atIndex: index).flatMap({ ReleaseVersion($0) }) else { return .refused("\(failedUpdateFlag) needs a version") }
                    result.failedUpdate = version
                    index += 1
                case "-NSDocumentRevisionsDebugMode" where isDebug:
                    // Skip Xcode CLI args.
                    // Usually it's '-NSDocumentRevisionsDebugMode NO'/'-NSDocumentRevisionsDebugMode YES'
                    while args.getOrNil(atIndex: index)?.starts(with: "-") == false { index += 1 }
                default: return .refused("Unrecognized flag \(current.singleQuoted)")
            }
        }
        return .run(result)
    }
}

private let serverHelp = """
    USAGE: \(CommandLine.arguments.first ?? "MarSpace.app/Contents/MacOS/MarSpace") [<options>]

    OPTIONS:
      -h, --help              Print help
      -v, --version           Print the version of MarSpace

      --read-only             Disable window management.
                              Useful if you want to use only debug-windows or other query commands.
    """

/// Set once at the start, read on the threads of the apps too
private let _serverArgs = Mutex(ServerArgs())
var serverArgs: ServerArgs { _serverArgs.withLock { $0 } }
private func initServerArgs(_ args: [String]) {
    switch ServerArgs.parse(args) {
        case .run(let args): _serverArgs.withLock { $0 = args }
        case .print(let text): exit(EXIT_CODE_ZERO, out: text)
        case .refused(let reason): exit(EXIT_CODE_TWO, err: reason)
    }
}
