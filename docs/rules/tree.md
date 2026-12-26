---
paths:
  - "Sources/AppBundle/tree/**"
  - "Sources/AppBundle/command/impl/**"
---

# The tree of the windows

- `bind(to:…)` counts as a use of the node and of everything that it's in. What MarSpace moves by itself, without the user, keeps its place in the order of use:
  `replace(with:)`, `takeChildren(of:)`, `takeWindows(of:)`, never a loop over `bind`. Evidence: the last window of a flattened column became the one used last, and the next
  window split it (`DwindleTest.testTheNextWindowSplitsTheFocusedOneAfterTheRootIsFlattened`).
- What an app is asked for hasn't happened: the model follows what the app has done, not the request. Evidence: `close` forgot the window at once, and one whose app asked
  "save the changes?" came back as a new window, without its tile and its pin (`CloseCommandTest.testAWindowWhoseAppAsksBackKeepsItsPlace`). Still open:
  `macos-native-fullscreen` and `macos-native-minimize` put the window into the container of the state that they ask for.
