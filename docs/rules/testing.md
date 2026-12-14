---
paths:
  - "Sources/AppBundleTests/**"
---

# Tests

- A test drives the production function that makes the decision, to its end. A helper that rebuilds a step of it (e.g. what a
  verdict does to the events) stays green when that step breaks: move the step into a function that both the production code and
  the test call, and leave only the system call outside. Evidence: `ColumnScrollGestureTest.eventsThatTheAppGets` drives
  `TrackpadColumnScrolling.Outcome.deliver(_:)`; it was rebuilt in the test twice, and two bugs were in the part that wasn't
  tested.
- An expectation has no special case in a loop: the case gets a test of its own.
