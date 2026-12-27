---
paths:
  - "Sources/AppBundle/tree/**"
  - "Sources/AppBundle/command/**"
  - "Sources/AppBundle/layout/refresh.swift"
---

# The tree of the windows

- `bind(to:…)` counts as a use of the node and of everything that it's in. What MarSpace moves by itself, without the user, keeps its place in the order of use:
  `replace(with:)`, `takeChildren(of:)`, `takeWindows(of:)`. A change that needs a loop over `bind` (a tree made from a snapshot, windows that float or tile together) puts
  the order back afterwards, as a whole: `OrderOfUse`, not `markAsMostRecentChild()` for the last one used, which loses the order of the others. Evidence: the last window
  of a flattened column became the one used last, and the next window split it
  (`DwindleTest.testTheNextWindowSplitsTheFocusedOneAfterTheRootIsFlattened`); after `workspace-layout`, the focus went to another window than before when one was closed
  (`WorkspaceLayoutCommandTest.testTheOrderOfUseStays`).
  - After a restart, the order is the one in which the windows were registered: a persisted tree has only the window that was used last.
  - Still open, loops that bind window by window without it: the windows of an app that is hidden or shown again (`normalizeLayoutReason`), the dialogs that go along with a
    window (`Window.takeAlong`), the pinned windows that go along to another workspace (`movePinnedWindowsToVisibleWorkspaces`).
- What an app is asked for hasn't happened: the model follows what the app has done, not the request. Evidence: `close` forgot the window at once, and one whose app asked
  "save the changes?" came back as a new window, without its tile and its pin (`CloseCommandTest.testAWindowWhoseAppAsksBackKeepsItsPlace`). The same
  for `macos-native-fullscreen` and `macos-native-minimize`: a window that refused never got a tile again (`NativeStateCommandsTest.aWindowWhoseAppRefusesKeepsItsTile`).
- An error of the accessibility API is no empty answer. `AxAnswer` tells them apart, and `get(_:)` is only for a question where "I don't know" and "there is none" lead to the
  same. Else MarSpace goes on with what it knows, and asks again. A job that draws a conclusion from many attributes runs in `NoAnswers.none(in:)`. Evidence: an app that
  wasn't reached for a moment listed no windows, so all of them were closed, and a new window was a popup or a tile by what was missing
  (`NativeWindowsTest.testAnAppThatIsNotReachedKeepsItsWindows`, `AxWindowKindTest.testWithoutAnAnswerAWindowIsNotTakenForSomethingElse`).
- A read-only command changes nothing, also not by asking: `Workspace.get(byName:)` makes the workspace. It's looked up with `Workspace.existing(byName:)`, and the target of
  the command with `resolveTargetOrReportError(…, isReadOnly:)` (`ReadOnlyCommandTest`). Still open: the session around it follows the focus of macOS first
  (`followTheFocusOfMacos`), outside of the queue. That can register a new window that has the focus, with its window rules, and moves the focus of MarSpace.
- `RunningApps.frontmost` is nil when MarSpace is in front and when no app is, for a moment after the one in front quit. And macOS may already be bringing another one there. What
  has to be right at once doesn't depend on it. Evidence: `NSRunningApplication.bringToTheFront(activate:)`, two requests at once failed as long as they named the app in front.
