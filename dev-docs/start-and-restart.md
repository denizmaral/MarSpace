# The start of MarSpace, and only one of it

## The order of the start

`initAppBundle()` does this one after the other, before its task. AppKit starts the menu bar item without waiting for that task.

1. `SingleJob`: a process with one job does it and ends
2. the role of the process: before it, `die` would tell the user nothing
3. the arguments: `--help` and a wrong one end the process here
4. the lock (`SingleInstance`)
5. the task with everything else

## Only one MarSpace

macOS starts the same app only once if it's opened in the usual way. Tried with windowless stand-ins (macOS 27.2, 2026-12-27): another copy with the same id, `open -n` and the binary itself each start a second one. Both would
move the windows, and the second one takes the path of the socket.

- **The one that runs wins:** it has the windows and the commands that are under way.
- **A lock of the kernel** (`fcntl`) on `<app id>.lock` in the folder of the settings (`AppFolder`). No question to the socket: that exists only once the permission is given, a MarSpace that hangs doesn't answer, and two that
  start together both find nobody. The kernel gives the lock back however the process ended, and names the holder (300 of 300 trials each), so nothing stale is read. With the app id, since the debug app runs beside the
  release on purpose. Not in `/tmp` or the caches, which macOS empties.
- **One that is quitting is waited for**, 3 s: `terminationTimeout` for the windows and a second for the settings and an update (measured once, 2026-12-27: 184 ms for a whole quit with
  an update; 1 ms to remove an update that wasn't asked for; saving the settings isn't measured yet, it logs its time). A script that restarts MarSpace doesn't wait, and one has to be there in the end.
- **So every refused copy waits, also when the other one isn't quitting.** The two can't be told apart safely. The one that quits could mark it with a second lock, but only once it has begun: a `kill` or a "Quit" that it hasn't
  taken yet, because it's busy, can't be seen from outside. To wait in vain costs 3 s of somebody who opens a second copy. To be wrong the other way leaves the user without MarSpace.
- **The refused copy** (`RefusedCopy`) ends with exit code 2 and says on the standard error output which process runs.
  - The same app: it asks macOS to open the running one, which shows its window. macOS chose the running one in 7 of 7 trials, and answered after 12 to 22 ms. The refused copy ends after 5 s in any case.
  - Another copy: an alert says which version runs, and from where. Somebody who opens a newer one from the disk image would otherwise take the window of the old one for it.
- **Each outcome is in the log** (category `start`): who runs, how long it was waited for, how long macOS took to open it, and as an error what kept the user from being led there.
- **Without a lock** (a folder that can't be written, or macOS doesn't say who has it) MarSpace runs, with an error in the log. Better a MarSpace that might be two than none.
- A 0.0.8 or older that still runs has no lock, so it isn't noticed.

## To check live, before the release with it

With the user, about 3 minutes. It needs the installed release of this version, and any other copy of MarSpace in another folder, e.g. on its disk image.

1. **The same app twice.** Run `open -n /Applications/MarSpace.app`. After about 3 s the window of MarSpace comes. There is one item in the menu bar all the time, `pgrep -x MarSpace` shows as many processes as before, and a shortcut
   still works.
2. **Another copy.** Open the other copy in Finder. After about 3 s an alert says which version is running, and from where. "OK" closes it, nothing else changes, and the first MarSpace still answers `marspace list-workspaces --focused`.
3. **A restart by a script.** Run `killall MarSpace; open -n /Applications/MarSpace.app`. The windows come back on the screen, and then MarSpace is there again with the windows on their workspaces.
