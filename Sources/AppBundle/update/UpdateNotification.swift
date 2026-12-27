import AppUpdate
import Common
import Foundation

/// Tells about a new version, so that somebody who never opens the panel hears of it: each version once. A click leads to where it's installed
@MainActor
final class UpdateNotification {
    static let shared = UpdateNotification()

    /// What the user was told already. No setting: a state
    private static let told = "toldAboutVersion"
    private let defaults: UserDefaults
    private let post: Post

    /// - Returns: whether the user allows notifications
    typealias Post = @MainActor (_ title: String, _ text: String) async throws -> Bool

    init(defaults: UserDefaults = .standard, post: @escaping Post = { try await UserNotification.shared.post(.update, $0, $1, .ask) }) {
        (self.defaults, self.post) = (defaults, post)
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
}
