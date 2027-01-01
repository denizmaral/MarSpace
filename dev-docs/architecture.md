# Architecture

## Targets (`Package.swift`)

- `Sources/AppBundle`: the server, `MarSpace.app`. Nearly all the code, as an SPM library
- `Sources/AeroSpaceApp`: the tiny entry point that `xcode/AeroSpace.xcodeproj` wraps into the app bundle (SPM can't
  build app bundles). The Xcode project is generated from `xcode/project.yml`
- `Sources/Cli`: the `marspace` CLI client, built with SPM only
- `Sources/Common`: shared by the client and the server, mostly the parsing of command arguments
- `Sources/Mcp`: the MCP server for AI agents, `marspace mcp`
- `Sources/PrivateApi`: the one private call, `_AXUIElementGetWindow`
- `Sources/AppUpdate`: what the app and the release tool know about releases: where they are, versions, which code may
  replace which ([auto-update.md](./auto-update.md))
- `Sources/ReleaseTool`: builds and publishes the releases
- `Sources/AppBundleTests`, `Sources/McpTests`, `Sources/ReleaseToolTests` (also `AppUpdate`): the tests
- `Sources/McpTestHost`: serves `Mcp` over HTTP for the official conformance suite. Only `test-mcp.sh` starts it

## Client and server

`marspace` is the client, `MarSpace.app` the server. They talk over a Unix socket (see
[socket-protocol.adoc](./socket-protocol.adoc)). For every CLI command:

1. The client parses the arguments, reports errors, and prints `--help` itself
1. The arguments are sent to the server, which parses them again and runs the command
1. The server returns stdout, stderr and the exit code, and the client ends with them

## AI agents

`marspace mcp` is an MCP server over stdio ([rules](../docs/rules/mcp.md)). The program of an agent starts it, and it asks the app through the same socket as every command.

- `Common/agents/AgentUse.swift` decides about each command, in a `switch` without a default: is it for looking, arranging, closing …, or never for agents, and why. `AgentAccess` is
  what the user allows
- `AgentCall` (`Common`) derives from the declared arguments what an agent can write into a command. An `ArgRole` keeps an argument from agents (`alias`), or says how the output is made
  for them (`output`). Texts come from the pages in `docs/`, with a line `:foragents:` for what only agents need
- `Mcp` makes the tools and resources from it. It has no list of commands
- `AgentGate` (`AppBundle/agents`) decides about every request of an agent, in the app: the command against the setting, the arguments, and that the workspaces in them exist. It trusts
  nothing that the client did. The request has a field of its own ([socket-protocol.adoc](./socket-protocol.adoc)), so an app that doesn't know agents runs nothing

## Settings

`Sources/AppBundle/settings`. The settings are a typed, `Codable` model (`Settings`, with `Action` for everything a
shortcut, a window rule or an automation does; `.custom` is the escape hatch for any command line).

- `SettingsRepository` writes `Settings.marspace` atomically in `~/Library/Application Support/MarSpace` (`AppFolder.applicationSupport`).
  It's a checksummed binary property list with a backup (`Settings.backup.marspace`). A file that can't be read is never overwritten
- `SettingsCompiler`: settings → the runtime `Config`. Typed actions build their commands directly, only custom command
  lines are parsed. Invalid parts are reported as problems and left out
- `SettingsDefaults`: the settings of the first launch, written in Swift (there is no config file, and no TOML)
- `SettingsStore`: the one owner. It saves and applies every edit shortly after the last one. The window that edits them is in
  `Sources/AppBundle/ui/window`, see [window-architecture.md](./window-architecture.md)

## Commands

- `CmdKind` (`Common/cmdArgs/cmdArgsManifest.swift`) lists all commands. They run in `AppBundle/command/impl/`
- The arguments of a command declare themselves in `Common/cmdArgs/impl/`, and the parser goes by the declarations alone:
  - an `Argument` has a name (`ArgName`) and is a `flag`, a `flagOrNo` (`--visible [no]`), an `option` with a value, or a
    `position` with one or more kinds of value. `Dashes` says whether such a value is written behind `--`
  - an `ArgValue` reads the words and says what can be written. Words have one list for both: `word` takes them from an enum,
    `oneOf` puts them before another value (`focused`, `all` or a `<monitor-id>`)
  - what the arguments need of each other are `ArgRule`s, not code: `atLeastOne`, `atMostOne`, `needs`, `excludes`, `single`, and
    `alone`: nothing else goes with it, also no argument that comes later
  - what remains, e.g. an alias that is spelled out, is the function that the command gives its `SubCommandParser`. A former name of a
    command that does without one of the rules names it there
  - `parseSpecificCmdArgs` reads all commands by these declarations, checks the rules and writes the texts of the refusals
  - `ParsedArgumentsRecordingTest` compares the answers to several thousand command lines with
    `test-fixtures/parsed-arguments.txt`
- Checklist for a new command:
  - its documentation in `docs/marspace-<command>.adoc` (the CLI help is generated from it: run `generate.sh`)
  - do `--window-id` and `--workspace` make sense for it?
  - what its arguments need of each other as `rules`, not as code behind the parser
  - what it is for agents (`CmdKind.agentUse`), and the `ArgRole` of a flag that isn't for them
  - values for its new flags and positions in `ParsedArgumentsRecordingTest`. The next run fails once and records the new command lines
    with their answers: check them, the lines that are there must not change
  - an `Action` case, if it should be pickable in the window, else its reason in `ActionKindTest`

## Tree, layout, focus

- `tree/`: workspaces, containers and windows. See the [guide](../docs/guide.md) for the model
- `layout/`: turns the tree into frames. `refresh.swift` has the sessions that keep the model in sync with macOS
- `mouse/`: focus follows mouse, and moving and resizing with the mouse

Still open: when an app quits, macOS brings the next one to the front, before or after MarSpace finds the last window of the workspace gone. Before, the user
stays on the empty workspace (`FocusOnEmptyWorkspaceTest`). After (recorded: 0.3 s later), `updateFocusCache` takes it for a choice of the user and goes to the
workspace of that app.

### Window placements across restarts

`WindowPlacementStore` keeps `<app id>.window-placement.bin` in the settings folder. `AppFolder.file` gives the release and
the debug app separate files because they can run side by side. macOS can empty Caches while MarSpace runs. The windows
alone can't tell us the tiling tree or where to put a window we haven't seen yet.

`WindowPlacementFile` maps the file at startup. Only if it's missing does it read `~/Library/Caches/<app id>/window-placement.bin`.
0.0.9 was the last release to write there. Only an update without a restart of the Mac needs this fallback because the
snapshot must be from this boot. The first successful atomic write removes the old copy.

At the end of a refresh session, if there's a placement to keep, one `access(path, F_OK)` checks for a missing file.
Only `ENOENT` calls for a rewrite when placements, trees and workspace layouts match the last successful write. A notice
records when MarSpace replaces a file it had read or written in Application Support, even if the layout changed too.
While no windows are visible, MarSpace can recover the last saved layout or, before the first save, the snapshot it mapped
at startup.

After a failure the store skips collection and writing for one `RefreshScope.fullSweepInterval` so a drag can't retry
on every move. The next session takes the latest placements. The log records the first failure and the first successful
write afterwards.

### Measured: the writes of a workspace switch

macOS reports every move and resize of a window, the ones of MarSpace too. Until `Window.followReport(_:at:)`, each report was taken for a move by somebody else: the
frame was forgotten, and a session sent it again.

**Before**, from streams of the perf log (`log stream --level debug`, category `perf`) of the installed app on the owner's Mac. The streams were made for other changes, and
are in no repository. Installed builds don't keep these lines: `log show` finds none.

| Date | Build | Switches | Writes of the switches | Writes of the sessions after them |
|---|---|---|---|---|
| 2026-11-27 | `18b09222` or `1d003647` (replaced in that minute) | 1 | 0 | 0 |
| 2026-11-27 | `1d003647` | 2 | 84 | 30 |
| 2026-11-27 | `367fbe44` | 3 | 7 | 5 |
| 2026-11-27 | `2e8a2c31` | 6 | 58 | 52 |
| 2026-11-28 | `0fb65aa6`, `22072240`, `ef577560`, `18694687`, `a24707fa`, `2aa73c42`, `46f9502e`, two each | 14 | 168 | 168 |
| 2026-12-15 | `e2bcc21e` (0.0.6) | 6 | 54 | 63 |
| All | | 32 | 371 | 318 |

- **How it was counted:** a switch is a line `session=light … workspace X`. The sessions after it are the lines `session=heavy` from 0.6 s before to 1 s after the line of the
  switch, each counted once. A line is written when the last job of its session is done, so the two can be in either order. The sum of `axWrites`: a whole frame is 3, a place 1.
- **Why the sessions ran:** 224 of the 318 writes are in sessions with the name of a report (`AXMoved`, `AXResized`), 94 in sessions of an activation, which send the
  frames again on purpose. A session has the name of one of its events, so the two aren't sharply apart.
- **The best comparison** is 2026-11-28: always the same two workspaces, 12 writes for the switch and 12 for the session after it, 14 times.

**After**: only with simulated windows (`FrameReportTest`), which report exactly the frame that they got. A switch between two workspaces with five windows sends 5 frames and asks
for no session. Before, it was 10 frames and a session.

**Still open: the running app.** That macOS reports an own frame where it was put, within a point, isn't shown yet, and neither is what is saved. On a build with
`Window.followReport(_:at:)`:

1. Two workspaces with tiles, one of them shown. Write down their windows, the build (`marspace --version`) and the load (`uptime`). Nobody uses the Mac meanwhile.
2. `log stream --level debug --style compact --predicate 'subsystem == "com.denizmaral.MarSpace" && (category == "perf" || category == "layout")' > switches.log`
3. 32 switches: 16 times `marspace workspace X`, 2 s, `marspace workspace Y`, 2 s. Stop the stream 3 s later.
4. Count as above, beside the old numbers: the writes of the switches, and the writes and the number of the sessions after them, apart for reports and activations.
   Expected: no session with the name of a report, so no writes of one.
5. Count the lines of the category `layout` for each window: `ownFrame`, `putOff`, `somebodyElse`. Every `somebodyElse` is a frame that macOS put elsewhere, or an app that
   moved its window. The likely ones are the windows in a corner of the screen.
6. The lines `session=frame report`: their number, and their reads and `ms`, which are the price.
