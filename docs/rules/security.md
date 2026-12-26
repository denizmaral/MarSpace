---
paths:
  - "Sources/AppBundle/server.swift"
  - "Sources/AppBundle/util/accessibility.swift"
  - "Sources/AppBundle/command/**"
  - "Sources/Common/util/**"
  - "Sources/Cli/**"
---

# What others can do to MarSpace

- What another app answers (the accessibility API) is checked where it's read, and is no value if it isn't what was asked for: never `check`, `die`, a range or an `Int(_:)` of it. Evidence:
  every app could end MarSpace with a size that is a string (`BatchedAxReadTest.testAFrameOfAnotherTypeIsNoFrame`).
- Every user of the Mac can make a file in `/tmp`, before MarSpace does. Files are in a folder of the user, and what has to be in `/tmp` (the socket, which other clients know) is
  asked for its owner. Evidence: `ClientServerTest.testTheClientSendsNothingToTheServerOfAnotherUser`, `ReportTest`.
- What runs while MarSpace ends because of an error has no error that ends it again: the windows aren't back on the screen yet. Evidence: `ReportTest.testOneThatCantBeWrittenEndsNothing`.
- The title of a window is written by any app, and by any web page. It goes to a terminal only with its control characters made visible, and never into a command line. Evidence: `ControlCharactersTest`.
