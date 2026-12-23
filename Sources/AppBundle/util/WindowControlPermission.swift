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
    /// How the user gives it. A permission that was given before an update of macOS stays
    enum Procedure {
        /// Before macOS 27.3: macOS shows a dialog when it's asked for the permission, which is about all apps
        case dialog
        /// Since macOS 27.3: macOS shows nothing. The user adds the app to a list in System Settings, for all apps or for some
        /// - Parameter allApps: nil: macOS doesn't have the question that it should have
        case list(allApps: AllApps?)

        static let ofThisMac: Procedure = {
            guard #available(macOS 27.3, *) else { return .dialog }
            let allApps = AllApps.ofThisMac
            if allApps == nil { windowsLogger.error("macOS can't be asked whether \(aeroSpaceAppName, privacy: .public) may control all apps") }
            return .list(allApps: allApps)
        }()

        /// The options of `AXIsProcessTrustedWithOptions`. nil: there is no way to ask. Not the question without the apps: since
        /// macOS 27.3 the answer to it is yes as soon as the user allowed a single app
        /// - Parameter isRequest: macOS lists the app in System Settings
        func question(isRequest: Bool) -> [String: Any]? {
            let prompt = [WindowControlPermission.promptKey: isRequest as Any]
            return switch self {
                case .dialog: prompt
                case .list(let allApps?): prompt.merging([allApps.key: allApps.value]) { _, new in new }
                case .list(nil): nil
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

    /// What macOS does and shows
    @MainActor
    struct System {
        /// `AXIsProcessTrustedWithOptions`
        let isTrusted: @MainActor (_ question: [String: Any]) -> Bool
        /// ``isGrantedInThisProcess()`` in a process that was just started
        let isGrantedInNewProcess: @MainActor () async -> Bool
        /// Removes the app from the list in System Settings
        let removeEntry: @MainActor () async -> Void
        let openSystemSettings: @MainActor () -> Void
        /// The panel of the menu bar item says what to do (``PermissionCallout``)
        let showPanel: @MainActor () -> Void
        /// Between two questions
        let pause: @MainActor () async -> Void
    }

    static let shared = WindowControlPermission(procedure: .ofThisMac, system: .live)

    let procedure: Procedure
    let system: System

    func waitUntilGranted_nonCancellable() async {
        if await isGranted() { return }
        switch procedure {
            case .dialog: await request()
            case .list: system.showPanel() // The user has to know what to do there before System Settings is open
        }
        while await !isGranted() { await system.pause() }
    }

    /// At the launch, if macOS shows a dialog, and whenever the user asks for it in the panel
    func request() async {
        // macOS asks, and offers to add the app, only while there is no entry of it. One stays when the signature of the app
        // changes (switched on, but not valid), and when the user allowed only some apps
        await system.removeEntry()
        if let question = procedure.question(isRequest: true) { _ = system.isTrusted(question) }
        switch procedure {
            case .dialog: break // It leads to System Settings
            case .list: system.openSystemSettings()
        }
    }

    func isGrantedInThisProcess() -> Bool {
        procedure.question(isRequest: false).map(system.isTrusted) ?? false
    }

    private func isGranted() async -> Bool {
        switch procedure {
            case .dialog: isGrantedInThisProcess()
            // The answer to a process may stay the same after the user allowed some apps, or after the entry was removed (AltTab)
            case .list: await system.isGrantedInNewProcess()
        }
    }
}

extension WindowControlPermission.System {
    fileprivate static let live = Self(
        isTrusted: { AXIsProcessTrustedWithOptions($0 as CFDictionary) },
        isGrantedInNewProcess: {
            guard let executable = Bundle.main.executableURL else { return false }
            let start = ContinuousClock.now
            let answer = await Process.run(executable, [WindowControlPermission.questionOfNewProcess])
            let duration = ContinuousClock.now - start
            let message = "asked in a new process for the permission: ms=\(duration.milliseconds) exitCode=\(answer.map(String.init) ?? "not started")"
            if duration > WindowControlPermission.pauseBetweenQuestions {
                perfLogger.error("slow: \(message, privacy: .public)")
            } else {
                perfLogger.debug("\(message, privacy: .public)")
            }
            return answer == EXIT_CODE_ZERO
        },
        removeEntry: { _ = await Process.run(URL(filePath: "/usr/bin/tccutil"), ["reset", "Accessibility", aeroSpaceAppId]) },
        openSystemSettings: {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
            NSWorkspace.shared.open(url)
        },
        showPanel: { MenuBarItem.shared.showPanel() },
        pause: { try? await Task.sleep(for: WindowControlPermission.pauseBetweenQuestions) },
    )
}

extension WindowControlPermission {
    fileprivate static let questionOfNewProcess = "--is-window-control-granted"
    /// While MarSpace waits for the permission. A question that takes longer is reported as slow
    fileprivate static let pauseBetweenQuestions: Duration = .seconds(1)

    /// MarSpace started itself only to ask macOS (see ``System/isGrantedInNewProcess``): it answers with its exit code
    static func answerIfThisProcessIsOnlyAsked() {
        if CommandLine.arguments.dropFirst() == [questionOfNewProcess] {
            exit(shared.isGrantedInThisProcess() ? EXIT_CODE_ZERO : EXIT_FAILURE)
        }
    }
}

extension Process {
    /// - Returns: the exit code. nil: it can't be started
    fileprivate static func run(_ executable: URL, _ arguments: [String]) async -> Int32? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            if (try? process.run()) == nil { continuation.resume(returning: nil) }
        }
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
