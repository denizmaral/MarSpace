---
paths:
  - "Sources/AppBundle/**"
---

# Performance

- A new code path that asks other apps (the accessibility API) logs its calls and its duration, and an error above a named
  threshold whose comment says where the number comes from. Outside of a refresh session, a `SessionAxCost` of its own gives the
  line of the perf log. Evidence: `sidewaysSwipeUse(at:)`, `Window.slowFitting`.
