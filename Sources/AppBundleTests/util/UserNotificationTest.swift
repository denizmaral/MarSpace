@testable import AppBundle
import Testing

@MainActor
struct UserNotificationTest {
    /// - Returns: what macOS is asked for
    private func post(_ permission: UserNotification.Permission, isAllowed: Bool) async throws -> [String] {
        var done: [String] = []
        let notification = UserNotification(system: .init(
            isAllowed: { isAllowed },
            ask: {
                done.append("asks")
                return isAllowed
            },
            add: { id, title, _ in done.append("\(id): \(title)") },
            show: { _ in },
        ))
        let isTold = try await notification.post(.crash, "title", "text", permission)
        assertEquals(isTold, isAllowed)
        return done
    }

    /// Decided by the owner (2026-12-27): a crash is no moment for a question
    @Test func testOneOnlyIfAllowedNeverAsks() async throws {
        assertEquals(try await post(.onlyIfAllowed, isAllowed: false), [])
        assertEquals(try await post(.onlyIfAllowed, isAllowed: true), ["crash: title"])
        assertEquals(try await post(.ask, isAllowed: false), ["asks"])
        assertEquals(try await post(.ask, isAllowed: true), ["asks", "crash: title"])
    }

    @Test func testAClickLeadsToWhatItIsAbout() {
        var shown: [SettingItem?] = []
        let notification = UserNotification(system: .init(isAllowed: { true }, ask: { true }, add: { _, _, _ in }, show: { shown.append($0) }))
        notification.wasClicked("toldAboutVersion") // Of an earlier version of MarSpace: the text is frozen
        notification.wasClicked("crash")
        notification.wasClicked("of a later version")
        assertEquals(shown, [.updates, nil, nil])
    }
}
