---
paths:
  - "Sources/AppBundle/server.swift"
  - "Sources/AppBundle/util/accessibility.swift"
  - "Sources/AppBundle/command/**"
  - "Sources/AppBundle/settings/SettingsRepository.swift"
  - "Sources/Common/util/**"
  - "Sources/Common/model/**"
  - "Sources/AppBundle/agents/**"
  - "Sources/Mcp/**"
  - "Sources/Cli/**"
---

# What others can do to MarSpace

- What another app answers (the accessibility API) is checked where it's read, and is no value if it isn't what was asked for: never `check`, `die`, a range or an `Int(_:)` of it. Evidence:
  every app could end MarSpace with a size that is a string (`BatchedAxReadTest.testAFrameOfAnotherTypeIsNoFrame`).
- Every user of the Mac can make a file in `/tmp`, before MarSpace does. Files are in a folder of the user, and what has to be in `/tmp` (the socket, which other clients know) is
  asked for its owner. Evidence: `ClientServerTest.testTheClientDoesntConnectToTheServerOfAnotherUser`, `testTheClientAsksWhoIsAtTheOtherEnd`, `ReportTest`.
- The release and debug apps share Application Support. Name a file that belongs to one app with `AppFolder.file` (`WindowPlacementStoreTest.testDebugAndReleaseKeepTheirOwnPlacements`).
- The system log isn't only the user's. The ids of windows and the names of apps, workspaces and commands may be there. The title of a window and the arguments of a command may not: a
  session is named by `SessionName`, never by its event. Evidence: `SessionQueueTest.testTheSessionThatFollowsACommandHasOnlyItsNameInTheLog`, where a second place that made such a name by itself was missed.
- The report of an error (`bugPrompt`) asks to be posted as a public issue, and the message with which the process ends (`fatalError`) is in the system log too, the Swift runtime writes it
  there: what may not be in the log may not be in them. Evidence: `TerminationTest.testAnErrorIsToldWithoutTheArgumentsOfTheCommandThatRan`.
- A checksum finds damage, not a forger. A program of the same user can write every file of MarSpace, the settings too: that's accepted (`dev-docs/settings-architecture.md`, "Who can
  change the file"), so what is read from them is checked like any input, and nothing trusts that MarSpace wrote it.
- A look that failed isn't one that found nothing: "couldn't find out" is a refusal, with its reason. Evidence: `try?` made "no file" of the owner of the socket, and the client went on
  to connect, also to a file that another user made a moment later (`ClientServerTest.testTheClientDoesntConnectWhereNoFileIs`).
- A protection is there before what it protects can be reached, not a moment later, and without it nothing is reachable. Evidence: the socket got its permissions when it already listened at its
  path (`ClientServerTest.testOnlyTheUserMayConnectFromTheBeginning`).
- What runs while MarSpace ends because of an error has no error that ends it again: the windows aren't back on the screen yet. Evidence: `ReportTest.testOneThatCantBeWrittenEndsNothing`.
- The title of a window is written by any app, and by any web page. It goes to a terminal only with its control characters made visible, never into a command line, and into an output of lines
  only without line breaks. Evidence: `ControlCharactersTest`, `FormatTest.testAValueIsOnOneLine`.
