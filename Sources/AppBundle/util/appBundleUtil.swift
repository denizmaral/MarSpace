import AppKit
import Common
import Foundation
import os

let signposter = OSSignposter(subsystem: aeroSpaceAppId, category: .pointsOfInterest)

/// From the process, not from `NSRunningApplication.current`: Launch Services says -1 until macOS knows the process as an app,
/// and MarSpace would take itself for one of the apps that it manages
let myPid = ProcessInfo.processInfo.processIdentifier
let lockScreenAppBundleId = "com.apple.loginwindow"

func interceptTermination(_ _signal: Int32) {
    signal(_signal, { (signal: Int32) in
        check(Thread.current.isMainThread)
        Task.startUnstructured { @MainActor in
            runTerminationHandlerOnce()
            exit(signal)
        }
    } as sig_t)
}

@MainActor
func initTerminationHandler() {
    terminationHandler = AppServerTerminationHandler()
    // `kill`, e.g. by a script that restarts MarSpace: quit like the menu does (the default action of SIGTERM ends the
    // process right away, with the windows of the workspaces that aren't shown still in the corner of the screen)
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
    source.resume()
    sigtermSource = source
}

@MainActor private var sigtermSource: (any DispatchSourceSignal)? = nil // Kept alive

@MainActor var didRunTerminationHandler = false

/// Puts the windows back on screen before MarSpace quits, however it quits: "Quit" in the menu, ⌘Q or the Dock while the
/// window is open, logging out, `kill`. Only once: "Quit" runs it and then terminates the app, which runs it again. Then the last change of the settings is
/// saved, and a new version takes its place, if the user asked for it: it reads them. A crash doesn't come here (`die` only brings the windows back): ``CrashWatch``
/// brings MarSpace back
@MainActor
func runTerminationHandlerOnce(_ updates: UpdateController = .shared, _ settings: SettingsStore = .shared, _ watch: CrashWatch = .shared) {
    if didRunTerminationHandler { return }
    didRunTerminationHandler = true
    // The end is wanted, also if one of the next steps crashes. With an update MarSpace has to come back, so somebody watches until the updater has taken over
    if !updates.restartsAtExit { watch.end() }
    terminationHandler?.beforeTermination()
    settings.saveBeforeQuit()
    updates.act(atExitWith: serverArgs.options)
    watch.end()
}

private struct AppServerTerminationHandler: TerminationHandler {
    @MainActor
    func beforeTermination() {
        let done = leaveOnTheScreen(MacWindow.allWindows)
        // The apps are asked at the same time, each one on its thread, the windows of an app one by one. An app that
        // doesn't answer doesn't hold up the quit (logging out, a restart of MarSpace): its windows stay where they are
        _ = done.wait(timeout: .now() + .milliseconds(Int(terminationTimeout.milliseconds)))
        if isDebug {
            let semaphore = DispatchSemaphore(value: 0)
            // Use Task.detached to avoid inheriting @MainActor.
            // If @MainActor was inherited, it would cause a deadlock
            Task.detached {
                await toggleReleaseServerIfDebug(.on)
                semaphore.signal()
            }
            semaphore.wait()
        }
    }
}

/// How long the apps have to put their windows back
let terminationTimeout: Duration = .seconds(2)

@MainActor
func terminateApp() -> Never {
    NSApplication.shared.terminate(nil)
    die("Unreachable code")
}

func - (a: CGPoint, b: CGPoint) -> CGPoint {
    CGPoint(x: a.x - b.x, y: a.y - b.y)
}

func + (a: CGPoint, b: CGPoint) -> CGPoint {
    CGPoint(x: a.x + b.x, y: a.y + b.y)
}

extension CGPoint: Withable {}

extension CGPoint {
    func distance(toOuterFrame rect: Rect) -> CGFloat {
        // Subtract 1 from maxX/maxY because the right/bottom bounds are
        // exclusive.
        let dx = max(rect.minX - x, 0, x - (rect.maxX - 1))
        let dy = max(rect.minY - y, 0, y - (rect.maxY - 1))
        return CGPoint(x: dx, y: dy).vectorLength
    }

    func coerce(in rect: Rect) -> CGPoint? {
        guard let xRange = rect.minX.until(incl: rect.maxX - 1) else { return nil }
        guard let yRange = rect.minY.until(incl: rect.maxY - 1) else { return nil }
        return CGPoint(x: x.coerce(in: xRange), y: y.coerce(in: yRange))
    }

    func addingXOffset(_ offset: CGFloat) -> CGPoint { CGPoint(x: x + offset, y: y) }
    func addingYOffset(_ offset: CGFloat) -> CGPoint { CGPoint(x: x, y: y + offset) }
    func addingOffset(_ orientation: Orientation, _ offset: CGFloat) -> CGPoint { orientation == .h ? addingXOffset(offset) : addingYOffset(offset) }

    func getProjection(_ orientation: Orientation) -> Double { orientation == .h ? x : y }

    var vectorLength: CGFloat { sqrt(x * x + y * y) }

    var monitorApproximation: MonitorInfo { globalUnsortedMonitorInfos.minByOrDie { distance(toOuterFrame: $0.rect) } }
}

extension CGFloat {
    func div(_ denominator: Int) -> CGFloat? {
        denominator == 0 ? nil : self / CGFloat(denominator)
    }
}

extension Comparable {
    func coerce(in range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

#if DEBUG
    let isDebug = true
#else
    let isDebug = false
#endif

@inlinable
func checkCancellation(_ cm: CancellationMode = .cancellable) throws(CancellationError) {
    if cm == .cancellable && Task.isCancelled {
        throw CancellationError()
    }
}

public enum CancellationMode: Equatable, Sendable {
    case cancellable
    case nonCancellable
}
