---
paths:
  - "Sources/AppBundle/tree/**"
  - "Sources/AppBundle/command/impl/**"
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
  "save the changes?" came back as a new window, without its tile and its pin (`CloseCommandTest.testAWindowWhoseAppAsksBackKeepsItsPlace`). Still open:
  `macos-native-fullscreen` and `macos-native-minimize` put the window into the container of the state that they ask for.
