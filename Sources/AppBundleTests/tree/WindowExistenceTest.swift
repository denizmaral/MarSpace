@testable import AppBundle
import Testing

struct WindowExistenceTest {
    /// Every refresh session checks that the registered windows still exist. A window that its app lists does: only the
    /// others (on another macOS Space, a background tab, closed) are asked, with an accessibility call each
    @Test func testOnlyTheWindowsThatArentListedAreAsked() {
        let registered: [UInt32: String] = [1: "listed", 2: "on another Space", 3: "closed", 4: "listed too"]
        var asked: [String] = []
        let existing = registered.filterExisting(listed: [1, 4, 5]) { window in
            asked.append(window)
            return window != "closed"
        }
        assertEquals(existing, [1: "listed", 2: "on another Space", 4: "listed too"])
        assertEquals(asked.sorted(), ["closed", "on another Space"])
    }

    /// The probe of a slow app asks about the windows that the app opened meanwhile too, like the session that follows
    @Test func testTheListedWindowsAreAdded() {
        let known: [UInt32: String] = [1: "known", 2: "not listed"]
        assertEquals(known.adding(listed: [(1, "listed"), (3, "opened meanwhile")]), [1: "known", 2: "not listed", 3: "opened meanwhile"])
    }
}
