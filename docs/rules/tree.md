---
paths:
  - "Sources/AppBundle/tree/**"
  - "Sources/AppBundle/command/impl/**"
---

# The tree of the windows

- `bind(to:…)` counts as a use of the node and of everything that it's in. What MarSpace moves by itself, without the user, keeps its place in the order of use:
  `replace(with:)`, `takeChildren(of:)`, `takeWindows(of:)`, never a loop over `bind`. Evidence: the last window of a flattened column became the one used last, and the next
  window split it (`DwindleTest.testTheNextWindowSplitsTheFocusedOneAfterTheRootIsFlattened`).
