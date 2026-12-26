@testable import AppBundle
@testable import AppUpdate
import Common
import Foundation
import Testing

/// What the updater asks of the world, answered by the test when it wants to
@MainActor
final class UpdateWorld {
    typealias Answer = Result<Release, ReleaseFeedError>

    var checks: [ReleaseFeed.Check] = []
    var staged: [ReleaseVersion] = []
    var told: [ReleaseVersion] = []
    var discarded: [StagedUpdate] = []
    var relaunches: [(request: RelaunchRequest, from: URL)] = []
    var beforeRelaunch: () -> Void = {}
    var quits = 0
    var showsFullscreenSpace = false
    /// nil: it goes on
    var stagingFails: InstallFailure? = nil
    var swapFails: InstallFailure? = nil
    private var waiting: [CheckedContinuation<Answer, Never>] = []
    private var pauses: [(Duration, CheckedContinuation<Void, any Error>)] = []

    static let installed = URL(filePath: "/Applications/MarSpace.app")
    static let now = Date(timeIntervalSince1970: 1_000_000)

    func updates(_ support: UpdateSupport = .installs(UpdateInstaller(installed: installed), current: "1.0.0")) -> UpdateController {
        UpdateController(support: support, system: .init(
            latest: { check async throws(ReleaseFeedError) in
                self.checks.append(check)
                return try await withCheckedContinuation { self.waiting.append($0) }.get()
            },
            stage: { _, release, _ async throws(InstallFailure) in
                self.staged.append(release.version)
                if let failure = self.stagingFails { throw failure }
                return Self.update(release.version)
            },
            swap: { installer, update throws(InstallFailure) in
                if let failure = self.swapFails { throw failure }
                return SwappedUpdate(update, installer.installed)
            },
            discard: { self.discarded.append($1) },
            relaunch: {
                self.beforeRelaunch()
                self.relaunches.append(($0, $1))
            },
            quit: { self.quits += 1 },
            notify: { self.told.append($0.version) },
            showsFullscreenSpace: { self.showsFullscreenSpace },
            now: { Self.now },
            pause: { pause in try await withCheckedThrowingContinuation { self.pauses.append((pause, $0)) } },
        ))
    }

    static func update(_ version: ReleaseVersion) -> StagedUpdate { StagedUpdate(version: version, folder: URL(filePath: "/staged/\(version)")) }

    static func release(_ version: ReleaseVersion, minimumMacOS: String = "15.0") -> Release {
        let page = URL(string: "https://github.com/x/releases/\(version)").orDie()
        return Release(version: version, page: page, asset: ReleaseAsset(kind: .diskImage(minimumMacOS: MacOSVersion(minimumMacOS).orDie()), name: "x", url: page, size: 1))
    }

    /// The question that was asked last gets its answer
    func answer(_ answer: Answer) async {
        await settle()
        waiting.popLast().orDie().resume(returning: answer)
        await settle()
    }

    /// A question that nobody waits for anymore gets its answer too: a canceled request ends with an error, later
    func answerTheFirst(_ answer: Answer) async {
        waiting.removeFirst().resume(returning: answer)
        await settle()
    }

    /// The pause before the next check by itself. nil: there is none
    func pause() async -> Duration? {
        await settle()
        return pauses.last?.0
    }

    func endOfThePause() async {
        pauses.removeLast().1.resume()
        await settle()
    }

    /// The tasks of the controller run on the main actor: they get their turn
    func settle() async { for _ in 0 ..< 20 { await Task.yield() } }

    /// Every task ends with its test
    func end(_ updates: UpdateController) async {
        updates.follow(.manual)
        for (_, pause) in pauses { pause.resume(throwing: CancellationError()) }
        for question in waiting { question.resume(returning: .failure(.request("canceled"))) }
        (pauses, waiting) = ([], [])
        await settle()
    }
}

extension ReleaseVersion: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = Self(value).orDie() }
}

@MainActor
@Suite(.serializedGlobally)
struct UpdateControllerTest {
    private let world = UpdateWorld()
    private typealias World = UpdateWorld

    // MARK: Looking

    @Test func testItNeverAsksByItselfIfTheUserDoesNotWantIt() async {
        let updates = world.updates()
        updates.follow(.manual)
        await world.settle()
        assertEquals(world.checks, [])
        updates.checkNow()
        await world.answer(.success(World.release("1.0.1")))
        assertEquals(world.checks, [.now])
        assertEquals(updates.state, .available(World.release("1.0.1")))
        #expect(await world.pause() == nil)
        await world.end(updates)
    }

    @Test func testANewVersionIsToldAndNotDownloaded() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.answer(.success(World.release("1.0.1")))
        assertEquals(world.checks, [.byItself])
        assertEquals(updates.state, .available(World.release("1.0.1")))
        assertEquals(world.told, ["1.0.1"])
        assertEquals(world.staged, [])
        #expect(await world.pause() == .seconds(24 * 60 * 60))
        await world.end(updates)
    }

    @Test func testTheSameOrAnOlderReleaseIsNothingNew() async {
        for version: ReleaseVersion in ["1.0.0", "0.9.9"] {
            let world = UpdateWorld()
            let updates = world.updates()
            updates.follow(.notify)
            await world.answer(.success(World.release(version)))
            assertEquals(updates.state, .idle(.upToDate(World.now)))
            assertEquals(world.told, [])
            await world.end(updates)
        }
    }

    /// It can wait for a network for hours: nothing says "looking" meanwhile
    @Test func testACheckByItselfDoesNotShowWhileItWaits() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.settle()
        assertEquals(world.checks, [.byItself])
        assertEquals(updates.state, .idle(.never))
        updates.checkNow()
        assertEquals(updates.state, .checking)
        await world.end(updates)
    }

    @Test func testAFailedCheckIsShownAndDoneAgainSooner() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.answer(.failure(.httpStatus(403)))
        assertEquals(updates.state, .idle(.failed(.httpStatus(403), World.now)))
        #expect(await world.pause() == .seconds(60 * 60))
        await world.endOfThePause()
        await world.answer(.success(World.release("1.0.1")))
        assertEquals(updates.state, .available(World.release("1.0.1")))
        await world.end(updates)
    }

    /// "Look now" replaces the check that waits: its answer comes late, and changes nothing
    @Test func testALateAnswerOfTheReplacedCheckIsNothing() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.settle()
        updates.checkNow()
        await world.answer(.success(World.release("1.0.0")))
        await world.answerTheFirst(.failure(.request("canceled")))
        assertEquals(updates.state, .idle(.upToDate(World.now)))
        await world.end(updates)
    }

    /// Without a network "look now" fails at once, and the check that waited for one waits again
    @Test func testLookingWithoutANetworkDoesNotEndTheWaitForIt() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.settle()
        updates.checkNow()
        await world.answer(.failure(.request("offline")))
        assertEquals(updates.state, .idle(.failed(.request("offline"), World.now)))
        assertEquals(world.checks, [.byItself, .now, .byItself])
        await world.end(updates)
    }

    @Test func testNobodyLooksAnymoreAfterTheUserTurnedItOff() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.settle()
        updates.follow(.manual)
        await world.answer(.success(World.release("1.0.1")))
        assertEquals(updates.state, .idle(.never))
        assertEquals(world.told, [])
        await world.end(updates)
    }

    @Test func testAReleaseThatDoesNotRunHereIsNotOffered() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.answer(.success(World.release("2.0.0", minimumMacOS: "99.0")))
        assertEquals(updates.state, .idle(.needsNewerMacOS("2.0.0", MacOSVersion("99.0").orDie())))
        assertEquals(world.told, [])
        await world.end(updates)
    }

    /// The day after, a check by itself finds the same release or fails: what the user sees stays
    @Test func testACheckByItselfTakesNothingAway() async {
        let updates = world.updates()
        updates.follow(.notify)
        await world.answer(.success(World.release("1.0.1")))
        await world.endOfThePause()
        await world.answer(.failure(.httpStatus(500)))
        assertEquals(updates.state, .available(World.release("1.0.1")))

        updates.cameBack(insteadOf: "1.0.1")
        await world.endOfThePause()
        await world.answer(.success(World.release("1.0.1")))
        assertEquals(updates.state, .failed(.cameBack, "1.0.1"))
        await world.endOfThePause()
        await world.answer(.success(World.release("1.0.2")))
        assertEquals(updates.state, .available(World.release("1.0.2")))
        await world.end(updates)
    }

    @Test func testADevelopmentBuildAsksNobody() async {
        let updates = world.updates(.developmentBuild)
        updates.follow(.notify)
        updates.checkNow()
        await world.settle()
        assertEquals(world.checks, [])
        assertEquals(updates.state, .idle(.never))
    }

    // MARK: Installing

    private func available(_ support: UpdateSupport? = nil) async -> UpdateController {
        let updates = support.map(world.updates) ?? world.updates()
        updates.checkNow()
        await world.answer(.success(World.release("1.0.1")))
        return updates
    }

    @Test func testOneClickBringsItAndRestarts() async {
        let updates = await available()
        updates.install()
        await world.settle()
        assertEquals(world.staged, ["1.0.1"])
        assertEquals(updates.state, .installing(World.update("1.0.1")))
        assertEquals(world.quits, 1)
    }

    /// Nothing restarts later by surprise
    @Test func testAFullscreenSpaceKeepsItFromRestartingUntilTheNextClick() async {
        world.showsFullscreenSpace = true
        let updates = await available()
        updates.install()
        await world.settle()
        assertEquals(updates.state, .ready(World.update("1.0.1")))
        assertEquals(updates.wait, .fullscreenSpace)
        world.showsFullscreenSpace = false
        await world.settle()
        assertEquals(world.quits, 0)
        updates.restart()
        assertEquals(updates.wait, nil)
        assertEquals(world.quits, 1)
    }

    @Test func testARefusedReleaseIsSaid() async {
        world.stagingFails = .gone
        let updates = await available()
        updates.install()
        await world.settle()
        assertEquals(updates.state, .failed(.install(.gone), "1.0.1"))
        assertEquals(world.quits, 0)
    }

    @Test func testACopyThatCanNotUpdateItselfDownloadsNothing() async {
        let updates = await available(.byHand(.notWritable, current: "1.0.0"))
        assertEquals(updates.state, .available(World.release("1.0.1")))
        updates.install()
        await world.settle()
        assertEquals(world.staged, [])
    }

    // MARK: At the exit

    @Test func testTheOldAppOpensTheNewOne() async {
        let updates = await available()
        updates.install()
        await world.settle()
        updates.act(atExitWith: LaunchOptions(isReadOnly: true))
        let swapped = SwappedUpdate(World.update("1.0.1"), World.installed)
        assertEquals(world.relaunches.map(\.request), [RelaunchRequest(parent: myPid, app: World.installed, options: LaunchOptions(isReadOnly: true), outcome: .swapped(swapped))])
        assertEquals(world.relaunches.map(\.from), [swapped.oldApp])
    }

    @Test func testMarSpaceComesBackIfItCanNotBeSwapped() async {
        world.swapFails = .gone
        let updates = await available()
        updates.install()
        await world.settle()
        updates.act(atExitWith: LaunchOptions())
        assertEquals(world.relaunches.map(\.request.outcome), [.notSwapped("1.0.1")])
        assertEquals(world.relaunches.map(\.from), [World.installed])
        assertEquals(world.discarded, [World.update("1.0.1")])
    }

    /// The user quits while a new version is known, or waits for a click
    @Test func testAQuitInstallsNothing() async {
        let idle = world.updates()
        idle.act(atExitWith: LaunchOptions())
        world.showsFullscreenSpace = true
        let updates = await available()
        updates.act(atExitWith: LaunchOptions())
        assertEquals(world.discarded, [])
        updates.install()
        await world.settle()
        updates.act(atExitWith: LaunchOptions())
        assertEquals(world.relaunches.count, 0)
        assertEquals(world.discarded, [World.update("1.0.1")]) // Nothing is left on the disk
    }
}

struct UpdateSupportTest {
    private let app = URL(filePath: "/Applications/MarSpace.app")

    private func support(_ app: URL? = nil, id: String? = stableAeroSpaceAppId, version: String = "1.0.0", readOnly: Bool = false, notWritable: String? = nil) -> UpdateSupport {
        UpdateSupport(app: app ?? self.app, id: id, version: version, isOnReadOnlyVolume: { _ in readOnly }, isWritable: { $0.path != notWritable })
    }

    @Test func testEachReason() {
        #expect(support() == .installs(UpdateInstaller(installed: app), current: "1.0.0"))
        #expect(support(URL(filePath: "/usr/local/bin")) == .developmentBuild)
        #expect(support(id: "com.denizmaral.MarSpace.debug") == .developmentBuild)
        #expect(support(id: nil) == .developmentBuild)
        #expect(support(version: "0.0.0-SNAPSHOT") == .developmentBuild)
        #expect(support(readOnly: true) == .byHand(.readOnlyVolume, current: "1.0.0"))
        #expect(support(notWritable: "/Applications") == .byHand(.notWritable, current: "1.0.0"))
        #expect(support(notWritable: app.path) == .byHand(.notWritable, current: "1.0.0"))
    }
}

@MainActor
@Suite(.serializedGlobally)
struct UpdateNotificationTest {
    @Test func testAVersionIsToldOnceAlsoAfterARestart() async throws {
        let name = "UpdateNotificationTest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var titles: [String] = []
        var opened = 0
        func run(_ answer: Result<Bool, any Error> = .success(true)) -> UpdateNotification {
            UpdateNotification(defaults: defaults, post: { title, _ in
                if try answer.get() { titles.append(title) }
                return try answer.get()
            }, open: { opened += 1 })
        }
        // macOS shows none, or the user doesn't allow it yet: it wasn't told
        await run(.failure(CocoaError(.featureUnsupported))).tell(UpdateWorld.release("1.0.1"))
        await run(.success(false)).tell(UpdateWorld.release("1.0.1"))
        assertEquals(titles, [])
        await run().tell(UpdateWorld.release("1.0.1"))
        await run().tell(UpdateWorld.release("1.0.1"))
        await run().tell(UpdateWorld.release("1.0.2"))
        assertEquals(titles, ["\(aeroSpaceAppName) 1.0.1 is available", "\(aeroSpaceAppName) 1.0.2 is available"])
        assertEquals(opened, 0)
        run().wasClicked()
        assertEquals(opened, 1)
    }
}

/// Each state has the button for the next step, and none that does nothing
struct UpdateWordsTest {
    private let installs = UpdateSupport.installs(UpdateInstaller(installed: URL(filePath: "/Applications/MarSpace.app")), current: "1.0.0")
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func words(_ state: UpdateState, _ support: UpdateSupport? = nil, _ wait: InstallWait? = nil) -> UpdateWords {
        UpdateWords(state, support ?? installs, wait, now: now)
    }

    @MainActor
    @Test func testTheStepOfEachState() {
        let (release, update) = (UpdateWorld.release("1.0.1"), UpdateWorld.update("1.0.1"))
        let steps: [(UpdateState, UpdateWords.Step?)] = [
            (.idle(.never), .checkNow), (.idle(.upToDate(now)), .checkNow), (.idle(.failed(.httpStatus(403), now)), .checkNow),
            (.idle(.needsNewerMacOS("2.0.0", MacOSVersion("99.0").orDie())), .checkNow),
            (.checking, nil), (.available(release), .install), (.downloading(release, progress: 0.5), nil), (.ready(update), .restart), (.installing(update), nil),
            (.failed(.install(.gone), "1.0.1"), .checkNow), (.failed(.cameBack, "1.0.1"), .checkNow),
        ]
        for (state, step) in steps { assertEquals(words(state).step, step) }
        // Neither can install it: one says how it could, the other has nothing to do with releases
        assertEquals(words(.available(release), .byHand(.readOnlyVolume, current: "1.0.0")).step, nil)
        assertEquals(words(.available(release), .byHand(.readOnlyVolume, current: "1.0.0")).link?.page, release.page)
        assertEquals(words(.idle(.never), .developmentBuild).step, nil)
    }

    @Test func testAReleaseWithoutAnAppLeadsToItsPage() {
        assertEquals(words(.idle(.failed(.noAsset("1.0.1"), now))).link?.page, ReleaseFeed.page)
        assertEquals(words(.idle(.failed(.httpStatus(403), now))).link, nil)
    }

    @Test func testWhenItWasChecked() {
        assertEquals(words(.idle(.upToDate(now - 5 * 60))).note, "Checked 5 minutes ago")
        assertEquals(words(.idle(.failed(.httpStatus(403), now - 24 * 60 * 60))).note, "The last check failed yesterday: the question for the latest release got HTTP status 403")
    }

    @MainActor
    @Test func testARefusedRestartSaysWhy() {
        let update = UpdateState.ready(UpdateWorld.update("1.0.1"))
        #expect(words(update, nil, .fullscreenSpace).note?.contains("fullscreen") == true)
        #expect(words(update).note?.contains("fullscreen") == false)
    }
}
