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

    /// - Returns: what the user would see, and then what became of it
    private func act(
        on end: ProcessEnd = .signaled(SIGSEGV), minutes: Double = 0, isRefused: Bool = false, takesTheOffer: Bool = false, isAlertShown: Bool = true, isRemovedMeanwhile: Bool = false, record: URL? = nil,
    ) async -> [String] {
        var seen: [String] = []
        let outcome = await WatchRequest(parent: 1, app: app, options: LaunchOptions(isReadOnly: true), record: record ?? file.url).act(
            on: .ended(end), at: now + minutes * 60,
            open: {
                seen.append("opens \($0.lastPathComponent) \($1.joined(separator: " ")), recorded: \(file.read().isRestarting)")
                if isRefused { throw CocoaError(.executableNotLoadable) }
            },
            ask: { title, _, offer in
                seen.append("\(title) [\(offer ?? "OK")]")
                if !isAlertShown { throw AlertNotShown(status: 5) }
                if isRemovedMeanwhile { try FileManager.default.removeItem(at: app) }
                return takesTheOffer && offer != nil
            },
        )
        return seen + ["\(outcome)"]
    }

    private static let opens = "opens MarSpace.app --read-only, recorded: true"
    private static func asks(_ title: String) -> String { "\(aeroSpaceAppName) \(title) [Start \(aeroSpaceAppName)]" }

    // MARK: Restart or not

    @Test func testACrashBringsMarSpaceBackAsTheUserStartedIt() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(), [Self.opens, "opened"])
        assertEquals(file.read(), CrashRecord(crashes: [.init(at: now, signal: SIGSEGV)], isRestarting: true))
    }

    @Test func testNoOtherEndDoes() async throws {
        try makeApp()
        defer { remove() }
        for end: ProcessEnd in [.exited(0), .exited(2), .signaled(SIGKILL), .signaled(SIGTERM)] { assertEquals(await act(on: end), ["\(WatchRequest.Outcome.staysClosed(end))"]) }
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func testTheThirdCrashWithinTenMinutesIsTheLast() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(), [Self.opens, "opened"])
        assertEquals(await act(minutes: 4), [Self.opens, "opened"])
        assertEquals(await act(minutes: 9), [Self.asks("crashed 3 times and isn't started again"), "notWanted"])
        #expect(!file.read().isRestarting) // A start by hand isn't the end of a restart
    }

    @Test func testCrashesNowAndThenNeverEndIt() async throws {
        try makeApp()
        defer { remove() }
        for minutes in stride(from: 0.0, to: 60, by: 6) { assertEquals(await act(minutes: minutes), [Self.opens, "opened"]) }
    }

    /// The clock was set back by an hour: the crashes are in the future
    @Test func testAClockThatWasSetBackDoesntCountForever() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [60.0, 61] { assertEquals(await act(minutes: minutes), [Self.opens, "opened"]) }
        assertEquals(await act(minutes: 0), [Self.opens, "opened"])
    }

    @Test func testTheUserCanStartItAllTheSame() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [0.0, 1] { _ = await act(minutes: minutes) }
        assertEquals(await act(minutes: 2, takesTheOffer: true), [
            Self.asks("crashed 3 times and isn't started again"), "opens MarSpace.app --read-only, recorded: false", "opened",
        ])
        assertEquals(file.read(), CrashRecord())
    }

    // MARK: What goes wrong

    /// Nothing would end the restarts
    @Test func testACrashThatCantBeRecordedIsTheLast() async throws {
        try makeApp()
        defer { remove() }
        try Data().write(to: root.appending(path: "file"))
        assertEquals(await act(record: root.appending(path: "file/Crashes.json")), [Self.asks("crashed and isn't started again"), "notWanted"])
    }

    @Test func testARefusalOfMacOSIsTold() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(isRefused: true), [Self.opens, Self.asks("crashed, and macOS doesn't open it again"), "notWanted"])
        assertEquals(file.read().crashes.count, 1)
        assertEquals(await notices(), [])
    }

    /// The user clicked, and nothing would come. Once more, and without the button: it would go round and round
    @Test func testASecondRefusalIsToldToo() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(isRefused: true, takesTheOffer: true), [
            Self.opens, Self.asks("crashed, and macOS doesn't open it again"), "opens MarSpace.app --read-only, recorded: false",
            "\(aeroSpaceAppName) crashed, and macOS doesn't open it again [OK]", "notOpened",
        ])
    }

    /// The user has removed it while the alert was open. "Open it yourself" would be no help
    @Test func testAnAppThatIsRemovedWhileTheUserIsAskedIsGone() async throws {
        try makeApp()
        defer { remove() }
        assertEquals(await act(isRefused: true, takesTheOffer: true, isRemovedMeanwhile: true), [
            Self.opens, Self.asks("crashed, and macOS doesn't open it again"), "appIsGone",
        ])
    }

    /// Nobody was asked, so nobody said yes
    @Test func testAnAlertThatIsntShownStartsNothing() async throws {
        try makeApp()
        defer { remove() }
        for minutes in [0.0, 1] { _ = await act(minutes: minutes) }
        assertEquals(await act(minutes: 2, takesTheOffer: true, isAlertShown: false), [
            Self.asks("crashed 3 times and isn't started again"), "\(WatchRequest.Outcome.notAsked(AlertNotShown(status: 5).localizedDescription))",
        ])
        assertEquals(file.read().crashes.count, 3)
    }

    /// The user has removed it while it ran
    @Test func testWithoutTheAppNothingIsSaid() async {
        defer { remove() }
        for minutes in [0.0, 1, 2] { assertEquals(await act(minutes: minutes), ["appIsGone"]) }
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

    /// When it happens: in a crash later on nobody could say it anymore
    @Test func testTheEndOfTheWatchingProcessIsTold() async {
        let (ends, continuation) = AsyncStream<ProcessEnd>.makeStream()
        let watch = CrashWatch {
            continuation.yield($0)
            continuation.finish()
        }
        watch.start {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/false")
            return process
        }
        let deadline = DispatchWorkItem { @Sendable in continuation.finish() } // The test fails then, and not the run
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
        defer { deadline.cancel() }
        var told: [ProcessEnd] = []
        for await end in ends { told.append(end) }
        assertEquals(told, [.exited(1)])
    }

    @Test func testOnlyAWantedEndOfItIsNoError() {
        #expect(CrashWatch.isWanted(.signaled(SIGTERM))) // `killall MarSpace` too
        for end: ProcessEnd in [.exited(0), .exited(2), .signaled(SIGKILL), .signaled(SIGSEGV)] { #expect(!CrashWatch.isWanted(end)) }
    }

    /// The binary itself, as the child of a process that ends. By SIGKILL: of a crash macOS would write a report. There is no app that it could open
    @Test func testTheRealProcessActsOnTheEndOfItsParent() async throws {
        try makeApp()
        defer { remove() }
        final class InThisBundle {}
        let binary = Bundle(for: InThisBundle.self).bundleURL.deletingLastPathComponent().appending(path: "AeroSpaceApp")
        // The parent is written as in the script
        func watch(_ parent: String) async throws -> [String] {
            let request = WatchRequest(parent: 0, app: root.appending(path: "None.app"), options: LaunchOptions(), record: file.url)
            let job = try #require(try request.process(binary).arguments).last.orDie().replacing(#""parent":0"#, with: #""parent":PARENT"#)
            #expect(job.contains("PARENT"))
            let script = try Script(#""$1" "$2" "${3/PARENT/"# + parent + #"}" & wait"#, [binary.path, WatchRequest.flag, job])
            defer { script.end() }
            var lines: [String] = []
            for try await line in script.lines {
                lines.append(line)
                if line == WatchRequest.ready { kill(script.pid, SIGKILL) }
            }
            return lines
        }
        func told(_ outcome: WatchRequest.Outcome) -> String { "\(outcome)" }
        assertEquals(try await watch("$$"), [WatchRequest.ready, told(.staysClosed(.signaled(SIGKILL)))])
        // This process runs, but isn't its parent
        assertEquals(try await watch("\(myPid)"), [WatchRequest.ready, told(.notWatched(.isAnother))])
        // Nobody but the system may ask about launchd: it says so at once and ends
        assertEquals(try await watch("1"), [told(.notWatched(.failed(lastPosixError(EACCES))))])
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }
}
