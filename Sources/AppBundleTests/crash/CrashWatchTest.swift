@testable import AppBundle
@testable import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct CrashWatchTest {
    private let root = FileManager.default.temporaryDirectory.appending(path: "CrashWatchTest-\(UUID().uuidString)")
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private var file: CrashRecordFile { CrashRecordFile(url: root.appending(path: "MarSpace/Crashes.json")) }
    private var app: URL { root.appending(path: "MarSpace.app") }

    private func makeApp() throws { try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true) }
    private func remove() { try? FileManager.default.removeItem(at: root) }

    /// - Returns: what the user would see
    private func act(
        on end: ProcessEnd = .signaled(SIGSEGV), minutes: Double = 0, isRefused: Bool = false, takesTheOffer: Bool = false, isAlertShown: Bool = true, record: URL? = nil,
    ) async -> [String] {
        var seen: [String] = []
        await WatchRequest(parent: 1, app: app, options: LaunchOptions(isReadOnly: true), record: record ?? file.url).act(
            on: end, at: now + minutes * 60,
            open: {
                seen.append("opens \($0.lastPathComponent) \($1.joined(separator: " ")), recorded: \(file.read().isRestarting)")
                if isRefused { throw CocoaError(.executableNotLoadable) }
            },
            offer: { title, _ in
                seen.append(title)
                if !isAlertShown { throw AlertNotShown(status: 5) }
                return takesTheOffer
            },
        )
        return seen
    }

    private static let opens = "opens MarSpace.app --read-only, recorded: true"

    // MARK: Restart or not

    @Test func testACrashBringsMarSpaceBackAsTheUserStartedIt() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(), [Self.opens])
        assertEquals(file.read(), CrashRecord(crashes: [.init(at: now, signal: SIGSEGV)], isRestarting: true))
    }

    @Test func testNoOtherEndDoes() async throws {
        try makeApp()
        defer { remove() }
        for end: ProcessEnd in [.exited(0), .exited(2), .signaled(SIGKILL), .signaled(SIGTERM), .unknown] { assertEquals(await act(on: end), []) }
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func testTheThirdCrashWithinTenMinutesIsTheLast() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(), [Self.opens])
        assertEquals(await act(minutes: 4), [Self.opens])
        assertEquals(await act(minutes: 9), ["\(aeroSpaceAppName) crashed 3 times and isn't started again"])
        #expect(!file.read().isRestarting) // A start by hand isn't the end of a restart
    }

    @Test func testCrashesNowAndThenNeverEndIt() async throws {
        try makeApp()
        defer { remove() }
        for minutes in stride(from: 0.0, to: 60, by: 6) { assertEquals(await act(minutes: minutes), [Self.opens]) }
    }

    /// The clock was set back by an hour: the crashes are in the future
    @Test func testAClockThatWasSetBackDoesntCountForever() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [60.0, 61] { assertEquals(await act(minutes: minutes), [Self.opens]) }
        assertEquals(await act(minutes: 0), [Self.opens])
    }

    @Test func testTheUserCanStartItAllTheSame() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [0.0, 1] { _ = await act(minutes: minutes) }
        assertEquals(await act(minutes: 2, takesTheOffer: true), [
            "\(aeroSpaceAppName) crashed 3 times and isn't started again", "opens MarSpace.app --read-only, recorded: false",
        ])
        assertEquals(file.read(), CrashRecord())
    }

    // MARK: What goes wrong

    /// Nothing would end the restarts
    @Test func testACrashThatCantBeRecordedIsTheLast() async throws {
        try makeApp()
        defer { remove() }
        try Data().write(to: root.appending(path: "file"))
        assertEquals(await act(record: root.appending(path: "file/Crashes.json")), ["\(aeroSpaceAppName) crashed and isn't started again"])
    }

    @Test func testARefusalOfMacOSIsTold() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(isRefused: true), [Self.opens, "\(aeroSpaceAppName) crashed, and macOS doesn't open it again"])
        assertEquals(file.read().crashes.count, 1)
        assertEquals(await notices(), [])
    }

    /// Nobody was asked, so nobody said yes
    @Test func testAnAlertThatIsntShownStartsNothing() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [0.0, 1] { _ = await act(minutes: minutes) }
        assertEquals(await act(minutes: 2, takesTheOffer: true, isAlertShown: false), ["\(aeroSpaceAppName) crashed 3 times and isn't started again"])
        assertEquals(file.read().crashes.count, 3)
    }

    /// The user has removed it while it ran
    @Test func testWithoutTheAppNothingIsSaid() async {
        defer { remove() }
        for minutes in [0.0, 1, 2] { assertEquals(await act(minutes: minutes), []) }
        assertEquals(await notices(), [])
    }

    @Test func testARecordOfAnotherVersionIsReadAndADamagedOneIsEmpty() throws {
        defer { remove() }
        try file.write(CrashRecord()) // Makes the folder
        try Data(#"{"crashes": [{"at": 5, "signal": 11, "later": 1}], "isRestarting": true, "later": 2}"#.utf8).write(to: file.url)
        assertEquals(file.read(), CrashRecord(crashes: [.init(at: Date(timeIntervalSinceReferenceDate: 5), signal: 11)], isRestarting: true))
        try Data("{".utf8).write(to: file.url)
        assertEquals(file.read(), CrashRecord())
    }

    /// The debug app has the same folder, and must not take the mark of the release
    @Test func testEachAppHasARecordOfItsOwn() {
        assertEquals(CrashRecordFile.applicationSupport.url.lastPathComponent, "com.denizmaral.MarSpace.debug.crashes.json")
    }

    // MARK: After the restart

    private func notices(minutes: Double = 0) async -> [String] {
        var notices: [String] = []
        await CrashWatch.tellAboutTheRestart(file, at: now + minutes * 60) { title, _ in
            notices.append(title)
            return true
        }
        return notices
    }

    @Test func testTheRestartIsToldOnce() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await notices(), [])
        _ = await act()
        assertEquals(await notices(), ["\(aeroSpaceAppName) crashed and was started again"])
        assertEquals(await notices(), [])
        assertEquals(file.read().crashes.count, 1) // It counts for the next one
    }

    /// The user quit before the windows were arranged, and starts it the next day
    @Test func testAStartByHandIsntTheEndOfAnOldCrash() async throws {
        try makeApp()
        defer { remove() }
        _ = await act()
        assertEquals(await notices(minutes: 24 * 60), [])
        assertEquals(await notices(), [])
    }

    // MARK: The process

    @Test func testMarSpaceGoesOnWithoutIt() {
        let watch = CrashWatch()
        watch.start { throw CocoaError(.executableNotLoadable) }
        #expect(!watch.isWatched)
        watch.end()
    }

    /// The binary itself, as the child of a process that ends. By SIGKILL: of a crash macOS would write a report. There is no app that it could open
    @Test func testTheRealProcessSeesTheEndOfItsParent() async throws {
        try makeApp()
        defer { remove() }
        final class InThisBundle {}
        let binary = Bundle(for: InThisBundle.self).bundleURL.deletingLastPathComponent().appending(path: "AeroSpaceApp")
        let output = root.appending(path: "output")
        // The parent is written as in the script of the shell
        func watch(_ parent: String) async throws -> [String] {
            let request = WatchRequest(parent: 0, app: root.appending(path: "None.app"), options: LaunchOptions(), record: file.url)
            let job = try #require(try request.process(binary).arguments).last.orDie().replacing(#""parent":0"#, with: #""parent":PARENT"#)
            #expect(job.contains("PARENT"))
            let shell = Process()
            shell.executableURL = URL(filePath: "/bin/zsh")
            // It ends once the other one is watching, however long that takes
            shell.arguments = ["-fc", #"sleep 1 & other=$!; "$1" "$2" "${3/PARENT/"# + parent + #"}" > "$4" & until [[ -s "$4" ]]; do sleep 0.01; done; echo $! >> "$4.pid"; kill -KILL $$"#,
                               "zsh", binary.path, WatchRequest.flag, job, output.path]
            try shell.run()
            shell.waitUntilExit()
            let watcher = try #require(pid_t(String(contentsOf: output.appendingPathExtension("pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
            _ = await ProcessEnd.of(watcher)
            defer { for file in [output, output.appendingPathExtension("pid")] { try? FileManager.default.removeItem(at: file) } }
            return try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        assertEquals(try await watch("$$"), [WatchRequest.ready, "signaled(9)"])
        assertEquals(try await watch("$other"), [WatchRequest.ready, "unknown"]) // A process that runs, but isn't its parent
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }
}
