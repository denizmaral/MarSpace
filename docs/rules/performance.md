---
paths:
  - "Sources/AppBundle/**"
---

# Performance

- A new code path that asks other apps (the accessibility API) logs its calls and its duration, and an error above a named
  threshold whose comment says where the number comes from. Outside of a refresh session, a `SessionAxCost` of its own gives the
  line of the perf log. Evidence: `sidewaysSwipeUse(at:)`, `Window.slowFitting`.
- macOS notifies what MarSpace does itself too. Who follows a notification asks first whose act it was, by what is there now and not by the time that
  passed, or every act is done twice. Evidence: `Window.wasMovedBySomebodyElse(to:)`, every frame was written twice.
- On a Mac that is busy with other work, elapsed time measures that work. Compare two builds side by side, count what the load doesn't change
  (instructions with `proc_pid_rusage`, accessibility calls), and say the load beside the numbers. A threshold is for our own work, so that a
  line in the log is an error of MarSpace. Memory is a course, not one value: Core Animation gives buffers back seconds after a window
  opened. Evidence: `FrameTimes.overworked`, "Measured" in `dev-docs/window-architecture.md`.
- A limit for what the user does (a key, a click) is compared with all that it costs, not with one call: SwiftUI can read a computed property
  several times for one change. Count the calls in the real view. Evidence: `SearchModelTest.testAKeySearchesOnce`.
