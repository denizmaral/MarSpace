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
- A picture of what is going to happen takes the steps of the session from the session (`settleWindows()`), and `tryOut` is the only place
  that changes a global for it.
- `ui/desk`, `ui/map`, `ui/search` and `ui/design` know nothing of `ui/window`. Names of settings are in `settings/`.
- Fonts, corners and colors come from `ui/design/Ink.swift`. A size that is missing there is added there, with a name.
- A view that takes the mouse is tried in a window that isn't in front (`WindowMouse` does): a scroll view refuses the first click there unless
  the window has `allowsWindowActivationEvents`. Evidence: `WindowPagesTest`.
