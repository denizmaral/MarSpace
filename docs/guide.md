# How MarSpace works

Everything here is set up in the window of MarSpace: open it from the menu bar panel, or open MarSpace again while it
runs. Changes apply right away, and ⌘Z takes them back.

## The window

The window is a map of your workspaces with the windows that are on them, as they are now. Around it are the places of the
settings: **Shortcuts**, **Rules**, **Look** and **Behavior** (⌘1 to ⌘5).

- Click a workspace to come closer, or type its key. Beside it are its layout, its monitor, the keys that lead to it and the
  apps that open there. ← and → go along the workspaces, ↩ goes to the workspace on the screen, Esc goes a step back.
- Drag a window to another place, on its own workspace or on another one, on the whole map or from close by. The windows there make room
  while you hold it, so you see where it will land:
  - over a side of a window it goes there: above it, beneath it, or beside it;
  - over the middle of a window of the same workspace the two trade places;
  - at an edge of the screen it takes the whole edge;
  - on the name of another workspace it's placed like a new window.

  Dropped beside the workspaces, or with Esc, it goes back. The workspace doesn't have to be shown.
- With more than one monitor, drag a workspace by its name (or an empty place on it) to another monitor: it's shown there, with all its
  windows. While you hold it, the map shows how it will be. The panel of the menu bar item does the same.
- **Shortcuts** is a drawing of your keyboard. Hold ⌃, ⌥, ⇧ or ⌘, or click them there, and it shows what the other keys do
  with them. Click a key to change what it does, or a free one to give it a shortcut. **Add Shortcut** goes the other way: choose what
  is to happen, then press the keys for it. What it can be is in a list that you can search: type "focus left" or "workspace t". It shows the keys that
  do it already. A whole command line (`exec-and-forget open -a Terminal`) is taken as it is.
- ⌘K finds windows, workspaces, shortcuts, rules and settings by their names, also with a typo: "terminla" finds Terminal. ↩ goes
  there: to the real window or workspace on the screen, to anything else in this window.
- **All fine** at the top right says what was checked. If something is wrong (a shortcut that can't run, an app that doesn't
  answer), it says how many problems there are, and a click on one leads to it.

## The shortcuts you start with

A new installation starts with these shortcuts. All of them use ⌃⌥ (Control and Option), and ⇧ for what moves a
window. Change them in Shortcuts; settings that exist already keep their shortcuts.

| Shortcut | What it does |
|---|---|
| ⌃⌥ ← ↓ ↑ → | Focus the window in that direction, also on the next monitor |
| ⌃⌥⇧ ← ↓ ↑ → | Move the window: it trades places with the window in that direction. At the edge of the screen it goes on to the next monitor, or takes the whole edge. A floating window moves in steps |
| ⌃⌥ and 1 … 9 or A … Z | Go to the workspace with that name |
| ⌃⌥⇧ and 1 … 9 or A … Z | Move the window to that workspace |
| ⌃⌥ ⇥ | Go back to the previous workspace |
| ⌃⌥ ↩ | Search for windows, workspaces and commands |
| ⌃⌥⇧ ⇥ | Move the workspace to the next monitor |
| ⌃⌥ − and ⌃⌥ = | Make the window smaller or bigger, again and again while the keys are held |
| ⌃⌥ / | Tiles: side by side, or on top of each other |
| ⌃⌥ , | Accordion: horizontal or vertical |
| ⌃⌥⇧ Space | Make the window floating, or tiling again |
| ⌃⌥⇧ ⌫ | Reset the layout of the workspace: its windows side by side again |

−, =, / and , are the keys at these places of a US keyboard: the window shows every shortcut with the labels
of your keyboard layout.

## Windows live in a tree

MarSpace arranges the windows of a workspace in a tree, like [i3](https://i3wm.org/docs/userguide.html#tree):

- Each workspace has one root container
- A container holds windows and other containers, as deeply nested as you like
- Every container has a **layout** (tiles or accordion) and an **orientation** (horizontal or vertical). The root
  container of a scrolling workspace scrolls (see [Tiling, scrolling, floating](#tiling-scrolling-floating))

![Two windows side by side](./assets/h_tiles.png)

![A more complex tree](./assets/tree.png)

You move around the tree in four directions with the **Focus** shortcuts, and change it with **Move** and **Join with**
(put two windows into a new container).

**Move** trades the places of the window and its neighbor: the tiles stay where they are, the windows (and their
sizes) change places. The neighbor is the window on that side that shares the most of the edge, the top or left one if
several share the same. Right after the window traded places, the opposite direction moves it back. At the edge of the
workspace, where nothing is beside the window, it goes on to the monitor in that direction. If there is none, it takes the whole edge: e.g. two windows side by side are put on top of
each other, and a window at the bottom becomes a row as wide as the screen. The command line `move left` (a custom
action) moves a window through the tree like i3 does. With the focus border (Look › Focused window), the windows that a
move put elsewhere flash for a moment in its colors. With focus-follows-mouse, the mouse pointer on the window goes along
with it: the focus stays on the window that you moved.

**Dragging a window** by its title bar changes the tiles too. Nothing changes while you drag: an outline in the colors of
the focus border (also while the border is off) shows where the window goes when you let go of it.

- A quick drag swaps the window with the window under the mouse. Both places are outlined, dashed, with ⇄.
- Hold the mouse still for ¾ of a second while you drag (Behavior › Hold to rearrange), and the drag changes
  the layout instead, until you let go. The space that the window gets is filled. Over another window, the window goes next to it, on the side that the mouse is
  nearest to, and takes half of its tile: the other windows keep theirs. Near an edge of the screen (its outer twelfth), the
  window takes the whole edge of the workspace: a column at the left or the right, a row at the top or the bottom. On a
  scrolling workspace, the left and the right side of a window make a column of its own, the top and the bottom stack
  the window in the column, and where the columns leave the screen empty it becomes the first or the last column.
- Let go over the window's own place, or outside of the workspaces, and it goes back.

macOS tiles windows itself when you drag them to an edge of the screen or onto the menu bar, or hold Option while
dragging. Its preview may show along with MarSpace's: you can turn it off in System Settings › Desktop & Dock › Windows.

Shortcuts can also do what Hyprland users know by other names (in Shortcuts, search for them under **Add Shortcut**):

- **Cycle through the windows**: the next or the previous window of the workspace, and around at the end (`cyclenext`)
- **Focus the last focused window**: back to the window that had the focus before, and forth again (`focuscurrentorlast`)
- **Swap with a window**: like **Move**, but nothing happens at the edge of the workspace (`swapwindow`)
- **Move the window to a workspace**, with **Go there too**: the window goes and you follow it (`movetoworkspace`), or
  it goes and you stay (`movetoworkspacesilent`)

### Layouts

- **Tiles**: the windows share the space of the container side by side (horizontal) or on top of each other (vertical).
  Some apps refuse the size of their tile: App Store is at least 1000 wide and covers a part of the tile next to it,
  System Settings is at most 740 wide and leaves a part of its tile free. If the windows fit next to each other as they
  are, they are moved off each other. If they don't fit, they overlap. Terminal takes only whole lines and characters,
  so its windows are a few points bigger or smaller than their tiles: they are centered on their tiles, with the
  difference split between both sides
- **Accordion**: the windows are stacked, and a small padding on the sides shows that there are more. Focus left and
  right (or up and down) goes through them

![Horizontal accordion](./assets/h_accordion.png)

![Vertical accordion](./assets/v_accordion.png)

### Normalization

Two rules keep the tree easy to read from what you see on the screen. Both are on by default (Behavior › Workspaces):

- A container with a single child is flattened (the root container may hold a single window)
- A container inside another one has the opposite orientation

### Where new windows go

Behavior › Where a new window goes:

- **Dwindle**: the new window takes half of the focused window, like Hyprland. Wide windows split side by side, tall
  ones top to bottom, so the windows spiral
- **Balanced**: like dwindle, but the largest window is split, so the windows stay about the same size (four windows
  make a 2×2 grid)
- **i3**: the new window goes next to the focused one, and all windows of the container share the space equally

A window that leaves the layout for a while (macOS fullscreen, minimized, its app hidden) comes back to its place.
When you minimize a window, with a shortcut or the yellow button, the focus stays on the workspace: if the app has another window there, that one gets it.
**Bring back the minimized window** (Shortcuts, `macos-native-unminimize`) brings back the one that you minimized last, to the workspace that you are on. Press it again for the one before it.
When MarSpace itself is restarted, the windows go back to their workspaces and to their places and sizes in the layout
(until the Mac is restarted: macOS gives the windows new ids then). Floating windows stay where they are. A window that you
made floating (`layout floating`, `pop-out`) still goes back to its tile afterwards.

MarSpace saves the layout and the workspace of each window in `<app id>.window-placement.bin` beside your settings in
`~/Library/Application Support/MarSpace`. The release app's ID is `com.denizmaral.MarSpace`. If you update from 0.0.9
or earlier without restarting your Mac, MarSpace can still read the old file in Caches. It removes that copy once it has
saved the new one.

### Gaps

Look sets the gap between the windows and the gaps at the screen edges, and shows them on a workspace of yours while you
drag. With **None around a single window**, a workspace with one tiling window gives it the whole screen: the gaps come back with the second window (like
Hyprland's smart gaps).

### Floating windows

Floating windows aren't part of the tree, but Focus still reaches them: a floating window belongs to the smallest
container that holds its center.

The shortcuts for tiles work for them too. **Move** takes a floating window a step in that direction, again and again
while the keys are held. It stops at the edge of the screen, and goes on to the next monitor from there. **Resize**
makes it wider and higher, or smaller, around its middle, and **Switch through sizes** gives it the next of the parts of the
screen that you chose.

A floating window can be **pinned** (the action "Pin the floating window", or `marspace pin`): it stays on the screen
when you go to another workspace, like a small video or a note that you want everywhere. It comes along without taking
the focus. A window in macOS fullscreen has a Space of its own: a pinned window doesn't come along to it, it stays on
its workspace on the desktop. A window rule can pin the windows of an app: make them floating first (Change the
layout › Floating), then pin them.

**Pop the window out** (the action "Pop the window out", `marspace pop-out`, Omarchy's Super + O): the window floats
above the others in the middle of the screen, 1300 by 900 points, on its workspace (a video call, a chat, a document
you copy from). Move it and resize it as you like: it pops out there again next time. The same shortcut pops it back
in: into its tile, with its size. A window that was floating goes back to where it was. To have it on every workspace,
pin it too.

When windows were made floating by mistake, the action "Tile all floating windows" (`marspace tile-floating-windows`)
makes every floating window of the workspace tiling again. A window that you made
floating goes back to its place in the layout, with its size (also when you tile it alone, with Change the layout ›
Tiling); a window that never had a place, like a dialog, is placed like a new window.

With focus follows the mouse, a focused floating window keeps the focus while the mouse is over the tiled windows behind
it: focusing a window in macOS brings it to the front, and the floating window would disappear behind it. Click the
tiled window, or use a shortcut, to focus it.

## Tiling, scrolling, floating

Like [Omarchy](https://github.com/omacom/omarchy) does with Super + L, a workspace can switch between three layouts. Add
a shortcut with the action **Switch the workspace layout** (in Shortcuts): each press takes the next of the
chosen layouts, in the order you chose them (choose them backwards for a second shortcut that cycles back). From the
command line: `marspace workspace-layout tiling scrolling floating`.

- **Tiling**: the tree described above
- **Scrolling**: every window is a column, side by side on a strip that can be longer than the screen (like Hyprland's
  and niri's scrolling layout). A column is half of the screen (Behavior › Width of a column); columns
  that fit share the screen, and a single one fills it. Turn off Behavior › Columns fill the screen, and each keeps its
  width: the rest of the screen stays empty. The screen shows the focused column: Focus left and right
  scroll, a new window opens as a column after the focused one. **Join with** stacks windows in a column, **Move**
  moves a window along the strip, into a stacked column and out of it again, **Resize** makes a column wider or
  narrower and leaves the others as they are, and **Switch through sizes** goes through the widths that you choose with one
  shortcut (a third, a half, two thirds; a half and the full width). A column that is off the screen waits in a corner of it, like the windows of hidden workspaces; a column
  that is partly off the screen reaches beyond the edge, or is squeezed into the screen where another monitor is
  behind that edge
- **Floating**: every window floats. The tiles go to the middle of the screen, a bit apart from each other; windows that
  open on the workspace, or that you move there, float too. A window that you move to a workspace that tiles is a
  tile there. Dialogs and windows that you made floating yourself stay floating when the workspace tiles again; Change
  the layout › Tiling makes a window a tile on the floating workspace. The focus doesn't follow the mouse there: the
  windows overlap, and the window that gets the focus comes to the front, over the one that the mouse is on its way to.
  Click a window to focus it

After a switch, a small hint on the screen shows which layout the workspace is in.

With Behavior › Focused column in the middle, the columns move so that the focused one is in the middle of the screen. The
first and the last column stay at the edges of the screen, unless the columns don't have to fill it.

With focus follows the mouse, moving the mouse into a column that reaches beyond the edge of the screen focuses it, but doesn't move
the columns: they would slide away under the mouse. Click it, swipe or press a shortcut to see all of it. And when the
columns move by themselves, the window that arrives under the resting mouse doesn't get the focus: the mouse has to enter another
window first. That holds for tiles too, e.g. when a window is closed and the next one takes its place.

When the screen of a scrolling workspace moves along the columns, they slide (Behavior › Slide the columns).
The windows only move while they slide, they aren't resized, so even a busy app keeps up. There is no slide where another
monitor is next to the screen: the windows that slide off it would show up there.

On a scrolling workspace, **two fingers sideways on the trackpad** move through the columns, a column for every short
swipe (Behavior › Two fingers move through the columns). Scrolling up and down, and scrolling inside a floating
window, stays with the apps, and so does a swipe where the app uses it: over a list whose rows have actions of their own
(swipe to delete a mail in Mail), over content that scrolls sideways (it has a horizontal scroll bar), and over web pages
and web apps (a browser goes back and forward, a 3D view turns). If you miss swiping sideways elsewhere in your apps (the
weeks of Calendar), choose a key to hold while swiping. The direction follows macOS: with natural scrolling, the fingers
going left bring the columns on the right. Behavior › Reverse the direction turns it the other way around.

Switching never loses anything: the workspace remembers its tiles and its columns as you left them, and puts the windows
back when it tiles or scrolls again (windows that you opened meanwhile are placed like new windows). The floating
windows go back to where you put them the last time the workspace floated. Behavior › Workspaces › Layout is the
layout of the workspaces that you didn't switch.

## Workspaces

macOS Spaces are slow to switch, limited in number, and can't be controlled by apps. MarSpace has its own workspaces
instead: the windows of a workspace that isn't shown are moved to a corner of the screen, and come back when you switch
to it. The menu bar shows the current workspace.

Choose how in the menu bar panel (a click on the item opens it), under "Menu Bar", which shows each style as it would look now:
- **Workspace and apps**: the focused workspace and the icons of its apps.
- **Deck**: the focused workspace and its apps as a deck of cards, the app that you use on top: five apps in about the
  room of three.
- **Map**: the focused workspace and where its windows are on the screen, the one that you use lit. An empty workspace is
  an outline.
- **System font**: the workspace that each monitor shows, as text.
- **Pills**: all workspaces with windows, the focused one filled, one shown on another monitor outlined.
- **Dots**: a dot for each workspace with windows, the focused one with its name: the narrowest style that shows them all.
- **Dial**: the focused workspace between its two neighbors on each side. It turns when you go to another one. If each
  workspace is named with a letter from A to Z or a digit, it's always equally wide, so nothing next to it in the menu bar moves.
- **Shelf**: each workspace as the icon of its first app, the focused one with the icons of its apps.
- **Panes**: each workspace as a tiny screen split into its windows (one, two, three side by side, four and more in a
  grid); the screens that the monitors show stand on a foot.
- **Skyline**: a bar for each workspace, as high as it has windows: the crowded ones and the free ones at a glance.

The menu bar shows a style while the mouse is over it in the panel. The lines under the styles tell what that style
shows of the workspaces (names, windows, apps, monitors) and how wide it is in the menu bar now.

When the focus goes to another workspace, the menu bar follows it: the fill of the pills slides over, the dial
turns, the name is pushed up. With "Reduce motion" (System Settings › Accessibility › Display), it fades instead.

The panel shows the workspaces with their windows where they are on the screen, all equally large. Each one keeps its place, whichever you're on. The
letter of the workspace that you're on is filled, the one of a workspace on another monitor has a frame. In the panel:
- Click a workspace, or type its key, to go there.
- Drag a window to another place, on its own workspace or on another one, like on [the map](#the-window-of-marspace): over a side of a window
  it goes there, over its middle the two trade places.
- The light at the top says whether all is fine. Click it to see what was checked. The switch turns MarSpace off and on.
- At the bottom: "Open" opens the window of MarSpace, "Search" (⌘K) goes to a window or a workspace or runs a command, "Menu Bar" is about the menu bar item, and the last button
  quits MarSpace.

It's never higher than the screen has under the menu bar: what doesn't fit scrolls. Escape goes back, and then closes it.

All the styles but "Workspace and apps", "Deck", "Map" and "System font" show a row of workspaces. The row works like the workspace
buttons of a bar: click a workspace to go there. A right click, or a click on the workspace that you're on, opens the
panel.

For these styles, "Menu Bar" in the panel also has the row, to customize it like a toolbar. Under it are all the workspaces, also the empty ones:
- Click a workspace to keep it in the row, or not any more. Drag it into the row to put it at its place.
- Drag a workspace within the row to reorder, and out of it (or ×) to remove it.
- The workspaces that you keep stay in the row also when they're empty, together with the workspace that you're on.
  Without them, the row shows every workspace with windows: "Automatic" goes back to that.
- In the panel, Option and the key of a workspace keeps it in the row too, or not any more.
- Turn off "Click goes to a workspace" to open the panel with every click.
- With more than one monitor, "Group by monitor" puts the workspaces of a monitor together: the pills are in a bay for
  each monitor.

On an empty workspace, the window that you left doesn't get what you type: it's on another workspace. Choose its app in the
Dock or with ⌘⇥, and you go there. Two things keep the keyboard: an app whose last window you just closed (⌘N opens the next
one), and a window in the full screen of macOS, as long as its monitor shows it.

Use a single macOS Space (one per monitor if "Displays have separate Spaces" is on) and let MarSpace do the rest. When
MarSpace quits, all windows are put back on screen.

MarSpace runs only once. Open it again, and the window of the one that runs comes. Open another copy, e.g. a newer one from its disk image, and after about 3 seconds it tells you which one is running: quit
that one first. (It waits that long because the other one could be quitting, and then it takes over.)

If MarSpace crashes, it starts again by itself, with your windows where they were. After the third crash within ten minutes it stays closed and asks you. It also stays closed when you quit it,
"Force Quit" included. While it runs, a second process of MarSpace is there for this: it sleeps.

macOS doesn't let a window go completely off screen: a line of one pixel of the hidden windows stays visible in a
bottom corner. Putting the Dock at the bottom (and hiding it automatically) makes it nearly invisible.

### Arrange your monitors so that hidden windows have room

Every monitor needs free space at its bottom right or bottom left corner (System Settings › Displays › Arrange…).
Otherwise, parts of hidden windows show up on another monitor.

![Bad: monitor 2 has no free bottom corner](./assets/monitor-arrangement-1-bad.svg)
![Good: every monitor has a free bottom corner](./assets/monitor-arrangement-1-good.svg)

![Bad: monitor 1 has no free bottom corner](./assets/monitor-arrangement-2-bad.svg)
![Good: every monitor has a free bottom corner](./assets/monitor-arrangement-2-good.svg)

### Mission Control

Mission Control shows windows too small when many of them sit in a corner. Turning on System Settings › Desktop & Dock
› Group windows by application helps.

### "Displays have separate Spaces"

macOS behaves better with this setting off (System Settings › Desktop & Dock; you need to log out and in again). With it
on, moving windows between monitors also moves them between Spaces, which the public APIs handle badly: focus can go to
the wrong window and things get slow.

| | Separate Spaces on | Separate Spaces off |
|---|---|---|
| A window across two monitors | No | Yes |
| Stability and speed | Focus and speed problems happen | Better |
| A monitor in macOS fullscreen | The other monitor still works | The other monitor is black |
| The menu bar | On every monitor | Only on the main monitor |

### Search

The action "Search for windows, workspaces and commands" (`marspace search`, ⌃⌥↩ in a new installation) opens the search over all
apps, without the window. It finds a window by its app and its title, and a workspace by its name and the apps on it. The arrow keys choose, ↩ goes
there, and Escape leaves everything as it was. A typo is forgiven from three letters on. Before you type anything, the windows are in the order in which you used them last: ↩ right away goes
back to the window before.

It also finds everything that a shortcut can do, with its keys: type "balance", "move left", "float" or "window to workspace t" if you forgot them. ↩ does it, for the
window that you were in. Before you type anything, the commands are below the windows, to look through.

### There and back with one shortcut

With **Again goes back** (Shortcuts, in the shortcuts of the
workspaces), pressing the shortcut of a workspace twice looks at it and comes back, like Hyprland's
`workspace_back_and_forth`. A single shortcut can do the same for one workspace (the action "Go to a workspace", with
**Again goes back**): a workspace for the things that you only look at for a moment, like a scratchpad.

## Multiple monitors

- All monitors share one pool of workspaces, and each monitor shows one of them
- Two monitors can't show the same workspace
- Every workspace belongs to a monitor: the one that you moved it to, else the main one

Going to a workspace shows it on its monitor and focuses it. To move it to another one, use the shortcut for the next or the
previous monitor, or drag it there on the map. "Bring a workspace to this monitor" moves it too.

**When you unplug a monitor**, its workspaces go to the main one, and you can use them there. When you plug it in again, they
return, and it shows the workspace that it showed before. (macOS sometimes connects the displays in several steps. If the monitor showed another
workspace with windows in one of them, that one stays.) The one that you're using then stays in front of you: if it belongs to that monitor,
it goes there with the focus. MarSpace knows the display itself, not its place: it can be left of the other one now, or the main one.

What you move to another monitor meanwhile stays there. When MarSpace itself is restarted, it doesn't know anymore what you moved: the
workspaces are on the main monitor then. To have a workspace always on the same monitor, assign it (Behavior › Monitors). An assignment wins
over a move, and once you remove it, the workspace goes back to the monitor where you had it.

The arrow shortcuts treat your monitors as one big screen: at the edge of a monitor, **Focus** goes on to the nearest
window of the next one, and **Move** takes the window along to the workspace shown there. Such a move makes no rule for
the app, unlike the shortcuts that move a window to a workspace or a monitor.

This fits the way most people use a second monitor: a few dedicated workspaces there (a browser, logs, a dashboard),
and everything else on the main monitor.

## Dialogs

Apps can tell macOS which of their windows are dialogs, but many don't, or get it wrong. MarSpace asks, and also guesses:
for example, a window without a fullscreen button is treated as a dialog (except in terminal apps). Dialogs float.

If a window floats or tiles when it shouldn't, add a window rule for its app (in Rules) that makes it
tiling or floating. A rule runs when a window opens, and when you leave a rule that you changed: then it
runs on the windows that are open too. Improvements to the guess are welcome: see `isDialogHeuristic` in the sources.

A dialog opens on the workspace of the window that it belongs to. When that workspace isn't shown, MarSpace goes there and
the dialog gets the focus, except while a fullscreen app is on the monitor that you're on or on the monitor of that
workspace: then the dialog waits. To let it always wait there, until you go to that workspace: Behavior ›
Focus, **Dialogs on other workspaces**. When you move a window to another workspace, its dialogs go along; a dialog that blocks its app (an alert, a
file picker) takes its window along. A window rule that moves the windows of an app to a workspace leaves its dialogs
where their window is. Apps don't tell the window of every dialog: one that looks like a window of its own opens where
you are.

## Shortcuts that repeat

A shortcut can run again and again while its keys are held, like a key that types (Hyprland's `binde`), with the key
repeat delay and rate of macOS (System Settings › Keyboard). Shortcuts that make the window bigger or smaller do so from
the start: hold them until the size is right. Any other shortcut can: click its key in Shortcuts, **Repeats
while held**.

## Shortcuts don't work?

Another app may take the same keys first: check tools that listen to global keys, like Karabiner-Elements, skhd or
Raycast.

## New versions

MarSpace asks GitHub for a new version after it starts and then once a day, and tells you once when there is one. In the panel of the menu bar
item, and under **Behavior** in the window, **Update and Restart** downloads it, checks that it's signed like the version you have, and starts MarSpace again as the
new one. Your windows, workspaces and layouts stay. Nothing is installed without your click, and if anything goes wrong, you keep the version you have.

The question says nothing about you or your Mac. Choose **Only when I ask** there if MarSpace shall not ask by itself.

## AI agents

AI agents such as Claude can look at your windows: which there are, in which app, on which workspace and monitor. They do it through the
[Model Context Protocol](https://modelcontextprotocol.io) (MCP), with `marspace mcp`, which their program starts itself.

1. In the window, under **Behavior**, set **What agents can do** to **Look**. At first it's **Nothing**, and agents are refused.
2. Tell the program of your agent about MarSpace. For Claude Code, **Copy the Command** beside the setting and run it once in a terminal:

   ```sh
   claude mcp add --scope user marspace -- /Applications/MarSpace.app/Contents/Helpers/marspace mcp
   ```

   Most others have a file for it:

   ```json
   {"mcpServers": {"marspace": {"command": "/Applications/MarSpace.app/Contents/Helpers/marspace", "args": ["mcp"]}}}
   ```

Then ask, for example: "Which windows are open on workspace 2?" or "Is there a terminal that I forgot on a hidden workspace?"

What you should know:

- An agent sees the titles of your windows, and the program that it runs in may send them to its maker. Titles are often the names of documents, web pages and mails.
- Agents only look. They can't move, resize, focus or close anything, and they can't run commands.
- The setting counts at once, also for an agent that is already connected.
- The setting is about what agents do through MCP. An agent that may run commands in a terminal can run `marspace` there, like you: what it may do in the terminal is
  up to its own program.
- An agent that waits costs nothing: between two questions, it isn't even connected to MarSpace.

## The command line

`marspace` controls MarSpace from scripts, with AeroSpace's commands: each one is documented in this folder
(`marspace-<command>.adoc`) and has `--help`. Its former name `aerospace` still works: the app has both. Scripts and other
clients can also talk to MarSpace directly: see the [socket protocol](../dev-docs/socket-protocol.adoc).
