import AppUpdate
import Common
import UserNotifications

/// Tells about a new version, so that somebody who never opens the panel hears of it: each version once. A click leads to where it's installed
@MainActor
final class UpdateNotification: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateNotification()

    /// What the user was told already. No setting: a state
    private static let told = "toldAboutVersion"
    private let defaults: UserDefaults
    private let post: @MainActor (_ title: String, _ text: String) -> Void
    private let open: @MainActor () -> Void

    init(
        defaults: UserDefaults = .standard,
        post: @escaping @MainActor (_ title: String, _ text: String) -> Void = UpdateNotification.post,
        open: @escaping @MainActor () -> Void = { WindowController.shared.show(.behavior) },
    ) {
        (self.defaults, self.post, self.open) = (defaults, post, open)
    }

    func tell(_ release: Release) {
        if defaults.string(forKey: Self.told) == release.version.description { return }
        defaults.set(release.version.description, forKey: Self.told)
        post("\(aeroSpaceAppName) \(release.version) is available", "Click to see it. Nothing is installed without you.")
    }

    /// macOS asks the user for the permission here: when there is something to say for the first time
    private static func post(_ title: String, _ text: String) {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        Task.startUnstructured { @MainActor in
            do {
                guard try await center.requestAuthorization(options: [.alert]) else { return }
                let content = UNMutableNotificationContent()
                (content.title, content.body) = (title, text)
                try await center.add(UNNotificationRequest(identifier: told, content: content, trigger: nil))
            } catch {
                updateLogger.error("no notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// A click on a notification of an earlier run: macOS tells it to who listens at the launch
    func listen() { if case .developmentBuild = UpdateSupport.ofThisCopy {} else { UNUserNotificationCenter.current().delegate = self } }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { await wasClicked() }

    func wasClicked() { open() }
}
