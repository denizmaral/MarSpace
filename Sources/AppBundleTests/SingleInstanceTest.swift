@testable import AppBundle
import Common
import Foundation
import Testing

/// With a lock of its own in a temporary folder, never that of a MarSpace that runs here
@MainActor
@Suite(.serializedGlobally)
struct SingleInstanceTest {
    private let folder = AppFolder(url: FileManager.default.temporaryDirectory.appending(path: "SingleInstanceTest-\(UUID().uuidString)"))
    /// For an answer that doesn't depend on the time
    private static let notLong: Duration = .milliseconds(10)
    private static let longEnough: Duration = .seconds(60)

    /// Another process with the lock: the kernel never refuses it to the one that has it already
    private final class Other {
        private let process = Process()
        var pid: pid_t { process.processIdentifier }

        /// - Parameter seconds: until it ends by itself
        init(_ folder: AppFolder, id: String, seconds: Double = 60) throws {
            let said = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/perl")
            // The struct flock of macOS: start, length, process, type, whence
            process.arguments = ["-MFcntl", "-e", """
                my $lock = pack("qqiss", 0, 0, 0, F_WRLCK, 0);
                open(my $file, "+>", $ARGV[0]) or die; fcntl($file, F_SETLK, $lock) or die;
                $| = 1; print "locked"; select(undef, undef, undef, $ARGV[1]);
                """, folder.url.appending(path: "\(id).lock").path, "\(seconds)"]
            process.standardOutput = said
            try process.run()
            #expect(said.fileHandleForReading.availableData == Data("locked".utf8))
        }

        func kill() {
            Foundation.kill(pid, SIGKILL)
            process.waitUntilExit()
        }
    }

    private func claim(_ id: String = "test", waiting: Duration = Self.notLong) -> SingleInstance.Claim {
        let claim = SingleInstance.claim(in: folder, id: id, waiting: waiting)
        if case .mine(let file) = claim { close(file) } // Given back for the next question
        return claim
    }

    private func isMine(_ claim: SingleInstance.Claim) -> Bool { if case .mine = claim { true } else { false } }

    @Test func testTheOneThatRunsWinsAndIsNamedUntilItEnds() throws {
        try folder.make()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let running = try Other(folder, id: "test")
        defer { running.kill() }
        assertEquals(claim(), .taken(by: running.pid))
        #expect(isMine(claim("test.debug"))) // The debug app runs beside the release
        running.kill() // As after a crash: nothing cleans up
        #expect(isMine(claim()))
    }

    /// A script quits MarSpace and starts it at once. The old one still brings the windows back, and one of them has to be there in the end
    @Test func testOneThatIsQuittingIsWaitedFor() throws {
        try folder.make()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let quitting = try Other(folder, id: "test", seconds: 0.3)
        defer { quitting.kill() }
        #expect(isMine(claim(waiting: Self.longEnough)))
    }

    /// The kernel says "taken", and to the question by whom "nobody"
    @Test func testOneThatEndsBetweenTheTwoQuestionsRefusesNobody() {
        var answers: [SingleInstance.Answer] = [.taken, .mine]
        assertEquals(SingleInstance.claim(file: 7, lock: { answers.removeFirst() }, holder: { .nobody }), .mine(file: 7))
        assertEquals(answers, [])
    }

    /// Not to know who has it isn't "nobody": it would be asked again and again, without a MarSpace
    @Test func testAQuestionThatFailsEndsTheWaiting() {
        assertEquals(SingleInstance.claim(file: 7, lock: { .taken }, holder: { .failed("no locks here") }), .unavailable("no locks here"))
        assertEquals(SingleInstance.claim(file: 7, lock: { .failed("no locks here") }, holder: { .nobody }), .unavailable("no locks here"))
    }

    // MARK: Who goes on

    /// Better a MarSpace that might be two than none
    @Test func testOnlyOneThatRunsEndsTheOther() {
        let installed = RefusedCopy.Copy(app: URL(filePath: "/Applications/MarSpace.app"), version: "0.0.8")
        let other = RefusedCopy.Copy(app: URL(filePath: "/Volumes/MarSpace/MarSpace.app"), version: "0.0.9")
        func next(_ claim: SingleInstance.Claim, own: RefusedCopy.Copy = installed, running: RefusedCopy.Copy? = installed) -> SingleInstance.Next {
            SingleInstance.next(after: claim) {
                assertEquals($0, 42)
                return RefusedCopy(own: own, running: running)
            }
        }
        assertEquals(next(.mine(file: 7)), .goOn)
        assertEquals(next(.unavailable("no locks here")), .goOn)
        // macOS isn't waited for forever, the user is
        assertEquals(next(.taken(by: 42)), .end(RefusedCopy(own: installed, running: installed), limit: .seconds(5)))
        assertEquals(next(.taken(by: 42), own: other), .end(RefusedCopy(own: other, running: installed), limit: nil))
        assertEquals(next(.taken(by: 42), running: nil), .end(RefusedCopy(own: installed, running: nil), limit: nil))
    }

    // MARK: The folder

    @Test func testTheFolderIsMadeAtTheFirstLaunchForTheUserOnly() throws {
        defer { try? FileManager.default.removeItem(at: folder.url) }
        #expect(isMine(claim()))
        func permissions(_ url: URL) throws -> Int? { (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue }
        assertEquals(try permissions(folder.url), 0o700)
        assertEquals(try permissions(folder.url.appending(path: "test.lock")), 0o600)
    }

    @Test func testAFolderThatCantBeMadeHasNoLock() throws {
        try Data().write(to: folder.url) // A file where the folder has to be
        defer { try? FileManager.default.removeItem(at: folder.url) }
        guard case .unavailable = claim() else {
            Issue.record("There is no lock")
            return
        }
    }
}

@MainActor
struct RefusedCopyTest {
    private let installed = RefusedCopy.Copy(app: URL(filePath: "/Applications/MarSpace.app"), version: "0.0.8")

    private func run(_ copy: RefusedCopy, fails: Bool = false) async -> (done: [String], isFailure: Bool) {
        var done: [String] = []
        let outcome = await copy.run(
            open: {
                done.append("open \($0.path)")
                if fails { throw CocoaError(.executableNotLoadable) }
            },
            tell: {
                done.append("\($0): \($1)")
                if fails { throw AlertNotShown(status: 5) }
            },
        )
        return (done, outcome.isFailure)
    }

    /// - Parameter fails: what macOS refuses is an error in the log, nobody sees anything else of it
    @Test(arguments: [false, true])
    func testTheSameAppShowsTheOneThatRuns(fails: Bool) async {
        let copy = RefusedCopy(own: .init(app: URL(filePath: "/Applications/../Applications/MarSpace.app/"), version: "0.0.8"), running: installed)
        let (done, isFailure) = await run(copy, fails: fails)
        assertEquals(done, ["open /Applications/MarSpace.app"])
        assertEquals(isFailure, fails)
    }

    /// The user opened a newer one from the disk image, and would take the window of the old one for it
    @Test(arguments: [false, true])
    func testAnotherCopySaysWhichOneRuns(fails: Bool) async {
        let copy = RefusedCopy(own: .init(app: URL(filePath: "/Volumes/MarSpace/MarSpace.app"), version: "0.0.9"), running: installed)
        let name = aeroSpaceAppName
        let (done, isFailure) = await run(copy, fails: fails)
        assertEquals(done, [
            "\(name) is already running: \(name) 0.0.8 is running, from “/Applications”. Quit it before you open this copy (\(name) 0.0.9).",
        ])
        assertEquals(isFailure, fails)
    }

    @Test func testOneThatMacOSDoesNotKnowIsLeftAlone() async {
        let (done, isFailure) = await run(RefusedCopy(own: installed, running: nil))
        assertEquals(done, [])
        #expect(isFailure)
    }

    @Test func testTheVersionIsThatOfTheApp() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "RefusedCopyTest-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        try PropertyListEncoder().encode(["CFBundleShortVersionString": "1.2.3"]).write(to: app.appending(path: "Contents/Info.plist"))
        assertEquals(RefusedCopy.Copy(app: app).version, "1.2.3")
    }
}
