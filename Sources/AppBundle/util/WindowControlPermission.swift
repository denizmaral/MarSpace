import AppKit
@preconcurrency @unsafe import ApplicationServices
import Common

/// The permission to find, move and focus the windows of other apps
///
/// What is said here about macOS 27.3 was read, not seen: MarSpace had no Mac with 27.3 (2026-12-23). The sources: the header
/// `AXUIElement.h` of the macOS 27.3 SDK, https://support.apple.com/en-us/149699, the source of AltTab (`SystemPermissions.swift`,
/// `PermissionGuide.swift`, 2026-12-15) and https://github.com/nikitabobko/AeroSpace/discussions/2403
@MainActor
struct WindowControlPermission {
    static let shared = WindowControlPermission(procedure: .ofThisMac, system: .live)

    let procedure: Procedure
    let system: System

    func waitUntilGranted_nonCancellable() async {
        var answer = await ask()
        if answer == .granted { return }
        switch procedure {
            case .dialog: await request()
            case .list: system.showPanel() // The user has to know what to do there before System Settings is open
        }
        var reported: Answer? = nil
        while answer != .granted {
            if case .unknown(let reason) = answer, answer != reported { // Once, not every second
                system.report(reason)
                reported = answer
            }
            await system.pause()
            answer = await ask()
        }
        system.closePanel() // It stays open until then, see PanelModel.userLeft(_:mayControlWindows:_:)
    }

    /// At the launch, if macOS shows a dialog, and whenever the user asks for it in the panel
    func request() async {
        // macOS asks, and offers to add the app, only while there is no entry of it. One stays when the signature of the app
        // changes (switched on, but not valid), and when the user allowed only some apps
        await system.removeEntry()
        switch procedure {
            case .dialog: _ = system.isTrusted([Self.promptKey: true]) // The dialog leads to System Settings
            // Nothing is asked: it shows no dialog, but would list the app under "Recently Requested" (discussion 2403). The
            // steps are those without it, AltTab doesn't ask either
            case .list: system.openSystemSettings()
        }
    }

    /// For a button
    func startRequest() {
        Task.startUnstructured { @MainActor in await request() }
    }

    func answerOfThisProcess() -> Answer {
        guard let question = procedure.question else { return .unknown("it doesn't have the question about all apps") }
        return system.isTrusted(question) ? .granted : .notGranted
    }

    private func ask() async -> Answer {
        switch procedure {
            case .dialog: answerOfThisProcess()
            // The answer to a process may stay the same after the user allowed some apps, or after the entry was removed (AltTab)
            case .list: await system.answerOfNewProcess()
        }
    }
}

extension WindowControlPermission {
    /// How the user gives the permission. One that was given before an update of macOS stays
    enum Procedure {
        /// Before macOS 27.3: macOS shows a dialog when it's asked for the permission, which is about all apps
        case dialog
        /// Since macOS 27.3: macOS shows nothing. The user adds the app to a list in System Settings, for all apps or for some
        /// - Parameter allApps: nil: macOS doesn't have the question that it should have
        case list(allApps: AllApps?)

        static let ofThisMac: Procedure = if #available(macOS 27.3, *) { .list(allApps: .ofThisMac) } else { .dialog }

        /// The options of `AXIsProcessTrustedWithOptions`. nil: there is no way to ask. Not the question without the apps: since
        /// macOS 27.3 the answer to it is yes as soon as the user allowed a single app
        var question: [String: Any]? {
            switch self {
                case .dialog: [:]
                case .list(let allApps?): [allApps.key: allApps.value]
                case .list(nil): nil
            }
        }

        /// What the user does in System Settings. Empty: macOS says it itself
        var steps: [String] {
            switch self {
                case .dialog: []
                case .list:
                    [
                        "Below the apps in System Settings, click + and add \(aeroSpaceAppName).",
                        "Choose “\(SystemSettingsLabel.allowAllApps.text)”. Access to some apps isn't enough: the windows of the others wouldn't move.",
                        "Confirm each item, then click “\(SystemSettingsLabel.confirm.text)”.",
                    ]
            }
        }
    }

    /// The part of the question that is about the apps, looked up in the running macOS: the SDKs before 27.3, which MarSpace is
    /// built with too, don't declare it
    struct AllApps {
        let key: String
        let value: String

        fileprivate static var ofThisMac: AllApps? {
            guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let value = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
            return AllApps(key: key, value: value)
        }

        static func constant(_ name: String) -> String? {
            guard let framework = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString),
                  let address = unsafe CFBundleGetDataPointerForName(framework, name as CFString)
            else { return nil }
            return unsafe address.load(as: CFString.self) as String
        }
    }

    nonisolated static let promptKey: String = unsafe kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String // A constant: not owned

    enum Answer: Equatable {
        case granted
        case notGranted
        /// No answer: MarSpace goes on waiting, and logs the reason
        case unknown(String)
    }

    /// What macOS does and shows
    @MainActor
    struct System {
        /// `AXIsProcessTrustedWithOptions`
        let isTrusted: @MainActor (_ question: [String: Any]) -> Bool
        /// ``answerOfThisProcess()`` of a process that was just started
        let answerOfNewProcess: @MainActor () async -> Answer
        /// Removes the app from the list in System Settings
        let removeEntry: @MainActor () async -> Void
        let openSystemSettings: @MainActor () -> Void
        /// The panel of the menu bar item says what to do (``PermissionSteps``)
        let showPanel: @MainActor () -> Void
        let closePanel: @MainActor () -> Void
        /// Why macOS gave no answer
        let report: @MainActor (_ reason: String) -> Void
        /// Between two questions
        let pause: @MainActor () async -> Void
    }
}

extension WindowControlPermission.System {
    fileprivate static let live = Self(
        isTrusted: { AXIsProcessTrustedWithOptions($0 as CFDictionary) },
        answerOfNewProcess: { await WindowControlPermission.askNewProcess() },
        removeEntry: {
            let end = await Process.run(URL(filePath: "/usr/bin/tccutil"), ["reset", "Accessibility", aeroSpaceAppId], deadline: WindowControlPermission.deadlineOfRemoval)
            if end != .exited(EXIT_CODE_ZERO) {
                windowsLogger.error("can't remove the old entry of the permission: tccutil \(String(describing: end), privacy: .public)")
            }
        },
        openSystemSettings: {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
            NSWorkspace.shared.open(url)
        },
        showPanel: { MenuBarItem.shared.showPanel() },
        closePanel: { MenuBarItem.shared.closePanel() },
        report: { windowsLogger.error("can't ask macOS for the permission to control the windows: \($0, privacy: .public)") },
        // The user looks at MarSpace right after they gave the permission: a second isn't felt as waiting
        pause: { try? await Task.sleep(for: .seconds(1)) },
    )
}

// MARK: - The question of a new process

extension WindowControlPermission {
    private static let argumentOfNewProcess = "--is-window-control-granted"
    /// Measured on macOS 27.2.1 (2026-12-23): 10 ms, and 360 ms for the first start of a new build, which macOS checks
    private static let slowAnswerOfNewProcess: Duration = .milliseconds(500)
    /// Longer than the slowest answer above by far. AltTab stops its process after the same time
    private static let deadlineOfNewProcess: Duration = .seconds(3)
    /// The user clicked and waits for System Settings. `tccutil` answers for an unknown app in 20 to 70 ms. A removal wasn't measured,
    /// it takes the permission away
    fileprivate static let deadlineOfRemoval: Duration = .seconds(3)

    /// Not 0, 1 or 2, which a process also ends with when it never came to the question
    enum ExitCode: Int32 {
        case granted = 20
        case notGranted = 21
        case unknown = 22

        init(_ answer: Answer) {
            self = switch answer {
                case .granted: .granted
                case .notGranted: .notGranted
                case .unknown: .unknown
            }
        }

        var answer: Answer {
            switch self {
                case .granted: .granted
                case .notGranted: .notGranted
                case .unknown: .unknown("the new process can't ask either")
            }
        }
    }

    /// MarSpace started itself only to ask macOS: it answers with its exit code
    static func answerIfThisProcessIsOnlyAsked() {
        guard CommandLine.arguments.dropFirst() == [argumentOfNewProcess] else { return }
        exit(ExitCode(shared.answerOfThisProcess()).rawValue)
    }

    fileprivate static func askNewProcess() async -> Answer {
        guard let executable = Bundle.main.executableURL else { return .unknown("\(aeroSpaceAppName) doesn't find its own executable") }
        let start = ContinuousClock.now
        let end = await Process.run(executable, [argumentOfNewProcess], deadline: deadlineOfNewProcess)
        let duration = ContinuousClock.now - start
        let message = "asked in a new process for the permission: ms=\(duration.milliseconds) end=\(end)"
        if duration > slowAnswerOfNewProcess {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
        return answer(of: end)
    }

    static func answer(of end: ProcessEnd) -> Answer {
        if case .exited(let status) = end, let exitCode = ExitCode(rawValue: status) { return exitCode.answer }
        return .unknown("the new process ended with \(end)")
    }
}

enum ProcessEnd: Equatable {
    case exited(Int32)
    case crashed(signal: Int32)
    case notStarted(String)
    /// It was stopped: nothing waits for it forever
    case tookTooLong
}

extension Process {
    /// - Parameter deadline: the process is stopped after it
    static func run(_ executable: URL, _ arguments: [String], deadline: Duration) async -> ProcessEnd {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let start = ContinuousClock.now
        let watchdog = Task.startUnstructured {
            try await Task.sleep(for: deadline)
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        let end: ProcessEnd = await withCheckedContinuation { continuation in
            process.terminationHandler = {
                continuation.resume(returning: $0.terminationReason == .exit ? .exited($0.terminationStatus) : .crashed(signal: $0.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .notStarted(error.localizedDescription))
            }
        }
        return end == .crashed(signal: SIGTERM) && ContinuousClock.now - start >= deadline ? .tookTooLong : end
    }
}

/// The labels of System Settings, in its language
enum SystemSettingsLabel: String {
    case allowAllApps = "ACCESSIBILITY_ADD_BYPASS"
    case confirm = "ACCESSIBILITY_BYPASS_ALLOW"

    /// As Apple calls it in English (https://support.apple.com/en-us/149699), if System Settings doesn't tell
    private var inEnglish: String {
        switch self {
            case .allowAllApps: "Bypass System Protections"
            case .confirm: "Allow System & App Protection Override"
        }
    }

    var text: String {
        guard #available(macOS 27.3, *), let settings = Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex") else { return inEnglish }
        let ofSettings = UserDefaults.standard.persistentDomain(forName: "com.apple.systempreferences")?["AppleLanguages"] as? [String]
        let languages = (ofSettings ?? Locale.preferredLanguages).map { Locale.Language(identifier: $0) }
        return settings.localizedString(forKey: rawValue, value: inEnglish, table: nil, localizations: languages)
    }
}
