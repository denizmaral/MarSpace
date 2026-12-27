# Architecture of the window and the panel

Status: approved by the architect (2026-12-23). All parts are done, the panel (part 4) since 2026-12-24. The look and the behavior of the window are those of the
prototype (`prototypes/new-window` on the branch `wip/new-window`), which the owner approved. This document says who owns
what, and in which order it came.

## What changes for the user

- The settings window becomes a map of the workspaces with their real windows, which one zooms into. The settings are
  places beside it: Shortcuts, Rules, Look, Behavior.
- The panel of the menu bar item shows the same workspaces, all equally large and always in the same place. The owner chose it from three pictures: a small map with the
  shown workspace large, this one, and a list.
- The menu bar item has ten styles: Deck, Map and Dial are new, six that said what another one says are gone.

The settings, their file format, the window engine and the CLI stay as they are. The undo of the settings gets one fix.

## Ownership

```
 tree, monitors, focus ──▶ DeskPicture.now() ───▶ Desk ──┬─▶ map in the window (MapStage.window)
 (in a session, model settled)  (a value)        (one)   ├─▶ map in the panel (MapStage.panel)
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
| The workspaces as the UI knows them | `Desk.picture` (`@MainActor @Observable`), one for all stages and for the menu bar item | the views, the menu bar item |
| Which monitor is meant | `MonitorPosition` in `model/MonitorInfo.swift` | names, sizes, comparisons of rects by hand |
| What a gesture does to the windows | the command that does it, or, for a drop at a place among the tiles, the `WindowDrop` of a drag on the screen. `DeskAction` only says which one | closures in the views, a second path beside `Shell` |
| When a drag rearranges instead of swapping | `WindowDrop` in `mouse/`: on a picture by the place, on the screen once the mouse was held still (`HoldToRearrange`) | `WindowDrag` and `Hand`, which only say where the mouse is |
| Whether MarSpace is enabled, whether it has the permission | `EngineState`, a type of the engine | `TrayMenuModel` |
| A setting, its limits | `Settings`, next to the field | the compiler, the catalog, the controls |
| Which settings exist for the user, their names, their place | `SettingItem` and `WindowPlace`, the catalog in `settings/` | the pages, the search |
| A failed save or load of the settings | `SettingsStore` | a popup alone |
| Whether all is fine | `Health`, computed, never stored | a flag that somebody has to keep up to date |
| Whether the settings in use are on the disk | `SettingsStore` | its timer: a save that failed isn't waiting anymore |
| Why something that was asked for didn't happen | `DeskRequests.refusal`, one for the window and one for the panel. Their views draw it over every place | the place that asked |
| Who gets the keyboard when the windows of MarSpace close | `BorrowedKeyboard`, one for all of them: the window, the panel and the search hand it on to each other | `WindowController`, `PanelWindow`, `SearchPanel`, which only say when they get it and close; `MarSpaceAppDelegate`, which says when an app got it |
| Which workspace a typed key means | `WorkspaceKey` | the window, the panel |
| How large everything on the map is, and where | `MapPlan`, for a `MapStage` | the views, the hand |
| Where the user is in the panel, and when it closes by itself | `PanelModel` | the menu bar item, which only opens it |
| What every change of the windows is followed by in the model | `settleWindows()` in `layout/refresh.swift`. After a command `settleWorkspaces()` comes first: which workspaces there are, and where | the picture of the drop, the tests |
| Which window the mouse holds, over which workspace, and how it lands | `Hand` | the map, which only tells it the steps of the mouse |
| What is under the mouse on a picture, and where a window is on it | `DeskSurface`, from the picture and the plan of the map | the gesture, the views |
| The desk as it is after the drop | `Desk.pictureOfTheDrop` | the map |
| Where the user is in the window (place, open workspace, search) | `WindowModel`, lives as long as the window | `@AppStorage` in views, except the last place |
| Colors, type, corners, motions | `ui/design` | numbers in the views |

### The picture

`DeskPicture` is a value. It has what somebody shows, and grows with the stages of part 3.

**The workspaces**, always there, taken in every session that changes the model: the letter of the binding mode, the monitors in their
order, and for each workspace its name, monitor, whether it is shown, focused and empty, and its windows (id, app, fullscreen of
MarSpace) in the order of `windowsOfThePanel`, the order of the layout: the app icons of the item must not trade
places at every change of the focus. For the stages it has the position and the size of a monitor, and the layout of a workspace. The
windows are those of `Workspace.windowsOfThePanel`, no others: also the ones on a macOS Space that isn't shown, not the ones
of a hidden app (their container is in the workspace, but the user hid them), not the tabs in the background.

**The order**, `frontToBack`: which window covers which, a fact of its own next to the windows, as far as MarSpace knows it. The window
that was used last is in front of all, then come the floating ones, then the tiles.

**The places**, `places: [OpaqueWindowId: CGRect]?`, in parts of the screen. nil: nobody asked for them. Only the maps and
the style Map do: `Desk.watch(_:pixels:)` returns a watch that the menu bar item holds while its style is Map, and the
panel while it shows the styles. The first watch takes a picture at once. Without a watch they cost no time and no memory. `Desk` holds the
watches weakly: a view that is gone can't leave one behind.

The order and the places are there for the focused workspace only: no style shows them of another one, and a picture with
the places of all 31 workspaces took 1.75 ms, one with those of the focused workspace 0.27 ms. The map of the window shows all workspaces, and its watch says so.

- They come from the layout: `Workspace.framesOfTheLayout()`, one function under `tileSizesWhileHidden()`,
  `tilesOnTheScreen()` and `tilesOnTheStrip()`, and `floatingFrameWhenShown` for the floating windows of hidden workspaces. Both are from
  draft PR #44, whose look (`WorkspaceMiniature`) isn't taken.
- The layout leaves out two kinds of windows that the picture has, and the try changes that for its duration:
  - A window on a hidden Space isn't inhabited, so it gets no tile (the empty panel that `47c17429` fixed; PR #44 is older
    than that). In the try, `.onHiddenSpace` counts as `.alive`, and then the containers of the workspace are normalized: each has a
    life status of its own from the last normalization, and the layout skips a container whose windows were all hidden. The life
    status of a window becomes a part of `Window.PlaceState`, which `tryOut` puts back, like the one of a container
    (`ShapeState`). The preview of a drop on the screen (`WindowDrop`) leaves such windows out, like the
    layout that follows the drop. The preview on a map (part 3) takes them as there with the same function, so that it agrees with the map.
  - The window that the mouse drags or resizes keeps its frame. `tryOut` clears
    `currentlyManipulatedWithMouseWindowId` for every try.
- A window in macOS fullscreen fills the screen. A column beyond the edge of a scrolling workspace is at its place on the
  strip, the hidden children of an accordion are behind the shown one.
- A floating window has a place from its registration on, which reads its frame. One whose app didn't answer then has none until a session
  sees it on the screen: the stage shows it in the list of the workspace, not on the map.
- No app is asked: no accessibility calls. The titles are apart, see below.
- The places are rounded to the pixels of the largest stage that is open. An equal picture isn't published:
  `@Observable` compares it with the one before.
- Budget: 2 ms for a picture, logged with its duration and its numbers, an error above it (`Desk.budget`). What a picture takes: see “Measured”.

**When it is taken.** After the normalization and before `layoutWorkspaces()`, in the light and in the heavy session: the
layout asks the app of every floating window for its frame, and the menu bar item must not wait for that. The model steps of
the heavy session are one function, `settleModel` (`normalizeLayoutReason`, `applyFloatingLayouts`, the normalization,
publishing), a step of `heavySteps`, which the session and `HeavyStepsTest` both call. The publishing comes last in it: a window that was just minimized
leaves the panel in the same session. What it asks the apps before that (the native states, whether a popup is a window by now) has their
deadline: the item waits for it in a heavy session only, and at most once for a hung app. A switch of the workspace is a light session: between
its command and the publishing nothing is asked (it asks for the focused window of macOS before the command, as today).

One thing needs the finished layout: the frames of floating windows, which it reads. While a watch is held, the picture is
taken once more after it (`layoutDidFinish()`). If no floating window moved, it is equal and nothing happens.

**While MarSpace is disabled** no session runs. The stages keep the last picture, dimmed, and say that MarSpace is off, with
the switch that turns it on. Nothing on them can be dragged.

### The menu bar item

`MenuBarState` holds the picture, with what is about the item: the favorites, of which an empty one isn't on the desk, and without
the order and the places if its style doesn't draw them. `MenuBarStyle.facts` says which ones it draws: the order (Deck and Map) and the places
(Map). `TrayMenuModel.menuBarStateToDraw()` holds the watch for the same style, for the item. So a change of the focus within a workspace, or a window that moves, leaves the state of
the other styles equal, and nothing is drawn. `looksAnimatedTheSame` compares names, focus, shown, empty, count buckets and
monitor, and not the places and the order: they redraw the item without a transition, like a new app icon. `==`
decides whether it is drawn at all. `TrayMenuModel` keeps only what is about the item: its style, its preview, its favorites.

A session publishes to `Desk`, which doesn't know the item. The item follows the picture, the settings of its style and `EngineState`, and
`MenuBarAnimator.follow(_:)` gets every state that the item shows: the transition comes from the state before it, whatever made the change.

Map tells "nobody watches" (nothing is drawn) from "empty" (an outline). Dial is always equally wide if each name is a letter from A to Z or a
digit: its places have room for the widest one. A wider name (a longer one, an emoji) widens it as long as it is in the strip.

Measured on 2026-12-23, from the change of the focus to the item drawn, with the real status item (not visible), in debug builds, 31 workspaces and 57 windows, 41
switches per style, on a Mac under load (90 to 160), so the fastest and the median one. Without the layout between the picture and the drawing, which
this part doesn't change:

| Style | Before (5cadd011) | Now, two runs |
|---|---|---|
| Workspace and apps | 11.9 ms, 16.9 ms | 12.0 ms, 16.1 ms; 10.7 ms, 12.9 ms |
| Pills | 12.4 ms, 22.6 ms | 12.0 ms, 13.9 ms; 13.0 ms, 15.6 ms |
| Deck | | 11.3 ms, 14.5 ms; 12.2 ms, 14.3 ms |
| Map | | 11.7 ms, 14.3 ms; 12.0 ms, 14.5 ms |
| Dial | | 12.6 ms, 16.2 ms; 11.8 ms, 17.6 ms |

The item follows as fast as before, and the places cost Map nothing that can be seen.

### The titles

The title of a window is asked from its app, so it is never part of drawing. When a stage or the search opens, `Desk` asks for
the titles of the windows in the picture, and later for those of the windows that join it. The menu bar item needs none, so its
watch asks for none.

There are two needs. A list goes on without a title that doesn't come in time: `AbstractApp.titles(of:)`, for `list-windows` and
`Desk`, all apps at the same time. A decision can't: a window rule runs once, an empty title would be a rule that never runs. It
asks with `Window.getTitle(_:)`, also while the app doesn't answer in time, and waits.

Each title is a request of its own, one after the other per app, and the first one without an answer ends it for that app: the
deadline is about one question, like for the sessions, and an app with many windows isn't taken for a hung one. An app with 4
windows that was stopped (`kill -STOP`) held up `list-windows` for 6.0 s, and for 1.0 s now, once (measured on 2026-12-23).
`list-windows` runs in a session, whose line in the perf log has the calls. `Desk` asks outside of the sessions, in a `SessionAxCost` of its
own. An error is logged when the titles of one app together take longer than its deadline: as long as a session waits for one app at
most (`docs/rules/performance.md`).

### The actions

`DeskAction`: go to a workspace, go to a window, move a window to a workspace, put a window at a place among the tiles, on its workspace or on another one, move a
workspace to a monitor, change the layout of a workspace. It has the ids of what it is about and one function that returns the typed
`Command`, built from its args, not from a string (like `Action.command`). It runs through `Shell.cmd` in a light session: the reset of the closed
windows cache, the dialogs that go along and the refresh come from there. What became of it is an
`Outcome`, never nil: done, or refused with a typed `Refusal` (MarSpace is off, the monitor, the window or the place is gone, the settings keep the workspace on its monitor, or the words of the command). Who shows the picture
runs it through its `DeskRequests` and shows the reason at its lower edge for a while, wherever the user is in it: the window and the panel. The panel closes when the
user went to a workspace, and stays if that was refused. The menu bar item has no place for a reason and uses `start()`, which nobody waits for.

- **A drop teaches no window rule.** Only a shortcut does, as today (`assignAppWorkspace(of:_:)`). Dragging one window on a map
  is about this window.
- **Monitors.** `MonitorPosition` is the top left corner of the screen, by which `MonitorNodes` finds it as long as the displays stay as they are: it tells two
  equal displays apart, names and sizes don't (`MonitorId` is something else: the filter of `--monitor`). It is resolved again at
  the drop: if there is no such screen anymore, the move is refused.
- **At a place among the tiles** no command does what a drop does, on its own workspace or on another one: it is a `WindowDrop`, as for a drag on
  the screen. The workspace doesn't have to be shown: `Workspace.drop(of:at:)` lays it out in a `tryOut` and asks `WindowDrop.at(_:onPictureOf:dragging:)`
  there. Two differences to the screen:
  - The place says at once what is meant, the mouse needn't be held still: the middle of a window swaps, its sides put the held one beside it, the
    edges of the screen put it along all of it. The owner dragged a window beneath another one, got a swap, and took it for impossible
    (2026-12-25): on a small picture that shows the result, a second meaning after a while isn't found.
  - A window that is dragged on the screen was clicked and has the focus. On the map what had the focus keeps it.

  A window has no such place if it floats, if the workspace does, or if a window in the fullscreen of MarSpace covers the tiles: on its own workspace it goes back, to another one it's moved by the command. So it
  is on the name of another workspace: there it's placed like a new window.
- **Preview.** Where a dragged window or workspace would land is shown by trying the real change (`DeskAction.changeTheTrees()` in a `tryOut`, like `WindowDrop.tiles(of:)`). For
  that, `moveWindowToWorkspace` is split in two. The tree change includes the dialogs that go along (`takeAlong`), as in
  `WindowDrop.apply`. The rule, the focus and the messages stay outside. The try goes on like the session: the floating layout
  of the two workspaces (`applyFloatingLayout()`, the body of the loop of `applyFloatingLayouts()`), then the normalization. On
  a floating workspace the window is shown where it will float. What the floating layout changes and `tryOut` doesn't capture yet
  is captured: `isFloatedByWorkspaceLayout`, `tiledOnFloatingWorkspace`, `floatingFrameToApply`, `floatingFrameOfWorkspaceLayout`, the step
  of the cascade.
- **A monitor that shows another workspace** is tried like that too: `tryOut` puts back which workspace each monitor shows (`WorkspacesContainer.ShownState`), which
  workspaces there are (a monitor may need a new one) and the focus. If the workspace whose place is taken had the focus, the one that comes gets it
  (`takeWorkspace(_:)`): the focus is never on a workspace that nobody sees. Every drop is followed by the steps of the session, `settleWorkspaces()` and `settleWindows()`: an
  empty workspace that nothing keeps goes away in the picture too.
- Moving a workspace to a monitor is a move of now, like the command. A workspace that the settings assign to a monitor can't be
  moved: the column says so, and a drop is refused with that reason (`Refusal.workspaceIsKept`). Remembering the monitor over docking and restarts is a feature of its own, which comes after
  this.
- A move of a window has no undo: dragging it back is one. ⌘Z stays with the settings, as today.

**The drag.** `Hand` holds a window, or a whole workspace, from the first step of the mouse until it is at its new place, and is the only one that knows it:

- `Hand` asks `Desk` what a drop does where the mouse is (`action(dropping:on:at:)`) and has it hold the window for that
  (`hold(for:)`): `Desk` tries it and has the result as `pictureOfTheDrop`. What is shown and what is done is the same `DeskAction`. The place
  comes from the desk as it is, never from the picture of the drop: there the window is under the mouse already. The map draws that picture instead of the present one: the windows there make room, and the slot of the held window
  is where it lands. Every session takes both pictures again, so the picture under the mouse follows what happens meanwhile.
- **A whole workspace** is held where no window is under the mouse: by its name, or its ground (`DeskSurface.thing(at:)`). Only a map with the workspaces of
  several monitors has a place for it, so not from close by. The monitor whose workspaces are at the height of the mouse gets it (`MapPlan.monitor(at:)`). It's shown there already
  while it's held, and the others make room. That monitor stays under the mouse on the map (`MapPlan.rearranged(for:keeping:)`; where the map has no room left it moves, by up to 60 points), and what the mouse means is decided on the one from before: nothing
  runs away from the mouse. That map stays until it has landed (`HeldThing.mapOfTheDrop`): the desk has the workspace on the other monitor earlier. A workspace that can't go there stays where it is, and the drop says why.
- The outline in the accent color of macOS says where what is held lands (`Hand.landingPlace`): around the workspace that gets the window, or around the workspace that is held.
- The workspaces stay where they were when the window was picked up (`HeldThing.desk`): one that would become empty doesn't run away from
  the mouse. Once the window has landed, the map goes to its new plan.
- Letting go is over when two things are: the picture of the window has flown to its slot, and the command has moved the real one. Until
  then the map shows the desk of the drop as it was drawn when it was dropped, so nothing jumps back in between. The drop isn't tried again on a
  desk that has it: two windows that traded places would trade them back.
- Esc, a drop beside the workspaces, and a gesture that macOS ends put the window back. Nothing is moved.
- If the window or the monitor is gone when it is dropped, the drop is refused, and nothing is moved.
- Only the held tile reads where the mouse is: a step of the mouse doesn't draw the map again.
- No event comes while the mouse is still. `Hand` asks again with every new picture of the desk: the place follows a desk that changes under the
  mouse.
- From close by there is only the workspace that is open, where the camera shows it (`MapPlan.seen(through:closeTo:)`). In Look nothing can be
  picked up.

### The undo of the settings

A step of undo restores a whole `Settings` value, the one from before its edit. What a shortcut changed meanwhile isn't a part of
that edit: change a gap, move Mail with ⌃⌥⇧M, press ⌘Z, and the rule for Mail has to stay. A window that stays open as a map makes
this likely.

So `SettingsStore` keeps the assignments that came from shortcuts, in the order they came. A step of undo knows how many there were
when it was registered, and restoring it applies the later ones again (`Settings.assign(_:toWorkspace:)`). So a step reverts what
its edit changed, and the rules that the user made outside the window stay, for redo too. An assignment remembers the id of the rule
that it made, and gives it to the rule when it is applied again: an open editor keeps its rule (`settings-architecture.md`, stable
identity). After a `load` and in a new window there are no steps, and nothing needs the assignments from before.

### The settings catalog

`SettingItem` has one case per setting that has a control of its own: its title, the words it is found by, its place, and its
control as a typed description:

```swift
enum SettingControl {
    case toggle(WritableKeyPath<Settings, Bool>)
    case number(WritableKeyPath<Settings, Int>, SettingLimits)
    case sides([(title: String, value: WritableKeyPath<Settings, Int>)], SettingLimits) // One slider while they are equal
    case choice(SettingChoice)                                                          // The cases of an enum, with their titles
    case placement(WritableKeyPath<Settings, NewWindowPlacement>)                       // Pictures of it
    case color(WritableKeyPath<Settings, BorderColor>)
    case persistentWorkspaces
    case monitorAssignments
    case itsPlace                                                                       // The shortcuts, the rules: a whole place
}
```

The view builds the control from the description and from nothing else: there is no binding beside it, so an item can't show the
control of another setting. The places draw their rows from the items of their place, ⌘K searches them. The style of the menu bar item isn't in
it: it is in the user defaults, and chosen in the panel.

- The place Look is the map from close by, on the workspace that has the focus, or, if it is empty, the one with the most windows: nobody sees a gap
  on an empty screen. Its map follows a slider at once: the watch of the window has the gaps that are set (`Desk.layOut(with:for:)`), and
  the picture is laid out with them. The windows themselves follow once the settings are applied, 250 ms after the last change.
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

### The search

What can be found and how it is ranked is one value, made from `Desk`, the catalog, the shortcuts and the rules. Two surfaces show it: the
dialog of the window (⌘K, everything), and a panel over all apps (an `Action` with keys of its own: windows, workspaces and commands). With what a shortcut or a
rule can do as its content (`SearchModel.Scope.actions`), the dialog is also where that is chosen, everywhere (`ActionChooser`). ↩ on
a window or a workspace goes there on the screen (`DeskAction`), on a command it does it, on anything else it goes to its place in the window. The panel exists only while
it is open.

The titles come from the apps, so `Desk` asks for them only while a search or a workspace is open (`watchTitles`), each app on its own: one that hangs
keeps nobody else's titles back. The order in which the windows were used last is also `Desk`'s, the trees know it within a workspace only.

**What a shortcut or a rule can do:** before anything is typed one row for each `ActionKind`, in its sections. What is typed finds the actions with their values
(`ActionKind.namedActions`): "Focus left", "Go to workspace T", with the keys that do it already. The one that is replaced stands for its kind, with all that is set. The command line
of one of them finds that one, first. Any other command line is a custom command, if nothing begins with what was typed. It's before all that is only close to it: who types a whole
line that is right made no slip. `ActionKindTest` compares the list with all commands: one that is missing has its reason there.

**What can be done right away** (the panel over all apps): the same actions, each with its keys in the mode that is on. What the user has set stands for what is offered: "Move the window to
workspace T and go there", if that is what the keys do, and shortcuts that nothing offers (several actions, a command line) are there too. ↩ on one with keys runs the binding of these
keys, on another one its command, both in the session of a shortcut (`runShortcut`, the one of the keys and of the key repeat). Only the event `binding-triggered` is sent for keys that
are pressed, not here. Before anything is typed they stand below the last used windows, as many as leave the first command in sight (`SearchView.windowsAboveTheCommands`), without those
for a single workspace, which would fill the list. A command line is no hit of its own here: "close" finds a window whose title begins with it before it closes one. The dialog of
the window doesn't have them: there the window of MarSpace is in front, and it finds the shortcuts to change them.

**Slips of the fingers** (`TypedWord`): a letter that is wrong, missing or too many, or two that are swapped, each counts as one. Each word that was typed has to begin a word of
the entry, but for its slips, so it works while the word is only half typed.

- They are looked for only if nothing begins with what was typed. So whoever types it right sees nothing else, and waits no longer. What has the letters in the
  middle of a word stays before them.
- The fewest slips are first, and of as many the likelier ones (`SlipPrices`): two letters that are swapped, the key beside the right one, a letter twice, one that is missing, a
  key far away. How far the keys are from each other is the keyboard's that is typed on (`Keyboard`), with what the layout of macOS types with them (`KeyLabels`). It counts
  which key was pressed: "ü" is compared as "u", but it lies beside P.
- Then a whole word is before the beginning of one, then the name before the place and the heading, and these before the title of a window and the note of a setting. The rest is
  the order of the entries: the last used window first.
- From three letters on one may be a slip, wherever the word is. With two letters a slip would leave a single right one. With eight letters there may be two, one for each
  four: one for each three fits by chance too often (six letters in the first table). A number has none: 2025 isn't 2026.

Measured with the desk of `SearchSlipsTest` (123 entries). Noise: how many of the beginnings of apps that aren't there show something, about 100 for each length. Found:
the word is among the 8 that are shown, with a slip of each kind at each of its letters (714 in the names of the apps, 2505 in the titles):

| One slip for | Noise, 3 letters typed | 4 letters | 6 letters | Found, names of apps | Titles of windows |
|---|---|---|---|---|---|
| 3 letters | 94 % | 52 % | 32 % | 99 % | 99 % |
| 4 letters | 0 % | 52 % | 4 % | 98 % | 98 % |
| 4 letters, 5 in a title | 0 % | 28 % | 4 % | 98 % | 91 % |
| 5 letters | 0 % | 0 % | 4 % | 92 % | 90 % |

The first version took the third row, for less noise. The owner decided against it (2026-12-25): "Cls" and "Clsu" showed nothing, and "Clsud" found the windows with "claude" in their
title. Whoever has several windows of one app tells them apart by their titles, and what fits by chance is only shown where nothing begins with what was typed: the list would be
empty, or have only what has the letters in the middle of a word, which stays before it. Measured again for the search over
all apps, while the word is only half typed, with a slip of each kind at each of the typed letters:

| Letters typed | Before: nothing shown | First, names of apps | Among the first 8, names | First, titles | Among the first 8, titles | Noise |
|---|---|---|---|---|---|---|
| 3 | 77 % | 56 % | 94 % | 26 % | 67 % | 96 % |
| 4 | 0 % of the names, 62 % of the titles | 89 % | 99 % | 71 % | 90 % | 44 % |
| 5 | 0 % | 96 % | 100 % | 85 % | 92 % | 11 % |

Now something is shown for each of them. Those whose first letter is the typed one first: 51 % of the names and 30 % of the titles would be first with three letters. Not worth a rule.

**How likely a slip is** decides since then, the owner's choice (2026-12-25): the model of their keyboard app. Its numbers are those of a finger on a phone. Three of them were fitted there to typing errors
that were made up (missing, too many, a key far away), the others were not, and here none was. How far a finger lands beside a key is the app's in the width of a key. For the height it has 0.55
of a row, of a phone whose rows are higher than its keys are wide: that isn't true of a keyboard on a desk, so here the width counts for both. How often the right entry is first, and among the first 8,
over all apps, half typed, the mean of six kinds of slips at each of the typed letters, on a US keyboard (26 names, 76 words of titles; a wrong key is any that touches the right one, or
any of the others, so not one that the prices would choose):

| Letters typed | Names: first, before | Now | Among 8, before | Now | Titles: first, before | Now | Among 8, before | Now |
|---|---|---|---|---|---|---|---|---|
| 3 | 56 % | 66 % | 93 % | 96 % | 24 % | 46 % | 73 % | 86 % |
| 4 | 92 % | 93 % | 100 % | 100 % | 70 % | 80 % | 95 % | 97 % |
| 5 | 97 % | 98 % | 100 % | 100 % | 87 % | 89 % | 98 % | 98 % |

- With three letters, by the kind of slip, first in the titles: the key beside it 22 → 62 %, swapped 19 → 71 %, missing 39 → 63 %, twice 22 → 29 %, the key beside it too 19 → 24 %, far
  away 21 → 27 %. In the names a key far away is the only one that loses, 57 → 36 %: what is likelier comes before it, that's the point.
- Where the price stands in the order was tried in four places (with the 0.55 for the height, which changes these numbers by 1 at most). After the extent: 57 and 41 % (names and titles, three letters). Last: 61 and 26 %. After the part, names before titles: 75
  and 27 %, but then a title whose slip is likely stays below every name whose slip isn't.
- What it takes: nothing for a key that begins something, the prices are only made where slips are looked for. There 1 to 3 million instructions more, see "Measured".

### The keyboard

What each chord does and where it comes from (a shortcut, the shortcuts of the workspaces, a conflict of both) is one table that
the compiler makes and the drawn keyboard reads.

### The status

`Health` is computed from its owners when a view reads it: the permission (`EngineState`), the problems of the settings and a
failed save or load (`SettingsStore.fileProblem`, kept until a save or load works; a popup tells about a failed save once), the apps that don't
answer. The bar and the panel show the same. The menu bar item shows a sign for what needs the user (`Health.needsTheUser`), not for an app
that doesn't answer: it mostly does again by itself, and the sign would come and go. While MarSpace is off, the map is pale and the list has the switch. Each owner tells the views when it changes: `EngineState` and `SettingsStore` are observable,
and the apps that don't answer are one set of process ids in `EngineState`. That set is the state: `AppAnswers.isDegraded` reads it and has no
copy. An app comes into it when it misses the deadline, and leaves it when it recovers, or in `MacApp.destroy()`: a hung app mostly
ends by being force-quit, and never recovers. An app that hasn't registered in time after its launch isn't in it: it mostly is just
starting, and MarSpace knows no window of it that would stand still.

## Folders

```
Sources/AppBundle/ui/design/   Ink, Motion, type, controls, the face of a workspace, onPointer, the borderless panel, what the window and the panel both show
Sources/AppBundle/settings/    the catalog: SettingItem, WindowPlace, the names of the rules
Sources/AppBundle/ui/desk/     DeskPicture, Desk, DeskAction, DeskRequests, Health, WorkspaceKey, BorrowedKeyboard
Sources/AppBundle/ui/map/      MapStage, the plan of the map, screens, focus ring, dragged window
Sources/AppBundle/ui/search/   the search and its panel over all apps
Sources/AppBundle/ui/window/   the window, bar, places
Sources/AppBundle/ui/panel/    the panel: its window, its model, the workspaces, the page of the menu bar item
```

The panel and the window know the map and the search, these two know the desk and the catalog, the desk knows the engine and its commands, the
catalog knows the settings. The panel doesn't know the window: it leaves through its exits (`PanelModel.Exits`), which the menu bar item leads to the window, the search and
the end of MarSpace. Nothing points back: the engine and the compiler read nothing from `ui`. A session publishes to `Desk`, that is all.

The views read values only, never the tree, and have nothing that can trap (an index, a force unwrap): the UI runs in the process
that manages the windows.

## Lifetime and motion

- The window and its views exist only while it is open, like today. The panel too. `Desk` drops the places with the first picture after the last watch.
- The motions are in one place, and Reduce Motion makes each of them instant there.
- The pointer over a style of the panel is noticed whichever app is active: `onHover` alone waits for MarSpace to be the
  active app, which macOS may grant seconds later. `onPointer` has a tracking area of its own.
- The panel closes when the user leaves it (`PanelModel.userLeft`): it lost the keyboard, or they clicked beside it, also on an empty part of the menu bar, which takes
  the keyboard from nobody. macOS tells of the click and of the keyboard in any order. So who gets the keyboard is decided by what happened to the loan (`BorrowedKeyboard`): an app
  got it or gets it with the click, or, a moment after the panel lost it, nobody did. Only while the panel has the steps to the permission it stays: System Settings takes both.
- In the panel, the workspaces with windows stay where they are whichever has the focus: an empty one is there only while a monitor shows it, after the others.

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

1. **The ground.** What was wrong and the new UI would inherit.
   - *1a, the engine. Done.* One function moves a workspace to a monitor (`takeWorkspace(_:)`), for `move-workspace-to-monitor`
     and `summon-workspace`: a workspace that isn't shown doesn't change what its old monitor shows. `MonitorPosition` is the identity of a
     monitor. `settleModel`. `EngineState` left `TrayMenuModel`. The titles of `list-windows` have the deadline. What a new window goes through
     after its registration is one function (`Window.didRegister`), and what can be interrupted comes last in it: the recording of
     `debug-windows`. Its list of the matching rules is made before the rules run, which may move the window.
   - *1b, the settings. Done.* A step of undo reverts its edit only. The limits of a number are next to its field (`SettingLimits`),
     for the control and the compiler.
2. **The styles. Done.** Six went, three came (Deck, Map, Dial). `DeskPicture` and `Desk` replaced `WorkspaceViewModel` for all styles and
   for today's panel, and the places have their first user, the style Map.
3. **The window.** Design system, map, bar, zoom, search, all places. First, what the old files own and the new ones need moves
   out of them: `AppIconCache`, `KeyLabels`, `AppCatalog`, `ActionKind`, the titles of the actions, the rules of recording a
   shortcut, `MarSpaceAppDelegate`. The old settings window is deleted in the same pull request. Built on one `wip` branch in
   steps that can be looked at: map, then one place after the other. The owner sees pictures of each and tries the whole before
   it is merged.
4. **The panel. Done.** The same map with a plan of its own. The old panel is deleted, with what only it had: the star, the context menu and the double tiles, the string that a
   dragged window was, the item drawn large at its top. The workspaces of the row are chosen on the page of the menu bar item.
5. **Between monitors.** The arrow shortcuts go on to the next monitor, and a workspace is dragged to another one on the map.

## How it is checked

Each test fails without its change.

| Part | Test | Shows |
|---|---|---|
| 1a | `WorkspaceOnAnotherMonitorTest` | a hidden workspace changes its monitor, the old monitor shows what it showed |
| 1a | `MonitorTest` | two equal monitors have two positions; the position of a screen that is gone resolves to nothing; a monitor that joins on the left is no change of the focus |
| 1a | `HeavyStepsTest` | a window that was just minimized isn't published on its workspace, in the same session |
| 1a | `WindowTitlesTest` | through `list-windows`: a hung app is asked for one title only, all apps are asked at the same time; a rule gets the title of an app that doesn't answer in time |
| 1a | `OnWindowDetectedTest` | the function that follows a registration runs the window rules when the recording throws `CancellationError` |
| 1b | `SettingsStoreTest` | edit, assign, undo: the rule stays. Also with redo, and with a rule that was deleted in between. The rule keeps its id |
| 1b | `SettingsTest` | a value beyond its limits compiles to the limit |
| 2 | `DeskPictureTest`, `WindowLifeStatusTest` | the windows are exactly those of `windowsOfThePanel`; which window is in front; no watch, no places; a floating window that the layout found somewhere else; an equal picture isn't published; the text has its brackets for a window in the fullscreen of MarSpace |
| 2 | `PlacesOfTheWindowsTest` | the places are those of the layout for tiling, scrolling, accordion, floating and hidden workspaces; a tree with nested containers whose windows are all on a hidden Space has the same places as when they are alive; the window that is resized has its place; taking a picture changes nothing |
| 2 | `MenuBarStyleTest` | each of the six saved strings, an unknown one and none are read as in the table above, one argument each |
| 2 | `MenuBarItemTest` | a change of the focus within a workspace leaves the state of “Workspace and apps” equal, and its icons where they are; a moved window changes the state of Map only, without a transition; Map draws the windows where they are; the card in front of Deck covers the next one; Dial is equally wide with every letter, also while it turns, and wider with a longer name; the item has the places while its style is Map, and gives them back |
| 3 | `DeskActionTest` | each action does what its command does, and resets the closed windows cache; the right one of two equal monitors; refused with a reason if its window, its monitor or its place is gone, and while MarSpace is off |
| 3 | `WindowModelTest` | back is one step, the keys on the map; the user is told why nothing happened |
| 3 | `InkTest` | what is written is readable on every surface, light and dark (contrast 4.5:1) |
| 3 | `DeskPreviewTest` | the place shown while dragging is the place where the window lands: with a dialog, a pinned window, on a floating and on a scrolling workspace, on one with nested containers. A drop on its own workspace and one that comes from another workspace, all over it, end as their pictures showed, also where the workspace isn't shown. It changes nothing, also not a window that the user tiled on a floating workspace (`testPreviewsChangeNothing`) |
| 3 | `HandTest` | the window lands where the picture showed it, the user stays; a pinned window flies to the workspace that is shown; Esc and a drop beside the workspaces change nothing. On its own workspace it trades places in the middle of a window and goes beside it at its sides, at once, and the focus stays |
| 3 | `WorkspaceMapTest` | the events of a mouse, sent to the window: a click comes closer wherever it is on a workspace, a window is picked up, carried and dropped, also from close by, and Esc puts it back |
| 3 | `WindowPagesTest` | the events of a mouse in a window that isn't in front: a rule is carried to another place, the first click opens a rule and presses a drawn key; both ways to a new shortcut go through the search, in the smallest window too, and the keys that are pressed are its keys; a refusal is shown on the map |
| 3 | `ForAWhileTest` | what is told goes away by itself, and the last one counts |
| 3 | `ActionKindTest`, `ActionSearchTest` | every command is offered, or is none for a shortcut; what is offered works and has a name of its own; it is found by its value, its kind and its command, with its keys |
| 4 | `CommandSearchTest` | the commands in the search over all apps: with their keys, those of the user as they are, in sight below the windows, of the mode that is on, none forgotten; ↩ does all of it in the session of a shortcut |
| 3 | `SearchTest`, `SearchSlipsTest`, `TypedWordTest`, `SlipPricesTest` | what is found and what is first; each kind of slip still finds it, at every key; of as many slips the likelier one is first, on the keyboard that is there; what is typed right is alone; short words, numbers and things that aren't there show nothing |
| 3 | `DeskTitlesTest` | a window that joins the picture gets its title; a watch of the menu bar item asks for none |
| 3 | `SettingItemTest` | every key has one item, writing through an item changes the keys of that item only |
| 3 | `ShortcutTableTest`, `SettingsTest` | what a chord does, a conflict; a problem is found by its id after the list was sorted |
| 3 | `HealthTest` | each owner alone makes it not fine, and the views are told (`withObservationTracking`); a shortcut or a rule without an action isn't counted, and nothing is said about them while MarSpace is off; a save that works again makes it fine, and so does an app that quits while it doesn't answer |
| 4 | `MapPlanTest` | in the panel: all equally large, three in a row, none covers another, every point near one is one; the places don't change with the focus, also when an empty workspace comes and goes; a held window is smaller than what it's over |
| 4 | `PanelTest` | every style fits the built-in display on both pages; as high for every style under the mouse, and the palette stays under it; the steps to the permission keep it open |
| 4 | `BorrowedKeyboardTest` | the last window of MarSpace that closes gives the keyboard to the window with the focus, or lets macOS go back; the panel hands it on to the search and the window; on an empty workspace the user stays; an app that gets it ends the loan for all of them |
| 4 | `PanelMouseTest` | the events of a mouse and the keys: a click and a key go there and close it; a window is carried to another workspace, the panel stays, and the right window gets the keyboard in the end; while MarSpace is off it says so; each button leads where it says; a style is chosen, its preview ends |
| 5 | `NextMonitorTest` | the arrow shortcuts at the edge of a monitor: the focus goes on to the nearest window and back, also around all monitors, and ends no fullscreen; a window goes on at once, also one of a column, comes in at the near side and makes no rule; without a monitor there it takes the edge |
| 5 | `WorkspaceInTheHandTest`, `DeskPreviewTest`, `MapPlanTest` | a workspace is carried to another monitor in the window and in the panel, and lands where the picture showed it; that picture is the desk after it, and trying it changes nothing; the monitors stay where they are meanwhile; it goes back on its own one and with Esc; refused with the reason if the monitor is gone or the settings keep it |

- The characterization test of the user's settings stays unchanged: the new window changes no setting by being there.
- Measured and compared with the settings window before it: see “Measured”. For part 2, how long the menu bar item takes to follow a switch of
  the workspace, before and after: see “The menu bar item”.
- By hand, on the owner's Mac: what the tests can't see (hovering, dragging, clicks in the menu bar), before a build is
  installed.

### Measured

2026-12-24, release builds, Apple M5 Pro, display with 100 Hz. Other programs kept the Mac busy (load 270 to 830, the processor 87 % busy), so the times are longer than on a
quiet one. The old and the new window were measured side by side, five times each, every time in a new process.

| | Settings window before | This window |
|---|---|---|
| Opening, until it is drawn | 412 to 533 ms | 175 to 291 ms |
| Of that, work of the main thread | 386 to 474 ms | 139 to 178 ms |
| Memory of the process before | 16 to 17 MB | 17 MB |
| 1 s after the opening | 49 to 50 MB | 151 MB |
| From 3 s on | 49 to 50 MB | 68 to 69 MB, 63 MB after 12 s |
| Closed | 44 to 45 MB | 38 MB |

- **The peak after the opening** is Core Animation's: 83 MB are buffers in the size of the window that it gives back by itself (`footprint`, debug build).
- **A picture**, 32 workspaces with places and 51 windows, median of 200: 0.26 to 0.29 ms of the desk, 0.41 to 0.49 ms of a drop. In a debug build 1.0 and 1.5 ms.
- **A step of the mouse** over the workspace of the window that is held, which tries the layout of that one: 0.12 ms where a picture of the desk took 0.55 ms (debug build, 6 windows).
- **The search panel**, until it is drawn: 148 ms the first time in a process, of which the main thread worked 116 ms, then 26 to 33 ms. In the
  installed app, which has drawn views before, the first one was within the limit of 100 ms: 50 ms for the first that was recorded, and no `slow: search panel` since the start (2026-12-24, one start of
  the app, the panel of the menu bar item was open before it). What is found
  for a query, for every key: 0.2 to 0.7 ms on the desk, 0.3 to 1.1 ms with the settings. That is without slips. Looking for them takes twice the instructions, with the desk of
  `SearchSlipsTest` 11.7 instead of 6.1 million, 0.8 instead of 0.3 ms (the search alone in a small optimized program, the best of 300). The limit is 4 ms.
- **The search over all apps, with the commands**, for a key, on the same desk with 35 workspaces and the shortcuts of the first launch (tests built for release, the median of 300 in
  each of two processes, 2026-12-25, load 106 to 124; the desk without the commands beside it in the same run):

  | Typed | Without the commands | With them |
  |---|---|---|
  | nothing | 0.11 ms, 2.3 million instructions | 0.77 to 0.81 ms, 13.4 to 13.8 million |
  | "m", "move" (without the commands it begins nothing) | 0.32 to 0.51 ms, 5.9 to 8.8 million | 0.97 to 1.3 ms, 18.2 to 22.4 million |
  | "workspace t" | 0.48 to 0.59 ms, 8.6 million | 1.6 to 1.9 ms, 28.5 to 29.0 million |
  | "cls", "terminla", "ficus lfet", nothing found | 0.43 to 0.51 ms, 8.5 to 9.4 million | 1.8 to 2.0 ms, 35.1 to 36.6 million |

  Without the prices of the slips the last row was 7.1 to 7.3 and 32.9 to 33.8 million, 0.35 to 0.43 and 1.8 to 2.0 ms, measured beside it. The other rows were the same.

  These are the times of one search, and a key needs one (`SearchModelTest.testAKeySearchesOnce`; until then a typed letter and an arrow
  searched twice). So the slowest key is at a bit more than half of the limit, and the entries are still made for every key.

  The table was taken before each choice of a command had its entry (31 more, 2026-12-27). Both lists beside each other, 35 workspaces without windows, debug build, the median of 60: 10 to 14 % more
  instructions, the most for something that isn't there. With the numbers of the table that is about 2.3 ms for the slowest key: an estimate, not measured in a release build.
- **The zoom**, 74 motions: the main thread worked at most 13 to 36 ms for a frame, and on many of them longer than the 10 ms of the display. That was under
  a load of 800, mostly on the slower cores. A frame takes about 58 million instructions, whatever the load. From that, about 6 ms
  on a quiet Mac: an estimate, still to be measured there. The dots, the shadows and the labels together are at most a tenth of it (switched off one by one and all together, debug build), the rest
  is SwiftUI's own work for a frame.
- The perf log tells the two apart: `late` frames came late for any reason, for `overworked` ones the main thread itself worked longer than the display
  gives. Only the work makes a line an error (`FrameWatch.longestWork`).
- **The panel**, 2026-12-24, with the one before it at the same time, three processes each, 40 openings in each, until it is drawn (offscreen, 31 workspaces, 18 windows, debug build,
  load 140 to 260). It has the places of all windows now, and is cheaper all the same:

| | Panel before | This panel |
|---|---|---|
| Work of the main thread, median | 60 to 66 ms | 34 to 43 ms |
| Until it is drawn, median | 91 to 130 ms | 59 to 87 ms |
| The first one in a process | 283 to 634 ms | 198 to 491 ms |
| Memory after 40 openings, 12 to 13 MB before | 126 to 137 MB | 45 to 46 MB |

  The limit of the perf log (`MenuBarItem.slowOpening`, 100 ms) is above the median of a debug build under this load, so an ordinary opening of a release build doesn't reach it. The first one in
  the installed app was within it, too: 29 ms for the first that was recorded, and no `slow: panel opened` since the start (2026-12-24, one start of the app).
- **Open, by hand in the installed app:**
  - a click on an empty part of the menu bar closes the panel;
  - after the focused window was dragged to another workspace in the panel: a click on a window beside it goes to that window; one on MarSpace's own item leaves the user on their
    workspace; one on the item of another app opens what it opens; cmd-tab to an app stays there; cmd-Space opens Spotlight, and it stays open. All of them
    with the window of MarSpace closed, and with another window on the workspace that the dragged one left: otherwise MarSpace asks for no window, and nothing can go wrong;
  - cmd-tab away from the panel over the window of MarSpace and back: that window borrows the keyboard anew;
  - the time between the closing and the click on the item (`MenuBarItem.sameClick`, 300 ms).
- **Known limits of the loan** (`BorrowedKeyboard`). The first cmd-tab above shows whether macOS tells that an app got the keyboard within the event in which the panel loses it, as the code
  assumes. A click on the item of another app counts as one on the menu bar (`isMenuBar(at:)`), and a panel that takes the keyboard while MarSpace stays the active app as nobody: after a
  drag MarSpace asks for its window, which may close what opened. If MarSpace isn't the active app yet when the panel loses the keyboard, before the click is told, nothing is given back.
- The picture in the README shows the panel before this one.
