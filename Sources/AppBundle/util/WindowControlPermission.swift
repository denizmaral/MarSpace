import AppKit
@preconcurrency @unsafe import ApplicationServices
import Common

/// The permission to find, move and focus the windows of other apps. macOS 27.3 split the old Accessibility permission
/// (https://developer.apple.com/news/?id=oqng0zjk, https://support.apple.com/en-us/149699): "Accessibility" is for assistive
/// apps, every other app belongs in "System & App Protection Override", where the user allows it to control all apps or only
/// some. A permission that was given before stays
enum WindowControlPermission {
    /// The list in System Settings › Privacy & Security that MarSpace is allowed in
    enum List {
        case accessibility
        case protectionOverride

        static var ofThisMac: List {
            if #available(macOS 27.3, *) { .protectionOverride } else { .accessibility }
        }

        /// What is missing
        var request: String {
            switch self {
                case .accessibility: "\(aeroSpaceAppName) needs the Accessibility permission to move windows"
                case .protectionOverride: "\(aeroSpaceAppName) needs your permission to move windows"
            }
        }

        /// How to give the permission. nil: macOS says it itself. macOS 27.3 opens no dialog for a request, it only lists the app
        /// in System Settings, where it offers to allow single apps: the windows of the others would stay where they are
        var instructions: String? {
            switch self {
                case .accessibility: nil
                case .protectionOverride: """
                    Turn on \(aeroSpaceAppName) in System Settings › Privacy & Security › System & App Protection Override, and choose \
                    “Bypass System Protections”: it has to reach the windows of all apps.
                    """
            }
        }
    }

    /// Whether the windows of all apps can be moved
    static func isGranted() -> Bool { ask(prompt: false) }

    /// macOS lists the app in System Settings and, before 27.3, asks the user
    static func request() { _ = ask(prompt: true) }

    private static func ask(prompt: Bool) -> Bool {
        AXIsProcessTrustedWithOptions(options(prompt: prompt, allApps: allApps) as CFDictionary)
    }

    /// - Parameter allApps: without it, macOS 27.3 says yes when the user allowed a single app. nil: an older macOS, which knows
    ///   only one answer for all apps
    static func options(prompt: Bool, allApps: (key: String, value: String)?) -> [String: Any] {
        var options: [String: Any] = [promptKey: prompt]
        if let allApps { options[allApps.key] = allApps.value }
        return options
    }

    private static let promptKey: String = unsafe kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String // A constant: not owned

    /// Looked up in the running macOS: the SDKs before 27.3, which MarSpace is built with too, don't declare the constants
    private static let allApps: (key: String, value: String)? = {
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let value = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (key, value)
    }()

    private static func constant(_ name: String) -> String? {
        guard let framework = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString),
              let address = unsafe CFBundleGetDataPointerForName(framework, name as CFString)
        else { return nil }
        return unsafe address.load(as: CFString.self) as String
    }

    /// At the first launch, where macOS says nothing. Later the panel says it
    @MainActor static func explain(_ list: List, instructions: String) {
        let alert = NSAlert()
        alert.messageText = list.request
        alert.informativeText = """
            \(instructions)

            macOS warns you that this permission is a powerful one. \(aeroSpaceAppName) uses it to find, move and focus your windows.
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openSystemSettings() }
    }

    @MainActor static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}
