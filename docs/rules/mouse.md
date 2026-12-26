---
paths:
  - "Sources/AppBundle/mouse/**"
  - "Sources/AppBundle/MissionControl.swift"
---

# The mouse and the windows under it

- The frame that an app gives is where it put its window, not where the window is on the screen: macOS moves windows without telling their apps, and
  announces only some of its views. What acts on the window under the mouse compares the frame with the bounds of the window server. Evidence:
  `UnderMouse.window(managed:)`, `UnderMouseTest.testTheMouseFocusesNothingWhileTheDesktopIsShown`. Still open: the swipes over the columns
  (`trackpadColumnScrolling.swift`) ask only the app.
- What the mouse was over is recorded at its moves and kept until a move says otherwise, not as a sign for "the next move": moves come while a session is under
  way (the focus is back from a fullscreen Space, its windows aren't yet), and the first one uses the sign up. Evidence:
  `FocusFollowsMouseTrackerTest.testTheMouseComesBackFromAFullscreenSpaceOverAnotherWindow`.
- A state that can last has an end, and the user does something else in between: the focus that was changed meanwhile stays. The exception is the way back from
  a window in macOS fullscreen (the owner, 2026-11-20: the mouse wins). Evidence: `UnderMouseTest.testTheWindowThatWasOpenedFromTheDesktopKeepsTheFocus`.
- `DesktopState.withoutItsWindows` can last: every tile is where the user keeps it, on another Space. Who waits for the windows to come back stops as soon as one is
  there. Evidence: `FocusFollowsMouseTrackerTest.testTheMouseBetweenFloatingWindowsWhileEveryTileIsOnAnotherSpace`.
- Whether a window is on the Space of a window in macOS fullscreen is `Window.isOnTheSpaceOfMacosFullscreen`, not its parent: a dialog can be over that window, or on the
  desktop of another monitor. Evidence: `MonitorSpacesTest`, and two places that had asked for the parent.
- The focus alone doesn't tell that the desktop is covered: a dialog can have it, or it stays where it was because MarSpace doesn't know the window in fullscreen (a
  video). `MonitorInfo.desktop` also asks the tiles, and those are gone behind the lock screen too, where nobody was on another Space. Evidence:
  `FocusFollowsMouseTrackerTest.testTheMouseComesBackFromASpaceWithoutAFocusedFullscreenWindow` and `testTheMouseMovesWhileTheScreenIsLocked`.
