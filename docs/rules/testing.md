---
paths:
  - "Sources/AppBundleTests/**"
  - "Sources/McpTests/**"
  - "Sources/ReleaseToolTests/**"
---

# Tests

- A test drives the production function that makes the decision, to its end. A helper that rebuilds a step of it (e.g. what a
  verdict does to the events) stays green when that step breaks: move the step into a function that both the production code and
  the test call, and leave only the system call outside. Evidence: `ColumnScrollGestureTest.eventsThatTheAppGets` drives
  `TrackpadColumnScrolling.Outcome.deliver(_:)`; it was rebuilt in the test twice, and two bugs were in the part that wasn't
  tested. The steps of a session after a command are `refreshModel_nonCancellable()`, and a whole one is `runLightSession`: it runs in the
  tests too (`DeskActionTest`). Those of a complete refresh session are `heavySteps`, with what the apps tell as a parameter
  (`FocusOnEmptyWorkspaceTest`). `DeskPreviewTest` listed the steps itself, and both it and the preview had left out the same one.
- A test answers a question that production asks back as production does at that moment, not always with yes. Evidence: `NativeWindowsTest` said of a window that was
  just found that MarSpace has it, and a case that can't happen passed.
- An expectation has no special case in a loop: the case gets a test of its own.
- The values of a test are those that could break the claim, not those that confirm it. Evidence: "Dial is always equally wide"
  was tested with the letters A to T, and W is wider (`MenuBarItemTest.testTheDialIsAlwaysEquallyWideWithNamesOfOneLetter`).
- A test of something drawn looks at its pixels. That two states differ doesn't show what is drawn. Evidence:
  `MenuBarItemTest.testTheAppInFrontIsOnTopOfTheDeck` compared two states, and stayed green with the cards in the wrong order.
- What the mouse does in a view is tested with its events, sent to the window that has the view (`WindowMouse`), not only with the
  model behind it. Evidence: `HandTest` was green while a view that only watches the pointer kept every click and drag on a workspace
  with two windows (`WorkspaceMapTest`).
- A sample that stands for the answer of an outside tool or service says whether it was recorded or written by hand, and
  no document calls a written one recorded.
- A test of a function doesn't compare two of its own results: both sides have the same mistake. It compares with a value or goes
  back through the reader. Evidence: `SettingsTest.testTypedActionsBuildTheCommandsOfTheirCommandLines` compared the descriptions
  of two equal commands, and the description of `workspace 1#main` meant the workspace 1.
- What is beside a window, and where a workspace ends, is tried with a column too (`h[1, v[2, 3]]`): with two tiles side by side the container of the window is the
  root. Evidence: "Move" went on to the next monitor only from the root, and its tests had two tiles (`NextMonitorTest.testAWindowOfAColumnGoesOnAtOnce`).
- What a command changes besides what the test is about is brought back too: the state that all tests start with is set in `setUpWorkspacesForTests()`. Evidence:
  `enable off` also leaves the binding mode, and two tests that start in the main mode would have failed after it, depending on the order.
- A test shows nothing on the Mac that it runs on, and never takes its keyboard: somebody works there. Its windows are transparent, behind all others
  and never activated (`WindowMouse`), and it opens no menu: that one is above everything and takes every key. Evidence: a test that chose
  from the menu of "Add Shortcut" interrupted the typing of the owner. A panel that doesn't activate its app gets the keyboard with a click, and with
  a call of `becomeKey()`, invisible or not, while the app in front seems to keep it: in a test it can't become key (`PanelMouseTest`, `WindowMouse` refuses it otherwise),
  and the test calls what follows from it (`PanelWindow.tookTheKeyboard()`). Evidence: 580
  times in one evening the keys of the owner went nowhere. Only the log of the window server tells it ("key thief").
- What a test asks for in the background can be answered during the next one, which has windows with the same ids. A test of the answers has ids of its own.
  Evidence: `DeskTitlesTest` got the titles of windows 1 and 2 of the search tests, in 8 of 20 runs on a busy Mac.
- A test can end anywhere, and all the others are in the same process: what it leaves listening there works on in them. Evidence: `testHeldKeysDontChangeWhatIsOpen` ended while
  it recorded. The key monitor kept the keys of `testAnActionGetsTheKeysThatArePressed` in half of the runs after it, since AppKit asks the monitors in any order (`docs/rules/window.md`).
- A test asks nothing of the Mac that it runs on: no mouse, no keyboard, no screens. The exception is a test of the agreement with
  macOS (`RunningAppsTest`), which takes both answers at the same moment. Evidence: `isLeftMouseButtonDown` asked the real
  mouse, and `WindowDragTest` failed while somebody held the button.
- While a window in macOS fullscreen is shown, the windows of the desktop are `.onHiddenSpace`, and they come back in a session after the focus. A test of such a
  visit runs those sessions (`heavySteps`): with windows that stay alive it was green while the mouse didn't get the focus back.
- What macOS or an app does later, a test double can do later too. One that answers at once hides what happens in between: the user has gone
  on, and the answer to the request before arrives. Evidence: `TestWindow.nativeFocusForTest`, an app that came to the front late took
  the user off an empty workspace.
- An order that a test needs doesn't come from times: on a busy Mac two sleeps end in the other order. What has to be over before a request ends is done in the request itself, or the
  test holds the request back. Evidence: `AppAnswersTest.testAMissFromBeforeARecoveryDoesntDegradeAgain` had deadlines of 100 ms and a sleep of 50 ms, and failed once in a run of all tests.
- A check that looked at nothing must not pass for a clean one: read how many files it saw. Evidence: `format.sh` said "0 files formatted, 1 file skipped"
  in every worktree below `.claude`, and four places went unnoticed.
- That one step comes before another ("checked before it's mounted") is shown with an input on which the second one fails: with one that both take, the test is green in
  either order. Evidence: `UpdateInstallerTest.anImageIsCheckedBeforeItIsMounted` has bytes that are no image.
- That nothing is left behind is asked of the whole place where it would be, which the test chooses, not of the names that it expects. Evidence:
  `UpdateInstallerTest.aRefusedReleaseIsRemoved` looked for the name of the image, and stayed green while the unpacked app stayed.
- Tests that make or mount disk images are in `DiskImages`, one after the other: all programs look at every new disk, and one that is looked at isn't let go of.
- A real process in a test goes on when the test says so (`Script.goOn()`), not after a sleep that covers the step before, and it's ended after a while with all that it started: one that hangs fails the test, not the run.
  Evidence: `ProcessEndTest` gave the watching 0.2 s, and `CrashWatchTest` had a loop that never ended if the binary said nothing.
- A test of a view runs in a program that is linked with the SDK of the app (`./swift-test.sh`, `/usr/bin/swift test`): SwiftUI takes its behavior from there. Evidence: the test program of the
  toolchain of swift.org is linked with the SDK 14. On macOS 27.3.1 a page didn't scroll to a setting in it, in four cases of `WindowPagesTest`, while the same code scrolled in a program linked with
  15.0 or later. `TestHostTest` fails there.
