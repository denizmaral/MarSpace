import Common
import Foundation

/// MarSpace starts its own binary for what it can't do itself. Such a process does its job and ends: it manages no windows
enum SingleJob: Equatable {
    /// macOS may give a running process an old answer
    case answerPermission
    /// A process can't open its own app after its end
    case relaunch(RelaunchRequest)
    /// Nor find out that it crashed
    case watch(WatchRequest)

    private static let permissionFlag = "--is-window-control-granted"

    /// - Parameter arguments: without the executable. nil: MarSpace itself
    init?(arguments: [String]) {
        if arguments == Self.answerPermissionArguments {
            self = .answerPermission
        } else if let request = RelaunchRequest(arguments: arguments) {
            self = .relaunch(request)
        } else if let request = WatchRequest(arguments: arguments) {
            self = .watch(request)
        } else {
            return nil
        }
    }

    static let answerPermissionArguments = [permissionFlag]

    @MainActor
    func run() -> Never {
        switch self {
            case .answerPermission: WindowControlPermission.exitWithAnswer()
            case .relaunch(let request): onlyDo(endingWith: EXIT_SUCCESS) { await request.run() }
            case .watch(let request): onlyDo(endingWith: EXIT_SUCCESS) { await request.run() }
        }
    }
}

/// A job for a process that outlives MarSpace, in one argument. It runs the code of the version that asks for it: this isn't frozen
protocol JobRequest: Codable {
    static var flag: String { get }
    /// The MarSpace that asks for it
    var parent: pid_t { get }
}

extension JobRequest {
    init?(arguments: [String]) {
        guard arguments.count == 2, arguments[0] == Self.flag, let request = try? JSONDecoder().decode(Self.self, from: Data(arguments[1].utf8)) else { return nil }
        self = request
    }

    /// Once MarSpace has ended, launchd is the parent, and the number of MarSpace can be that of another process
    var isParentRunning: Bool { getppid() == parent }

    /// It isn't started yet
    func process(from app: URL) throws -> Process {
        guard let executable = Bundle.main.executableURL else { throw CocoaError(.executableNotLoadable) }
        return try process(app.appending(path: "Contents/MacOS/\(executable.lastPathComponent)"))
    }

    /// Foundation gives it a process group of its own. launchd ends the group of a MarSpace that was started at login together with it
    func process(_ executable: URL) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = [Self.flag, String(decoding: try JSONEncoder().encode(self), as: UTF8.self)]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        return process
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
