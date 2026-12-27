import UserNotifications

/// The notifications of MarSpace, and what a click on one does
@MainActor
final class UserNotification: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UserNotification(system: .live)

    /// macOS keeps a notification with this name, also over an update: a click on it reaches a later version. A new one takes the place of the one of its kind
    enum Kind: String {
        case update = "toldAboutVersion"
        case crash
    }

    enum Permission {
        /// macOS asks the user, the first time that there is something to say
        case ask
        /// A bad moment for a question
        case onlyIfAllowed
    }

    @MainActor
    struct System {
        let isAllowed: @MainActor () async -> Bool
        let ask: @MainActor () async throws -> Bool
        let add: @MainActor (_ id: String, _ title: String, _ text: String) async throws -> Void
        let show: @MainActor (SettingItem?) -> Void
    }

    private let system: System

    init(system: System) { self.system = system }

    /// - Returns: whether the user allows notifications
    func post(_ kind: Kind, _ title: String, _ text: String, _ permission: Permission) async throws -> Bool {
        let isAllowed = switch permission {
            case .ask: try await system.ask()
            case .onlyIfAllowed: await system.isAllowed()
        }
        if isAllowed { try await system.add(kind.rawValue, title, text) }
        return isAllowed
    }

    /// A click on a notification of an earlier run: macOS tells it to who listens at the launch
    func listen() { if case .developmentBuild = UpdateSupport.ofThisCopy {} else { UNUserNotificationCenter.current().delegate = self } }

    /// Otherwise macOS shows none while the window of MarSpace is in front
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await wasClicked(response.notification.request.identifier)
    }

    /// - Parameter id: also of a kind that only a newer version knows
    func wasClicked(_ id: String) {
        switch Kind(rawValue: id) {
            case .update: system.show(.updates)
            case .crash, nil: system.show(nil)
        }
    }
}

extension UserNotification.System {
    fileprivate static let live = Self(
        isAllowed: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized },
        ask: { try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) },
        add: { id, title, text in
            let content = UNMutableNotificationContent()
            (content.title, content.body) = (title, text)
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        },
        show: { WindowController.shared.show($0) },
    )
}
