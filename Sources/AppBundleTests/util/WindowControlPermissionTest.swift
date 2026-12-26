@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
struct WindowControlPermissionTest {
    /// macOS as the permission sees it, with a user who gives it after a while
    @MainActor
    final class MacOs {
        enum Access { case none, someApps, allApps, canNotBeAsked }
        enum Event: Equatable { case showsPanel, closesPanel, removesEntry, isRequested, opensSystemSettings, isAskedAgain, reports(String) }

        var events: [Event] = []
        /// After each pause
        private var accesses: [Access]
        private var access: Access

        init(_ access: Access, then accesses: [Access] = []) {
            self.access = access
            self.accesses = accesses
        }

        func permission(_ procedure: WindowControlPermission.Procedure) -> WindowControlPermission {
            WindowControlPermission(procedure: procedure, system: .init(
                isTrusted: { [self] question in
                    if question[WindowControlPermission.promptKey] as? Bool == true { events.append(.isRequested) }
                    return switch access {
                        case .none, .canNotBeAsked: false
                        case .someApps: question["target"] as? String != "all"
                        case .allApps: true
                    }
                },
                answerOfNewProcess: { [self] in
                    access == .canNotBeAsked ? .unknown("it crashed") : permission(procedure).answerOfThisProcess()
                },
                removeEntry: { [self] in events.append(.removesEntry) },
                openSystemSettings: { [self] in events.append(.opensSystemSettings) },
                showPanel: { [self] in events.append(.showsPanel) },
                closePanel: { [self] in events.append(.closesPanel) },
                report: { [self] in events.append(.reports($0)) },
                pause: { [self] in
                    events.append(.isAskedAgain)
                    access = accesses.removeFirst()
                },
            ))
        }
    }

    private let list: WindowControlPermission.Procedure = .list(allApps: .init(key: "target", value: "all"))

    @Test func testAGivenPermissionIsNotAskedFor() async {
        let macOs = MacOs(.allApps)
        await macOs.permission(.dialog).waitUntilGranted_nonCancellable()
        await macOs.permission(list).waitUntilGranted_nonCancellable()
        assertEquals(macOs.events, [])
    }

    @Test func testTheDialogOfMacOsIsShownAtTheLaunch() async {
        let macOs = MacOs(.none, then: [.none, .allApps])
        await macOs.permission(.dialog).waitUntilGranted_nonCancellable()
        assertEquals(macOs.events, [.removesEntry, .isRequested, .isAskedAgain, .isAskedAgain, .closesPanel])
    }

    /// Since macOS 27.3. Nothing is removed before the user goes on: they may have allowed some apps
    @Test func testThePanelTellsWhatToDoWhereMacOsShowsNothing() async {
        let macOs = MacOs(.none, then: [.allApps])
        await macOs.permission(list).waitUntilGranted_nonCancellable()
        assertEquals(macOs.events, [.showsPanel, .isAskedAgain, .closesPanel])
    }

    @Test func testAccessToSomeAppsIsNotThePermission() async {
        let macOs = MacOs(.none, then: [.someApps, .someApps, .allApps])
        await macOs.permission(list).waitUntilGranted_nonCancellable()
        assertEquals(macOs.events, [.showsPanel, .isAskedAgain, .isAskedAgain, .isAskedAgain, .closesPanel])
    }

    /// macOS offers to add the app only while there is no entry of it
    @Test func testEveryRequestRemovesTheEntryFirst() async {
        let macOs = MacOs(.someApps)
        let permission = macOs.permission(list)
        await permission.request()
        await permission.request()
        assertEquals(macOs.events, [.removesEntry, .opensSystemSettings, .removesEntry, .opensSystemSettings])
    }

    /// E.g. the new process crashes. Nothing is removed or asked for: the user may have given the permission
    @Test func testNoAnswerIsNotARefusal() async {
        let macOs = MacOs(.canNotBeAsked, then: [.canNotBeAsked, .allApps])
        await macOs.permission(list).waitUntilGranted_nonCancellable()
        assertEquals(macOs.events, [.showsPanel, .reports("it crashed"), .isAskedAgain, .isAskedAgain, .closesPanel])
    }

    @Test func testOnlyAnAnswerOfTheNewProcessCounts() {
        assertEquals(WindowControlPermission.answer(of: .exited(20)), .granted)
        assertEquals(WindowControlPermission.answer(of: .exited(21)), .notGranted)
        for end in [ProcessEnd.exited(0), .exited(2), .exited(22), .crashed(signal: 20), .notStarted("no such file"), .tookTooLong] {
            guard case .unknown = WindowControlPermission.answer(of: end) else { Issue.record("\(end) is taken for an answer"); continue }
        }
    }

    /// What the new process says is what MarSpace hears
    @Test func testTheExitCodeCarriesTheAnswer() {
        for answer in [WindowControlPermission.Answer.granted, .notGranted] {
            assertEquals(WindowControlPermission.answer(of: .exited(WindowControlPermission.ExitCode(answer).rawValue)), answer)
        }
        let unknown = WindowControlPermission.answer(of: .exited(WindowControlPermission.ExitCode(.unknown("no question")).rawValue))
        assertEquals(unknown, .unknown("the new process can't ask either"))
    }

    @Test func testTheEndOfAProcess() async {
        let deadline = Duration.seconds(30) // Never reached
        assertEquals(await Process.run(URL(filePath: "/usr/bin/true"), [], deadline: deadline), .exited(0))
        assertEquals(await Process.run(URL(filePath: "/bin/sh"), ["-c", "exit 21"], deadline: deadline), .exited(21))
        assertEquals(await Process.run(URL(filePath: "/bin/sh"), ["-c", "kill -TERM $$"], deadline: deadline), .crashed(signal: SIGTERM))
        assertEquals(await Process.run(URL(filePath: "/bin/sleep"), ["60"], deadline: .milliseconds(100)), .tookTooLong)
        guard case .notStarted = await Process.run(URL(filePath: "/no/such/file"), [], deadline: deadline) else {
            Issue.record("There is no such file, but it started")
            return
        }
    }

    /// More than a pipe holds: the process would wait for a reader until its deadline
    @Test func testTheOutputOfAProcess() async throws {
        let output = try ProcessOutput()
        let bytes = 1_000_000
        assertEquals(await Process.run(URL(filePath: "/usr/bin/head"), ["-c", "\(bytes)", "/dev/zero"], output: output, deadline: .seconds(30)), .exited(0))
        assertEquals(try output.read().count, bytes)
    }

    /// Never the question of the older macOS there: one allowed app would do
    @Test(arguments: [MacOs.Access.someApps, .allApps])
    func testAMacOsThatCanNotBeAskedAboutAllAppsGivesNoAnswer(access: MacOs.Access) {
        let answer = MacOs(access).permission(.list(allApps: nil)).answerOfThisProcess()
        assertEquals(answer, .unknown("it doesn't have the question about all apps"))
    }

    @Test func testAConstantOfTheAccessibilityApiIsFoundByItsName() {
        assertEquals(WindowControlPermission.AllApps.constant("kAXTrustedCheckOptionPrompt"), WindowControlPermission.promptKey)
        assertEquals(WindowControlPermission.AllApps.constant("kAXTrustedCheckNoSuchConstant"), nil)
    }
}
