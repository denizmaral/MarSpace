# Architecture of the window and the panel

Status: proposed (2026-12-23), after three reviews of the architect. The look and the behavior are those of the
prototype (`prototypes/new-window` on the branch `wip/new-window`), which the owner approved. This document says who owns
what when MarSpace itself gets it, and in which order it comes.

## What changes for the user

- The settings window becomes a map of the workspaces with their real windows, which one zooms into. The settings are
  places beside it: Shortcuts, Rules, Look, Behavior.
- The panel of the menu bar item shows the same map, small.
- The menu bar item has ten styles: Deck, Map and Dial are new, six that said what another one says are gone.

The settings, their file format, the window engine and the CLI stay as they are. The undo of the settings gets one fix.

## Ownership

```
 tree, monitors, focus ──▶ DeskPicture.take() ──▶ Desk ──┬─▶ map in the window (Stage.window)
 (in a session, model settled)  (a value)        (one)   ├─▶ map in the panel (Stage.panel)
                                                         └─▶ MenuBarState ──▶ menu bar item (every style)
 a drop, a click, a key on a stage ──▶ DeskAction ──▶ Command ──▶ light session

 Settings (fields, limits) ──▶ compiler ──▶ Config
        └──▶ SettingItem (the catalog) ──┬─▶ the controls of the places
                                         ├─▶ ⌘K
                                         └─▶ the test that every setting has a control
```

| Knowledge | Owner | Not |
|---|---|---|
| Which windows a workspace shows | `Workspace.windowsOfThePanel`, as today | a second rule in the picture |
| Where every window is, now | the layout, tried in `tryOut` | a second layout in the UI |
| The workspaces as the UI knows them | `Desk.picture` (`@MainActor @Observable`), one for all stages and for the menu bar item | `WorkspaceViewModel`, which goes; the views |
| Which monitor is meant | `MonitorPosition` in `model/MonitorInfo.swift` | names, sizes, comparisons of rects by hand |
| What a gesture does to the windows | the command that does it. `DeskAction` only says which one | closures in the views, a second path beside `Shell` |
| Whether MarSpace is enabled, whether it has the permission | `EngineState`, a type of the engine | `TrayMenuModel` |
| A setting, its limits | `Settings`, next to the field | the compiler, the catalog, the controls |
| Which settings exist for the user, their names, their place | `SettingItem`, one enum in `ui/window` | the pages, the search |
| A failed save or load of the settings | `SettingsStore` | a popup alone |
| Whether all is fine | `Health`, computed, never stored | `settingsHaveProblems`, which goes |
| Where the user is in the window (place, open workspace, search) | `WindowModel`, lives as long as the window | `@AppStorage` in views, except the last place |
| Colors, type, corners, motions | `ui/design` | numbers in the views |

### The picture

`DeskPicture` is a value with two parts.

**The workspaces**, always there, taken in every session that changes the model: the monitors (`MonitorPosition`, name, frame),
and for each workspace its name, monitor, layout, whether it is shown, focused and empty, and its windows (id, app, fullscreen of
macOS, fullscreen of MarSpace) in the order of `windowsOfThePanel`, the order of the layout: the app icons of the item must not trade
places at every change of the focus. The order in which the windows had the focus is a fact of its own next to them, `recency`. It
replaces `WorkspaceViewModel` and `WindowSummary`. The
windows are those of `Workspace.windowsOfThePanel`, no others: also the ones on a macOS Space that isn't shown, not the ones
of a hidden app (their container is in the workspace, but the user hid them), not the tabs in the background.

**The places**, `places: [OpaqueWindowId: CGRect]?`, in parts of the screen. nil: nobody asked for them. Only the maps and
the style Map do: `Desk.watch(pixels:)` returns a token that a stage holds while it is open, and the menu bar item while its
style is Map. The first token takes a picture at once. Without a token they cost no time and no memory.

- They come from the layout: `Workspace.framesOfTheLayout()`, one function under `tileSizesWhileHidden()` and
  `tilesOnTheScreen()`, which share its code today by copying it. Draft PR #44 has it, tested, and `floatingFrameWhenShown`
  for the floating windows of hidden workspaces. Its look (`WorkspaceMiniature`) isn't taken.
- The layout leaves out two kinds of windows that the picture has, and the try changes that for its duration:
  - A window on a hidden Space isn't inhabited, so it gets no tile (the empty panel that `47c17429` fixed; PR #44 is older
    than that). In the try, `.onHiddenSpace` counts as `.alive`, and then the containers of the workspace are normalized: each has a
    life status of its own from the last normalization, and the layout skips a container whose windows were all hidden. The life
    status of a window becomes a part of `Window.PlaceState`, which `tryOut` puts back, like the one of a container
    (`ShapeState`). The picture and the preview of a drop use the same function for this, so that they agree.
  - The window that the mouse drags or resizes keeps its frame. `WindowDrop.tiles(of:)` clears
    `currentlyManipulatedWithMouseWindowId` for its try. That moves into `tryOut` itself, so that every try has it.
- A window in macOS fullscreen fills the screen. A column beyond the edge of a scrolling workspace is at its place on the
  strip, the hidden children of an accordion are behind the shown one.
- A floating window that no session has seen on the screen yet has no place. The stage shows it in the list of the
  workspace, not on the map.
- No app is asked: no accessibility calls. The titles are apart, see below.
- The places are rounded to the pixels of the largest stage that is open. An equal picture isn't published (`@Observable`
  tells about equal values too).
- Budget: 2 ms for the places of all workspaces, logged like the pictures of PR #44 (1.5 ms for 31 workspaces there), an
  error above it.

**When it is taken.** After the normalization and before `layoutWorkspaces()`, in the light and in the heavy session: the
layout asks the app of every floating window for its frame, and the menu bar item must not wait for that. Today the heavy
session publishes before it knows the native states (`updateTrayText()` before `normalizeLayoutReason`): a window that was just
minimized stays in the panel until the next session. The model steps of the heavy session (`normalizeLayoutReason`,
`applyFloatingLayouts`, the normalization, publishing) become one function, `settleModel`, which the session and the test both
call (`NormalizeLayoutReasonTest` drives the first step with test windows already). Reading the native states asks the apps
too, within their deadline: the item waits for it in a heavy session only. A switch of the workspace is a light session: between
its command and the publishing nothing is asked (it asks for the focused window of macOS before the command, as today).

One thing needs the finished layout: the frames of floating windows, which it reads. While a token is held, the picture is
taken once more after it. If no floating window moved, it is equal and nothing happens.

**While MarSpace is disabled** no session runs. The stages keep the last picture, dimmed, and say that MarSpace is off, with
the switch that turns it on. Nothing on them can be dragged.

### The menu bar item

`MenuBarState` holds the picture, in place of `workspaces`, `trayText` and `trayItems`: the texts are derived from the picture
(the brackets from the fullscreen of MarSpace) and the binding mode. It keeps only the parts that its style draws:
`MenuBarStyle.parts` says which of `places` (Map) and `recency` (Deck and Map: which window is in front) they are, and the token of the
item asks for the same. So a change of the focus within a workspace, or a window that moves while a map is open, leaves the state of
the other styles equal, and nothing is drawn, as today. `looksAnimatedTheSame` compares what it compares today (names, focus, shown, empty, count buckets,
monitor), and not the places and the recency: they redraw the item without a transition, like a new app icon today. `==` still
decides whether it is drawn at all. `TrayMenuModel` keeps only what is about the item: its style, its preview, its favorites.

### The titles

The title of a window is asked from its app, so it is never part of drawing. When a stage or the search opens, `Desk` asks for
the titles of the windows in the picture, and later for those of the windows that join it. The menu bar item needs none, so its
token asks for none.

`getAxTitle` goes through `MacApp.answer` for every caller that can be canceled: `list-windows` and `Desk`. A hung app costs
1.5 s for each of its windows there today. The window rules ask with `.nonCancellable`, which has no deadline by design (a rule
can't be decided without the title); they stay as they are.

Each title is a request of its own, one after the other per app, and the first one without an answer ends it for that app: the
deadline is about one question, like for the sessions, and an app with many windows isn't taken for a hung one. That is one function over
`AppAnswers` and a closure that asks for one title, which `MacApp` and the test both call. The line in `MacApp` that calls it can't be
tested without an app: it is checked live with a hung one (Chess, stopped with `kill -STOP`; after `kill -9` the status is fine again). They run in a
`SessionAxCost` of their own, which has the line in the perf log. An error is logged when the titles of one app together take longer
than `MacApp.answerDeadline`: as long as a session waits for one app at most (`docs/rules/performance.md`).

### The actions

`DeskAction`: go to a workspace, go to a window, move a window to a workspace, move a workspace to a monitor, change the
layout of a workspace. It has the ids of what it is about and one function that returns the typed `Command`, built from its
args, not from a string (like `Action.command`). It runs through `Shell.cmd` in a light session: the reset of the closed
windows cache, the dialogs that go along and the refresh come from there. Its answer is the `CmdResult`: a drop that is refused
shows the message of the command (`moveWindowFromPanel` drops it today).

- **A drop teaches no window rule.** Only a shortcut does, as today (`assignAppWorkspace(of:_:)`). Dragging one window on a map
  is about this window.
- **Monitors.** `MonitorPosition` is the top left corner of the screen, by which `positionToMonitor` identifies it: it tells two
  equal displays apart, names and sizes don't (`MonitorId` is something else: the filter of `--monitor`). It is resolved again at
  the drop: if there is no such screen anymore, the drop does nothing.
- **Preview.** Where a dragged window would land is shown by trying the real move (`tryOut`, like `WindowDrop.tiles(of:)`). For
  that, `moveWindowToWorkspace` is split in two. The tree change includes the dialogs that go along (`takeAlong`), as in
  `WindowDrop.apply`. The rule, the focus and the messages stay outside. The try goes on like the session: the floating layout
  of the two workspaces (`applyFloatingLayout()`, the body of the loop of `applyFloatingLayouts()`), then the normalization. On
  a floating workspace the window is shown where it will float. What the floating layout changes and `tryOut` doesn't capture yet
  is captured: `isFloatedByWorkspaceLayout`, `tiledOnFloatingWorkspace`, `floatingFrameToApply`, `floatingFrameOfWorkspaceLayout`, the step
  of the cascade.
- Moving a workspace to a monitor is a move of now, like the command. A workspace that the settings assign to a monitor can't be
  moved, and the card says so. Remembering the monitor over docking and restarts is a feature of its own, which comes after
  this.
- A move of a window has no undo: dragging it back is one. ⌘Z stays with the settings, as today.

While a window is dragged, the picture under it still follows the sessions. The stage holds the dragged window apart by its id:
if the window is gone when it is dropped, the drop does nothing.

### The undo of the settings

Undo restores a whole `Settings` value today, also what a shortcut changed meanwhile: change a gap, move Mail with ⌃⌥⇧M, press
⌘Z, and the rule for Mail is gone too. A window that stays open as a map makes this likely.

`SettingsStore` keeps the assignments that came from shortcuts, in the order they came. A step of undo knows how many there were
when it was registered, and restoring it applies the later ones again (`Settings.assign(_:toWorkspace:)`). So a step reverts what
its edit changed, and the rules that the user made outside the window stay, for redo too. An assignment remembers the id of the rule
that it made, and gives it to the rule when it is applied again: an open editor keeps its rule (`settings-architecture.md`, stable
identity). `load` forgets the assignments together with the steps.

### The settings catalog

`SettingItem` has one case per setting that has a control of its own: its title, the words it is found by, its place, and its
control as a typed description:

```swift
enum SettingControl {
    case toggle(WritableKeyPath<Settings, Bool>)
    case number(WritableKeyPath<Settings, Int>, SettingLimits)
    case sides([WritableKeyPath<Settings, Int>], SettingLimits) // One slider while they are equal
    case choice(SettingChoice)                                  // The cases of an enum, with their titles
    case color(WritableKeyPath<Settings, BorderColor>)
    case list(SettingList)                                      // Shortcuts, rules, automation, monitors
    case menuBar(MenuBarSetting)                                // In the user defaults
}
```

The view builds the control from the description and from nothing else: there is no binding beside it, so an item can't show the
control of another setting. The places draw their rows from the items of their place, ⌘K searches them.

- `SettingLimits` are static values of `Settings`, next to the field. The compiler and the item both read them. The width of a
  column has 20 to 100 percent: the range of the slider, the only thing that ever wrote the value. The compiler accepted 10 and
  clamps to 20 now; a saved value isn't changed.
- The six gaps are two items (between the windows, at the edges). They show one slider while their values are equal, and one per
  side when they aren't or when the user opens them. The same for a border color that is none of the presets: a control shows
  what is set, never less.
- The test walks through the encoded `Settings` (`keyPaths(of:)` of `SettingsDecodingTest`), writes through every item, and sees
  which keys change. Each key belongs to exactly one item, or to the short list of keys that aren't the user's (the schema
  version).
- A problem of the compiled settings names its place by the id of the rule or the shortcut, not by a text with an index that two
  files build the same way: the places are merged and renamed here, and a problem has to find its key on the keyboard.

### The keyboard

What each chord does and where it comes from (a shortcut, the shortcuts of the workspaces, a conflict of both) is one table that
the compiler makes and the drawn keyboard reads.

### The status

`Health` is computed from its owners when a view reads it: the permission (`EngineState`), the problems of the settings and a
failed save or load (`SettingsStore`, which keeps it until a save or load works; it is only a popup today), the apps that don't
answer. The bar and the panel show the same. Each owner tells the views when it changes: `EngineState` and `SettingsStore` are observable,
and the apps that don't answer are one set of process ids in `EngineState`. That set is the state: `AppAnswers.isDegraded` reads it and has no
copy. An app comes into it when it misses the deadline, and leaves it when it recovers, or in `MacApp.destroy()`: a hung app mostly
ends by being force-quit, and never recovers.

## Folders

```
Sources/AppBundle/ui/design/   Ink, Motion, type, controls, onPointer
Sources/AppBundle/ui/desk/     DeskPicture, Desk, DeskAction, Health
Sources/AppBundle/ui/map/      Stage, the plan of the map, screens, focus ring, dragged window
Sources/AppBundle/ui/window/   the window, bar, search, places, SettingItem
Sources/AppBundle/ui/panel/    the panel
```

The panel and the window know the map, the map knows the desk, the desk knows the engine and its commands, the catalog knows the
settings. Nothing points back: the engine and the compiler read nothing from `ui`. A session publishes to `Desk`, that is all.

The views read values only, never the tree, and have nothing that can trap (an index, a force unwrap): the UI runs in the process
that manages the windows.

## Lifetime and motion

- The window and its views exist only while it is open, like today. The panel too. `Desk` drops the places with the last token.
- The five motions are in one place, and Reduce Motion makes each of them instant there.
- The pointer over a style of the panel is noticed whichever app is active: `onHover` alone waits for MarSpace to be the
  active app, which macOS may grant seconds later. `onPointer` has a tracking area of its own.
- A click outside closes the panel, also on an empty part of the menu bar, which takes the focus from nobody.

## The styles of the menu bar item

`MenuBarStyle` loses `monospacedText`, `squares`, `matrix`, `heft`, `i3` and `i3Ordered`, and gets `deck`, `map` and `dial`. The
style is saved by its raw value. `MenuBarStyle(saved:)` is the one place where a saved style is read:

| Saved | Read as |
|---|---|
| `monospacedText` | `systemText` |
| `squares` | `workspaceApps` |
| `matrix`, `heft` | `skyline` |
| `i3`, `i3Ordered` | `pills` |
| nothing, or unknown | `systemText`: the text that such a user sees today, in the other font |

## Order

Each part is a pull request of its own from `main`, complete and in use when it is merged: nothing waits as dead code. The branch
`wip/new-window` with the prototype is never merged, and is deleted after the last part. This document goes to `main` with part
1a. Each part changes the documents that it makes wrong: the guide (it names "Settings › General", "Appearance" and the old
styles), `CLAUDE.md`, `settings-architecture.md`.

Precondition: PR #47 is on `main`, with the test monitors that part 1a needs.

1. **The ground.** What is wrong today and the new UI would inherit.
   - *1a, the engine.* One function moves a workspace to a monitor, for `move-workspace-to-monitor` and `summon-workspace`: a
     workspace that isn't shown doesn't change what its old monitor shows. `MonitorPosition`. `settleModel`. `EngineState` leaves
     `TrayMenuModel`. The titles of `list-windows` go through the deadline. The registration of a new window isn't interrupted
     halfway: today a session that is canceled while a debug recording asks the app leaves a window that is registered, but whose window
     rules never run. What follows the registration (recording, closed windows cache, window rules, dwindle split, going to a dialog)
     moves from `MacWindow.getOrRegister` into one function on `Window`. The recording comes last in it: when it is interrupted, that is
     logged with the id of the window. Its list of the matching rules is made before the rules run, which may move the window.
   - *1b, the settings.* The undo, the limits next to their fields.
2. **The styles.** Six go, three come. It brings `DeskPicture` and `Desk`, which replace `WorkspaceViewModel` for all styles and
   for today's panel, and the places with their first user, the style Map.
3. **The window.** Design system, map, bar, zoom, search, all places. First, what the old files own and the new ones need moves
   out of them: `AppIconCache`, `KeyLabels`, `AppCatalog`, `ActionKind`, the titles of the actions, the rules of recording a
   shortcut, `MarSpaceAppDelegate`. The old settings window is deleted in the same pull request. Built on one `wip` branch in
   steps that can be looked at: map, then one place after the other. The owner sees pictures of each and tries the whole before
   it is merged.
4. **The panel.** The same map. The old panel is deleted in the same pull request.

## How it is checked

Each test fails without its change.

| Part | Test | Shows |
|---|---|---|
| 1a | `MoveWorkspaceToMonitorCommandTest`, `SummonWorkspaceCommandTest` | a hidden workspace changes its monitor, the old monitor shows what it showed |
| 1a | `MonitorTest` | two equal monitors have two positions; the position of a screen that is gone resolves to nothing |
| 1a | `SettleModelTest` | a window that was just minimized isn't published on its workspace, in the same session |
| 1a | `WindowTitlesTest` | the titles of an app end at the first one that misses the deadline, the next windows aren't asked, and other apps are |
| 1a | `OnWindowDetectedTest` | the function that follows a registration runs the window rules when the recording throws `CancellationError` |
| 1b | `SettingsStoreTest` | edit, assign, undo: the rule stays. Also with redo, and with a rule that was deleted in between. The rule keeps its id; after `load` no assignment comes back |
| 1b | `SettingsTest` | a value beyond its limits compiles to the limit |
| 2 | `DeskPictureTest` | the windows are exactly those of `windowsOfThePanel`; the places are those of the layout for tiling, scrolling, accordion, floating and hidden workspaces; a tree with nested containers whose windows are all on a hidden Space has the same places as when they are alive; the window that is resized has its place; taking a picture changes nothing; no token, no places |
| 2 | `MenuBarStyleTest` | each of the six saved strings, an unknown one and none are read as in the table above, one argument each |
| 2 | `MenuBarItemTest` | a change of the focus within a workspace leaves the state of “Workspace and apps” equal, and its icons where they are; a moved window changes the state of Map only, without a transition; the text has its brackets for a window in the fullscreen of MarSpace |
| 3 | `DeskActionTest` | each action does what its command does, and resets the closed windows cache; nothing if its window or monitor is gone; the right one of two equal monitors; refused while MarSpace is disabled |
| 3 | `DeskPreviewTest` | the place shown while dragging is the place where the window lands: with a dialog, on a floating and on a scrolling workspace, on one with nested containers. It changes nothing, also not a window that the user tiled on a floating workspace (`testPreviewsChangeNothing`) |
| 3 | `DeskTitlesTest` | a window that joins the picture gets its title; a token of the menu bar item asks for none |
| 3 | `SettingItemTest` | every key has one item, writing through an item changes the keys of that item only |
| 3 | `ShortcutTableTest`, `SettingsTest` | what a chord does, a conflict; a problem is found by its id after the list was sorted |
| 3 | `HealthTest` | each owner alone makes it not fine, and the views are told (`withObservationTracking`); a save that works again makes it fine, and so does an app that quits while it doesn't answer |

- The characterization test of the user's settings stays unchanged: the new window changes no setting by being there.
- Measured and compared with today's window, in the perf log: time until the window is there, memory while it is open and
  after it is closed, frame times of the zoom, time of the picture. For part 2, how long the menu bar item takes to follow a
  switch of the workspace, before and after.
- By hand, on the owner's Mac: what the tests can't see (hovering, dragging, clicks in the menu bar), before a build is
  installed.
