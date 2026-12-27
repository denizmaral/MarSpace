@testable import AppBundle
import Common
import Darwin
import Testing

/// The title of a window is asked from its app. A list goes on without the ones that don't come in time, a decision waits
@MainActor
@Suite(.serializedGlobally)
struct WindowTitlesTest {
    init() { setUpWorkspacesForTests() }

    private func list(_ format: String) async -> [String] {
        await parseCommand("list-windows --all --format '\(format)'").cmdOrDie.run(.defaultEnv, .emptyStdin).stdout
    }

    /// Two windows of each app, with the ids 10 and 11, 20 and 21, …
    private func windows(_ apps: [TestApp]) -> [TestWindow] {
        let workspace = Workspace.get(byName: "a")
        let windows = apps.flatMap { app in
            [0, 1].map { TestWindow.new(id: OpaqueWindowId(UInt64(app.pid) * 10 + $0), parent: workspace.rootTilingContainer, app: app) }
        }
        #expect(windows[0].focusWindow())
        return windows
    }

    /// `list-windows` asked one window after the other, and waited for each window of a hung app
    @Test func testHungAppsHoldUpAListOnceAndAtTheSameTime() async {
        enum Event { case asked, gaveUp }
        var events: [Event] = []
        let apps = [1, 2, 3].map { TestApp(pid: $0) }
        let windows = windows(apps)
        for app in apps.prefix(2) {
            app.beforeATitleForTest = {
                events.append(.asked)
                do { try await Task.sleep(for: .seconds(10)) } catch {
                    events.append(.gaveUp)
                    throw error
                }
            }
        }
        let expected = ["10 .", "11 .", "20 .", "21 .", "30 TestWindow(30).", "31 TestWindow(31)."]
        assertEquals(await list("%{window-id} %{window-title}."), expected)
        assertEquals(events, [.asked, .asked, .gaveUp, .gaveUp]) // One title of each app, both at once
        assertEquals(windows.map(\.titleReadsForTest), [1, 0, 1, 0, 1, 1])

        assertEquals(await list("%{window-id} %{window-title}."), expected)
        assertEquals(windows.map(\.titleReadsForTest), [1, 0, 1, 0, 2, 2]) // They aren't asked until they answer again
    }

    /// The rules of a window run once: an empty title would be a rule that never runs
    @Test func testARuleGetsTheTitleOfAnAppThatDoesNotAnswerInTime() async throws {
        let app = TestApp(pid: 1)
        let window = windows([app])[0]
        app.beforeATitleForTest = { try await Task.sleep(for: .seconds(10)) }
        assertEquals(await list("%{window-title}."), [".", "."])
        assertEquals(app.answers.isDegraded, true)

        app.beforeATitleForTest = nil // It answers, and hasn't answered its probe yet
        let title = try CaseInsensitiveRegex.new("TestWindow").get()
        assertEquals(await WindowMatcher(windowTitleRegexSubstring: title).matches(window), true)
        assertEquals(await parseCommand("echo -- %{window-title}").cmdOrDie.run(.defaultEnv, .emptyStdin).stdout, ["TestWindow(10)"])
    }

    /// The deadline is about one question
    @Test func testAnAppWithManyWindowsIsNotTakenForAHungOne() async throws {
        let app = TestApp(pid: 1, deadline: .seconds(1)) // It doesn't hang: a busy Mac has the time between an answer and the deadline
        let workspace = Workspace.get(byName: "a")
        let windows = (1 ... 8).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer, app: app) }
        app.beforeATitleForTest = { try await Task.sleep(for: .milliseconds(150)) } // Together longer than the deadline
        assertEquals(try await app.titles(of: windows.map(\.windowId)).count, 8)
        assertEquals(app.answers.isDegraded, false)
    }

    /// Of the app that all tests share: the main thread is busy for longer than the deadline of an app that hangs
    @Test func testABusyMainThreadCostsNoTitles() async {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        TestApp.shared.beforeATitleForTest = { usleep(300_000) }
        defer { TestApp.shared.beforeATitleForTest = nil }
        assertEquals(await list("%{window-title}"), ["TestWindow(1)"])
        assertEquals(TestApp.shared.answers.isDegraded, false)
    }

    @Test func testAListWithoutTitlesAsksNoApp() async {
        let windows = windows([TestApp(pid: 1)])
        assertEquals(await list("%{window-id}"), ["10", "11"])
        assertEquals(windows.map(\.titleReadsForTest), [0, 0])
    }
}
