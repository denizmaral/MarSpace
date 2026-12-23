@testable import AppBundle
import Common
import Testing

/// The titles of many windows (`list-windows`) are asked from their apps
@MainActor
@Suite(.serializedGlobally)
struct WindowTitlesTest {
    init() { setUpWorkspacesForTests() }

    /// The app hangs at the title of its second window. It cost a hung app 1.5 s for each of its windows
    @Test func testAnAppThatDoesNotAnswerInTimeIsNotAskedForTheOtherTitles() async throws {
        let hung = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(50), appName: { "hung" }, probe: { _ in }, didRecover: {})
        var asked: [Int] = []
        let titles = try await hung.answerEach(of: [1, 2, 3, 4], .cancellable) { window in
            asked.append(window)
            if window == 2 { try await Task.sleep(for: .seconds(10)) }
            return "title \(window)"
        }
        assertEquals(titles, [1: "title 1"])
        assertEquals(asked, [1, 2])
        assertEquals(try await hung.answerEach(of: [1], .cancellable) { _ in "asked again" }, [:])

        let healthy = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(50), appName: { "healthy" }, probe: { _ in }, didRecover: {})
        assertEquals(try await healthy.answerEach(of: [5, 6], .cancellable) { "title \($0)" }, [5: "title 5", 6: "title 6"])
    }

    /// The deadline is about one question
    @Test func testAnAppWithManyWindowsIsNotTakenForAHungOne() async throws {
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(100), appName: { "test" }, probe: { _ in }, didRecover: {})
        let titles = try await answers.answerEach(of: Array(1 ... 8), .cancellable) { window in
            try await Task.sleep(for: .milliseconds(20))
            return "title \(window)"
        }
        assertEquals(titles.count, 8)
        #expect(!answers.isDegraded)
    }

    @Test func testListWindowsAsksForTheTitlesOnlyIfItShowsThem() async {
        let windows = [1, 2].map { TestWindow.new(id: $0, parent: Workspace.get(byName: "a").rootTilingContainer) }
        #expect(windows[0].focusWindow())
        let withoutTitles = await parseCommand("list-windows --all --format %{window-id}").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(withoutTitles.stdout, ["1", "2"])
        assertEquals(windows.map(\.titleReadsForTest), [0, 0])

        let withTitles = await parseCommand("list-windows --all --format %{window-title}").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(withTitles.stdout, windows.map(\.description))
        assertEquals(windows.map(\.titleReadsForTest), [1, 1])
    }
}
