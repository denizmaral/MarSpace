---
paths:
  - "Sources/AppBundle/ui/**"
  - "Sources/AppBundle/settings/**"
---

# The window of MarSpace and the settings behind it

- What a list, a search or a selection tells apart by an id is an id of the thing, never what it looks like: the settings allow the same keys
  twice. Evidence: `Search.Target.shortcut` had the keys as its id, and the arrow keys got stuck between two of them.
- Whether something is saved, applied or sent is a state of its owner. A timer or a task that is gone says nothing about it. Evidence:
  `SettingsStore.hasUnsavedChange`; `load` asked the timer, and a change whose save had failed was lost.
- What answers an action of the user is shown where the user is, not where the first such action was built. Evidence:
  `WindowModel.refusal` was drawn in the column of a workspace, and a drop on the map was refused without a word.
- What the user asks for ends as done or as refused with a reason (`DeskAction.Outcome`), never as nil: who shows it can't tell nil from done. Evidence: "Go to"
  did nothing while MarSpace was off, and said nothing.
- What is said to be fine is counted where it was made (`SettingsStore.Compiled`), not in the lists of the settings: those have what does nothing yet. Evidence:
  "All 17 shortcuts work" while MarSpace was off.
- A picture of what is going to happen takes the steps of the session from the session (`settleWindows()`), and `tryOut` is the only place
  that changes a global for it.
- `ui/desk`, `ui/map`, `ui/search` and `ui/design` know nothing of `ui/window`. What two of them need goes below both: the names of settings,
  rules and places are in `settings/`, a view in `ui/design`. A rule that is written down is checked against the code first. Evidence: this one
  wasn't true of the search when it was added.
- Fonts, corners, colors, lines (`Line`), shadows (`Elevation`) and how pale something is (`Pale`) come from `ui/design/Ink.swift`, all times from `Motion.swift`. One that is missing
  there is added there, with a name; a factor with its reason. How large something is, where it stands and how far it moves belongs to its view. A view that has to be as large as another one asks that one (`SearchView.greatestHeight`).
- Who renames or removes a place of the window searches the documents and comments for its old name, `docs/aerospace-*.adoc` too. Evidence: six commands named pages that
  were gone.
- A menu whose label is all hidden from VoiceOver isn't there for it, with or without an `accessibilityLabel` on the menu: a symbol that stands alone
  has the name. Evidence: "Add Shortcut" beside an open column, when it was a menu (`WindowPagesTest.testAFreeKeyGetsAShortcut`).
- What waits for keys ends when the window loses the keyboard (`loseTheKeyboard`): the keys may have opened something of macOS, and nobody tells the window that
  they were let go. Evidence: a recording kept MarSpace's shortcuts off while the user was in another app.
- A page that shows a part of what there is says which part, and never comes to an empty one by itself. Evidence: after fn Space the keyboard showed the keys
  without a modifier, and the owner took all shortcuts for deleted.
- A view that takes the mouse is tried in a window that isn't in front (`WindowMouse` does): a scroll view refuses the first click there unless
  the window has `allowsWindowActivationEvents`. Evidence: `WindowPagesTest`.
