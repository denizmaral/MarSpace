@testable import AppBundle
@testable import AppUpdate
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct RelaunchTest {
    /// Two folders with a file each stand for the apps: which one is where, and which one is gone
    private struct Apps {
        let root = FileManager.default.temporaryDirectory.appending(path: "RelaunchTest-\(UUID().uuidString)")
        let update: SwappedUpdate
        var installed: URL { update.installed }

        /// As it is after the swap
        init() throws {
            let staged = StagedUpdate(version: "1.0.1", folder: root.appending(path: "staged"))
            update = SwappedUpdate(staged, root.appending(path: "Applications/MarSpace.app"))
            for (app, name) in [(update.installed, "new"), (update.oldApp, "old")] {
                try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
                try Data(name.utf8).write(to: app.appending(path: "name"))
            }
        }

        func name(_ app: URL) -> String? { try? String(contentsOf: app.appending(path: "name"), encoding: .utf8) }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    /// Runs the helper for a process that has ended already
    /// - Returns: what was opened, each with its arguments
    private func run(_ apps: Apps, _ outcome: RelaunchRequest.Outcome, _ options: LaunchOptions = LaunchOptions(), refused: Set<String> = []) async throws -> [String] {
        let ended = Process()
        ended.executableURL = URL(filePath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        var opened: [String] = []
        await RelaunchRequest(parent: ended.processIdentifier, app: apps.installed, options: options, outcome: outcome).run { app, arguments in
            let name = apps.name(app) ?? ""
            opened.append(([name] + arguments).joined(separator: " "))
            if refused.contains(name) { throw CocoaError(.executableNotLoadable) }
        }
        return opened
    }

    @Test func testTheNewAppIsOpenedAsTheUserStartedTheOldOne() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        assertEquals(try await run(apps, .swapped(apps.update), LaunchOptions(isReadOnly: true)), ["new --read-only"])
        assertEquals(apps.name(apps.installed), "new")
        assertEquals(apps.name(apps.update.oldApp), nil)
    }

    @Test func testTheOldAppComesBackIfMacOSRefusesTheNewOne() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        assertEquals(try await run(apps, .swapped(apps.update), refused: ["new"]), [
            "new", "old --update-failed 1.0.1",
        ])
        assertEquals(apps.name(apps.installed), "old")
        assertEquals(apps.name(apps.update.oldApp), nil)
    }

    @Test func testTheOldAppIsOpenedFromWhereItIsIfItDoesNotGetItsPlaceBack() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        try FileManager.default.removeItem(at: apps.installed) // Somebody removed the new app meanwhile
        let opened = try await run(apps, .swapped(apps.update), refused: [""])
        assertEquals(opened.last, "old --update-failed 1.0.1")
        assertEquals(apps.name(apps.update.oldApp), "old")
    }

    @Test func testTheOldAppIsOpenedIfNothingWasSwapped() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        try apps.update.swapBack()
        assertEquals(try await run(apps, .notSwapped("1.0.1")), ["old --update-failed 1.0.1"])
    }

    /// It opens nothing while MarSpace still runs: two would move the windows
    @Test func testItWaitsForTheEndOfMarSpace() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        let marSpace = Process()
        marSpace.executableURL = URL(filePath: "/bin/sleep")
        marSpace.arguments = ["60"]
        try marSpace.run()
        var isOpen = false
        let job = Task.startUnstructured { @MainActor in
            await RelaunchRequest(parent: marSpace.processIdentifier, app: apps.installed, options: LaunchOptions(), outcome: .swapped(apps.update))
                .run(open: { _, _ in isOpen = true }, isRunning: { kill(marSpace.processIdentifier, 0) == 0 })
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!isOpen)
        marSpace.terminate()
        await job.value
        #expect(isOpen)
    }

    /// Its lock refuses a new one, and in the end there would be none
    @Test func testAQuestionThatFailsIsntTheEndOfMarSpace() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        var asked = 0, askedBefore: [Int] = []
        // Nobody but the system may ask about launchd
        await RelaunchRequest(parent: 1, app: apps.installed, options: LaunchOptions(), outcome: .swapped(apps.update)).run(
            open: { _, _ in askedBefore.append(asked) },
            isRunning: {
                asked += 1
                return asked < 3
            },
        )
        assertEquals(askedBefore, [3])
    }

    /// MarSpace has ended, and its number is that of another process
    @Test func testAnotherProcessIsntWaitedFor() async throws {
        let apps = try Apps()
        defer { apps.remove() }
        let other = try Script("read")
        defer { other.end() }
        var isOther: [Bool] = []
        await RelaunchRequest(parent: other.pid, app: apps.installed, options: LaunchOptions(), outcome: .swapped(apps.update))
            .run { _, _ in isOther.append(other.isRunning) }
        assertEquals(isOther, [true])
    }

    /// What the old process says is what the helper reads, whatever is in the path
    @Test func testTheRequestSurvivesTheCommandLine() throws {
        let update = SwappedUpdate(StagedUpdate(version: "1.0.1", folder: URL(filePath: "/tmp/a \"b\" 'c' ü/")), URL(filePath: "/Applications/Mar Space.app"))
        for outcome: RelaunchRequest.Outcome in [.swapped(update), .notSwapped("1.0.1")] {
            let request = RelaunchRequest(parent: 42, app: update.installed, options: LaunchOptions(isReadOnly: true), outcome: outcome)
            let process = try request.process(update.oldApp)
            assertEquals(SingleJob(arguments: try #require(process.arguments)), .relaunch(request))
        }
        let watch = WatchRequest(parent: 42, app: update.installed, options: LaunchOptions(isReadOnly: true), record: URL(filePath: "/tmp/a \"b\"/Crashes.json"))
        assertEquals(SingleJob(arguments: try #require(try watch.process(update.oldApp).arguments)), .watch(watch))
        assertEquals(SingleJob(arguments: SingleJob.answerPermissionArguments), .answerPermission)
        assertEquals(SingleJob(arguments: ["--read-only"]), nil)
        assertEquals(SingleJob(arguments: []), nil)
    }

    /// launchd ends the process group of a MarSpace that was started at login together with it
    @Test func testTheHelperHasAProcessGroupOfItsOwn() throws {
        let apps = try Apps()
        defer { apps.remove() }
        let binaries = apps.update.oldApp.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexec /bin/sleep 60\n".utf8).write(to: binaries.appending(path: "MarSpace"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaries.appending(path: "MarSpace").path)
        let request = RelaunchRequest(parent: myPid, app: apps.installed, options: LaunchOptions(), outcome: .swapped(apps.update))
        let process = try request.process(binaries.appending(path: "MarSpace"))
        try process.run()
        defer { process.terminate() }
        assertEquals(getpgid(process.processIdentifier), process.processIdentifier)
    }

    @Test func testTheArgumentsOfMarSpace() {
        assertEquals(ServerArgs.parse([]), .run(ServerArgs()))
        // An old version starts a new one with these: they are frozen
        assertEquals(ServerArgs.parse(["--read-only"]), .run(ServerArgs(options: LaunchOptions(isReadOnly: true))))
        assertEquals(ServerArgs.parse(["--read-only", "--update-failed", "1.0.1"]), .run(ServerArgs(options: LaunchOptions(isReadOnly: true), failedUpdate: "1.0.1")))
        guard case .refused = ServerArgs.parse(["--update-failed"]), case .refused("Unrecognized flag '--other'") = ServerArgs.parse(["--read-only", "--other"]) else {
            Issue.record("accepted")
            return
        }
    }
}
