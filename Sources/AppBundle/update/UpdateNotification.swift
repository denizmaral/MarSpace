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
    private let post: Post
    private let open: @MainActor () -> Void

    /// - Returns: whether the user allows notifications
    typealias Post = @MainActor (_ title: String, _ text: String) async throws -> Bool

    init(
        defaults: UserDefaults = .standard,
        post: @escaping Post = UpdateNotification.post,
        open: @escaping @MainActor () -> Void = { WindowController.shared.show(.updates) },
    ) {
        (self.defaults, self.post, self.open) = (defaults, post, open)
    }

    func tell(_ release: Release) async {
        let version = release.version.description
        if defaults.string(forKey: Self.told) == version { return }
        do {
            // One that wasn't shown is told with the next check
            guard try await post("\(aeroSpaceAppName) \(version) is available", "Click to see it. Nothing is installed without you.") else { return }
            defaults.set(version, forKey: Self.told)
        } catch {
            updateLogger.error("no notification: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// macOS asks the user for the permission here: when there is something to say for the first time
    private static func post(_ title: String, _ text: String) async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert]) else { return false }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = (title, text)
        try await center.add(UNNotificationRequest(identifier: told, content: content, trigger: nil))
        return true
    }

    /// A click on a notification of an earlier run: macOS tells it to who listens at the launch
    func listen() { if case .developmentBuild = UpdateSupport.ofThisCopy {} else { UNUserNotificationCenter.current().delegate = self } }

    /// Otherwise macOS shows none while the window of MarSpace is in front
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { await wasClicked() }

    func wasClicked() { open() }
}
