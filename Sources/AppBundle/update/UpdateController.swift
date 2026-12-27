import AppKit
import AppUpdate
import Common
import Observation
import os

/// Looks for a new version, brings it, and lets MarSpace restart as it. The views only show its state and call it (dev-docs/auto-update.md)
@MainActor
@Observable
final class UpdateController {
    static let shared = UpdateController(support: .ofThisCopy, system: .live)

    private(set) var state = UpdateState.idle(.never)
    /// Why the last click on "restart" did nothing
    private(set) var wait: InstallWait? = nil
    let support: UpdateSupport
    @ObservationIgnored private let system: System
    /// Nobody is asked before the settings are read
    @ObservationIgnored private var policy = UpdatePolicy.manual
    @ObservationIgnored private var checksByItself: Task<Void, any Error>? = nil

    /// MarSpace runs for weeks
    private static let pauseAfterAnswer: Duration = .seconds(24 * 60 * 60)
    /// Shorter than a day's session. GitHub answers 60 questions an hour
    private static let pauseAfterFailure: Duration = .seconds(60 * 60)
    /// macOS may do a check together with other things: a minute is nothing to an hour
    fileprivate static let toleranceOfPauses: Duration = .seconds(60)

    /// What the updater does outside of itself
    @MainActor
    struct System {
        let latest: @MainActor (ReleaseFeed.Check) async throws(ReleaseFeedError) -> Release
        let stage: @MainActor (UpdateInstaller, Release, @escaping @Sendable (Double) -> Void) async throws(InstallFailure) -> StagedUpdate
        let swap: @MainActor (UpdateInstaller, StagedUpdate) throws(InstallFailure) -> SwappedUpdate
        let discard: @MainActor (UpdateInstaller, StagedUpdate) -> Void
        /// Starts the process that opens MarSpace again
        let relaunch: @MainActor (RelaunchRequest, _ from: URL) throws -> Void
        let quit: @MainActor () -> Void
        let notify: @MainActor (Release) -> Void
        let showsFullscreenSpace: @MainActor () -> Bool
        let now: @MainActor () -> Date
        let pause: @MainActor (Duration) async throws -> Void
    }

    init(support: UpdateSupport, system: System) { (self.support, self.system) = (support, system) }

    /// MarSpace was started because an update of it failed
    func cameBack(insteadOf version: ReleaseVersion) { state = .failed(.cameBack, version) }

    // MARK: - Looking for a new version

    func follow(_ policy: UpdatePolicy) {
        if policy == self.policy { return }
        self.policy = policy
        checkByItself(after: .zero)
    }

    /// "Check now": it doesn't wait for a network, the user does
    func checkNow() {
        guard support.current != nil, !isBusy else { return }
        state = .checking
        checksByItself?.cancel()
        Task.startUnstructured { @MainActor in
            let answer = await self.ask(.now)
            self.take(answer)
            // One that waited for a network before the click does so again
            if case .failure(.request) = answer { self.checkByItself(after: .zero) } else { self.checkByItself(after: Self.pause(after: answer)) }
        }
    }

    /// - Parameter pause: before the first one
    private func checkByItself(after pause: Duration) {
        checksByItself?.cancel()
        checksByItself = nil
        guard policy.checksByItself, support.current != nil else { return }
        checksByItself = Task.startUnstructured { @MainActor [weak self, system] in
            var pause = pause
            while true {
                if pause > .zero { try await system.pause(pause) }
                guard let answer = await self?.ask(.byItself) else { return }
                try Task.checkCancellation() // The user asked meanwhile, or wants no checks anymore
                self?.takeByItself(answer)
                pause = Self.pause(after: answer)
            }
        }
    }

    private static func pause(after answer: Result<Release, ReleaseFeedError>) -> Duration {
        switch answer {
            case .success: pauseAfterAnswer
            case .failure: pauseAfterFailure
        }
    }

    private func ask(_ check: ReleaseFeed.Check) async -> Result<Release, ReleaseFeedError> {
        do throws(ReleaseFeedError) {
            let latest = try await system.latest(check)
            updateLogger.notice("check: running=\(self.support.current?.description ?? "", privacy: .public) latest=\(latest.version, privacy: .public)")
            return .success(latest)
        } catch {
            // Also one that the state doesn't show. A check that the user replaced didn't fail
            if !Task.isCancelled { updateLogger.error("check: \(error, privacy: .public)") }
            return .failure(error)
        }
    }

    /// Nothing that the user sees or waits for is taken away by an answer that they didn't ask for
    private func takeByItself(_ answer: Result<Release, ReleaseFeedError>) {
        switch (state, answer) {
            case (.checking, _), (.downloading, _), (.ready, _), (.installing, _): return
            case (.available, .failure), (.failed, .failure): return
            case (.failed(_, let version), .success(let release)) where release.version == version: return
            case (.idle, _), (.available, .success), (.failed, .success): break
        }
        take(answer)
        if case .available(let release) = state { system.notify(release) }
    }

    private func take(_ answer: Result<Release, ReleaseFeedError>) {
        guard let current = support.current else { return }
        switch answer {
            case .failure(let error): state = .idle(.failed(error, system.now()))
            case .success(let release) where release.version <= current: state = .idle(.upToDate(system.now()))
            case .success(let release):
                switch release.asset.kind {
                    case .legacyZip: return take(.failure(.noAsset(release.version)))
                    case .diskImage(let minimum) where minimum > .running: state = .idle(.needsNewerMacOS(release.version, minimum))
                    case .diskImage: state = .available(release)
                }
        }
    }

    // MARK: - Installing it

    /// "Update and restart"
    func install() {
        guard case .available(let release) = state, case .installs(let installer, _) = support else { return }
        state = .downloading(release, progress: 0)
        Task.startUnstructured { @MainActor in
            do throws(InstallFailure) {
                let update = try await self.system.stage(installer, release) { progress in
                    Task.startUnstructured { @MainActor in self.downloaded(progress, of: release) }
                }
                updateLogger.notice("ready: \(release.version, privacy: .public)")
                self.state = .ready(update)
                self.restart()
            } catch {
                updateLogger.error("\(release.version, privacy: .public) isn't installed: \(error, privacy: .public)")
                self.state = .failed(.install(error), release.version)
            }
        }
    }

    private func downloaded(_ progress: Double, of release: Release) {
        if case .downloading(release, let before) = state, progress > before { state = .downloading(release, progress: progress) }
    }

    /// Now, or not at all: nothing restarts later, when nobody expects it
    func restart() {
        guard case .ready(let update) = state else { return }
        wait = InstallWait(showsFullscreenSpace: system.showsFullscreenSpace())
        if wait != nil { return }
        state = .installing(update)
        system.quit()
    }

    /// Whether MarSpace comes back after this quit, by the updater
    var restartsAtExit: Bool {
        if case .installs = support, case .swapAndRelaunch = state.exitAction { true } else { false }
    }

    /// The windows are back on the screen, MarSpace ends right after this
    func act(atExitWith options: LaunchOptions) {
        guard case .installs(let installer, _) = support else { return }
        switch state.exitAction {
            case .nothing: return
            case .discard(let update): system.discard(installer, update)
            case .swapAndRelaunch(let update):
                do throws(InstallFailure) {
                    let swapped = try system.swap(installer, update)
                    // The process of the old app: a new one that macOS refuses to open doesn't take it along
                    relaunch(.swapped(swapped), installer, options, from: swapped.oldApp)
                } catch {
                    updateLogger.error("\(update.version, privacy: .public) isn't installed: \(error, privacy: .public)")
                    system.discard(installer, update)
                    relaunch(.notSwapped(update.version), installer, options, from: installer.installed)
                }
        }
    }

    private func relaunch(_ outcome: RelaunchRequest.Outcome, _ installer: UpdateInstaller, _ options: LaunchOptions, from app: URL) {
        do {
            try system.relaunch(RelaunchRequest(parent: myPid, app: installer.installed, options: options, outcome: outcome), app)
        } catch {
            updateLogger.error("MarSpace doesn't come back by itself: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var isBusy: Bool {
        switch state {
            case .checking, .downloading, .ready, .installing: true
            case .idle, .available, .failed: false
        }
    }
}

extension UpdateController.System {
    fileprivate static let live = Self(
        latest: { check async throws(ReleaseFeedError) in try await ReleaseFeed().latest(check) },
        stage: { installer, release, progress async throws(InstallFailure) in try await installer.stage(release, progress: progress) },
        swap: { installer, update throws(InstallFailure) in
            let swapped = try installer.swap(update)
            RestartClock.start()
            return swapped
        },
        discard: { $0.discard($1) },
        relaunch: { try $0.process(from: $1).run() },
        quit: { NSApplication.shared.terminate(nil) },
        notify: { release in Task.startUnstructured { @MainActor in await UpdateNotification.shared.tell(release) } },
        showsFullscreenSpace: { globalUnsortedMonitorInfos.contains { $0.space != .desktop } },
        now: { .now },
        pause: { try await Task.sleep(for: $0, tolerance: UpdateController.toleranceOfPauses) },
    )
}

/// How long the user was without MarSpace, until the windows are arranged again. The new version is another process, and doesn't get to know it from
/// its arguments: what an old version says to a new one is frozen. So is the key, which one version writes and the next one reads
enum RestartClock {
    private static let key = "swappedForUpdateAt"
    /// 0.8 s measured (once: 0.0.8, 9 windows), and macOS opens the app in it, which takes longer on a busy Mac. Later than this, something held it up: macOS had a question about
    /// the app, or the permission to control the windows is gone
    private static let limit: Duration = .seconds(5)

    fileprivate static func start() { UserDefaults.standard.set(Date.now, forKey: key) }

    static func stop() {
        guard let start = UserDefaults.standard.object(forKey: key) as? Date else { return }
        UserDefaults.standard.removeObject(forKey: key)
        logReturn("the restart for an update", since: start, updateLogger)
    }

    /// - Parameter reason: why the user was without MarSpace
    static func logReturn(_ reason: String, since start: Date, _ logger: Logger) {
        let duration = Duration.seconds(Date.now.timeIntervalSince(start))
        let message = "back after \(reason): ms=\(duration.milliseconds)"
        if duration > limit {
            logger.error("slow: \(message, privacy: .public)")
        } else {
            logger.notice("\(message, privacy: .public)")
        }
    }
}
