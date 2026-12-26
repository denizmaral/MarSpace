<img src="./resources/Assets.xcassets/AppIcon.appiconset/icon_512.png" width="160" align="right" alt="MarSpace icon">

# MarSpace

MarSpace is a tiling window manager for macOS. Windows are laid out side by side automatically, and you move between
them and between workspaces with the keyboard, or just by moving the mouse.

MarSpace is built on [AeroSpace](https://github.com/nikitabobko/AeroSpace) by Nikita Bobko and its contributors
(MIT license, see [LICENSE.txt](./LICENSE.txt)). It keeps AeroSpace's tree of windows, its emulated workspaces (no
need to disable SIP) and its `marspace` CLI, and replaces the config file with a window: a live map of your workspaces, with the settings beside it.

![MarSpace: three windows in a dwindle layout, the focused one with a gradient border, and the menu bar panel with the workspaces and their windows](./docs/screenshots/desktop.png)

## Highlights

- **A map of your workspaces.** All workspaces with their real windows, live. Click one to come closer, drag a window to
  another one or to another place, and ⌘K finds every window, workspace, shortcut and setting.
- **No config file.** Shortcuts, rules, workspaces, gaps, the focus border and automation are edited in the same window.
  Changes apply right away, and invalid ones are shown where they are and left out until they're fixed.
- **Shortcuts on a drawing of your keyboard.** Hold the modifier keys and see what each key does, with the labels of your
  keyboard layout (QWERTY, QWERTZ, AZERTY, Dvorak, …). Click a key to change it. What it does is picked in
  a search over all actions; any `marspace` command is still possible as a custom one.
- **One rule for all workspace shortcuts.** For example ⌃⌥ plus the workspace's key goes there, ⌃⌥⇧ moves the window
  there, for every workspace named with one key.
- **Window rules with an app picker.** For example "Terminal opens a window: move it to workspace T", or "Zen opens a
  window: enter macOS fullscreen".
- **Dwindle and balanced placement.** A new window splits the focused or the largest window, like Hyprland.
- **Tiling, scrolling or floating**, for each workspace. Scrolling puts the windows into columns on a strip that is longer than the screen, and it
  slides to the one that you go to, with the keyboard or with two fingers. The columns can keep their widths, with the focused one in the middle.
- **Focus border.** A solid or gradient border around the focused window, following its real frame, also when an app
  refuses to shrink to its tile.
- **Focus follows the mouse.** It also works where windows overlap and when the focus changed by the keyboard, and it
  doesn't hide a focused floating window behind the tiled window under it.
- **Windows stay where they belong.** After a restart of MarSpace, windows return to their workspaces and to their
  places in the layout. After fullscreen, minimize or hide, they return to their place too. When you plug a monitor in again, its
  workspaces go back to it.
- **Dialogs open where their window is**, and MarSpace takes you there, or lets them wait there by a setting.
- **Menu bar panel** with every workspace and its windows where they are: click one to go there, drag a window to move it.
- **Updates with one click.** MarSpace asks GitHub for a new version once a day, or only when you ask. Your windows stay where they are.
- **Fast and light.** Only changed window frames are sent to apps, the window gives most of its memory back when it's closed, and
  the settings file is checksummed, written atomically and backed up.

![Windows open and find their places, the keyboard goes to them and moves them, shows other workspaces, and slides along columns that are wider than the screen](./docs/screenshots/desktop.gif)

## The window

Open it from the menu bar panel, or open MarSpace again while it runs.

| | |
|---|---|
| ![The map: two monitors, their workspaces with their windows, and the empty workspaces below](./docs/screenshots/window-map.png) | ![Shortcuts: a drawn Swiss German keyboard, with what each key does together with Control and Option](./docs/screenshots/window-shortcuts.png) |
| **Workspaces**, with their windows as they are now | **Shortcuts**, on a drawing of your keyboard |
| ![Rules: what happens when a window of an app opens, and when something changes](./docs/screenshots/window-rules.png) | ![Look: a workspace from close by, with the sliders for the gaps and the border of the focused window](./docs/screenshots/window-look.png) |
| **Rules**, for the windows of an app and for what happens by itself | **Look**: gaps and the focus border, on your own windows |
| ![A workspace from close by: columns that go on beyond the edges of the screen, with its layout, its monitor and its shortcuts](./docs/screenshots/window-scrolling.png) | ![The search: "terminla" finds two windows of Terminal, the rule of the app and the workspace that it's on](./docs/screenshots/window-search.png) |
| **A workspace from close by**: tiling, scrolling or floating | **Search** with ⌘K, also with a typo |

[How MarSpace works](./docs/guide.md) explains the tree of windows, the layouts, the workspaces and multiple monitors.

## Installing

MarSpace needs macOS 26 or later.

1. Download the disk image of the [latest release](https://github.com/denizmaral/MarSpace/releases/latest), open it, and drag
   `MarSpace.app` to your Applications folder before you start it: from the disk image it can't update itself.
2. The app isn't notarized by Apple, so macOS blocks the first launch. Open it once, then choose **Open Anyway** in System Settings ›
   Privacy & Security.
3. MarSpace asks for the permission to move windows, and on macOS 27.3 or later it tells you how to give it: in System Settings ›
   Privacy & Security › System & App Protection Override, for all apps.

The `marspace` CLI is in the app. To use it, link it into a folder in your `PATH`, for example:

```
ln -sf /Applications/MarSpace.app/Contents/Helpers/marspace /usr/local/bin/marspace
```

## Building

With Xcode and Swift 6.4:

```
swift run -c release ReleaseTool build --codesign-identity <your code signing identity>
```

This builds `.release/MarSpace.app`: move it to `/Applications`. See [dev-docs/development.md](./dev-docs/development.md) for the
development setup.

## Compatibility

MarSpace has its own bundle id (`com.denizmaral.MarSpace`). Its CLI is `marspace`, with AeroSpace's commands. The app also has it under its
former name, AeroSpace's: scripts that call `aerospace` keep working with `Contents/Helpers/aerospace`. AeroSpace's own CLI doesn't reach
MarSpace. Every command is documented in [docs](./docs) (`marspace-<command>.adoc`) and has `--help`. Don't run
MarSpace and AeroSpace at the same time.

## Contributing

Bug reports, ideas and pull requests are welcome: see [CONTRIBUTING.md](./CONTRIBUTING.md).

## Credits and license

MarSpace is MIT licensed, like AeroSpace, on which it is based. Thanks to Nikita Bobko and all contributors of
[AeroSpace](https://github.com/nikitabobko/AeroSpace).
