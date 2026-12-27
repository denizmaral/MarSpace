# The start of MarSpace, only one of it, and its restart after a crash

## The order of the start

`initAppBundle()` does this one after the other, before its task. AppKit starts the menu bar item without waiting for that task.

1. `SingleJob`: a process with one job does it and ends
2. the role of the process: before it, `die` would tell the user nothing
3. the arguments: `--help` and a wrong one end the process here
4. the lock (`SingleInstance`)
5. the watching process (`CrashWatch`), not in debug builds
6. the task with everything else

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

## The restart after a crash

A crash runs no code of MarSpace anymore: the windows of the workspaces that aren't shown stay one pixel in the corner until MarSpace starts again. So MarSpace starts its own binary for one more job
(`WatchRequest`), which sleeps until MarSpace ends and opens it again after a crash.

- **No launchd agent.** `KeepAlive` implies `RunAtLoad`: MarSpace would start at every login. `register` starts a second copy at once and `unregister` kills the one that runs. A MarSpace that is opened by hand or by the updater isn't
  the job of launchd, so it wouldn't be watched. And launchd never gives up, nor says anything.
- **No signal handler in MarSpace:** it would run in the process that has just broken.
- **What a crash is, the kernel says** (`ProcessEnd.of`, `NOTE_EXITSTATUS`): one of the signals for which sigaction(2) says "create core image", without SIGQUIT. Everything else leaves MarSpace closed, also `kill -9` and "Force Quit".
- **Not to know isn't an end** (`ProcessEnd.Answer`). If the kernel refuses the question, or MarSpace had already ended, the watching process says so in the log at once and ends: it can't do its job. The updater's helper asks the
  same question, and has to open MarSpace in any case. It looks every 100 ms then whether MarSpace is still its parent: a new one that comes too early is refused by the lock, and none would be left.
- **A quit ends the watching process as its first step**, by a signal. A message could fail, and be the reason that the windows don't come back. With an update it ends last, once the process of the updater has started.
- **The third crash within ten minutes is the last** (`CrashRecord`). The numbers are a choice, not measured. The known crashes had a trigger that can still be there after the restart (the mouse over a button) or come
  now and then (an app quits). The crashes are recorded before MarSpace is opened. If that fails, there is no restart, since nothing would end the restarts.
- **When it gives up, it asks:** an alert with "Start MarSpace". Also if macOS doesn't open MarSpace. Not if the app is gone. If macOS refuses after the click too, a last alert says it, without the button.
- **The record** is `<app id>.crashes.json` in the folder of the settings: the debug app has the same folder, isn't watched, and finds no record of its own.
- **After the restart** a line in the log (category `crash`) says the signal and how long the user was without MarSpace. A notification tells it, but only if notifications are allowed already.
- **Each outcome is in the log** (category `crash`): how MarSpace ended, that macOS was asked to open it and how long that took, what the user answered, and as an error everything that kept MarSpace closed. The end of
  the watching process is there when it happens: as a notice after SIGTERM (a quit, `killall MarSpace`), otherwise as an error, since a crash after it goes unnoticed. `/usr/bin/log show --last 30m --predicate 'subsystem == "<app id>" AND category == "crash"'` shows them.
- **It costs** 2.5 MB of memory and no CPU time while it sleeps, and 0.4 ms at the start (3.3 ms at most, 30 starts; both of a debug build, 2026-12-27).

Decided by the owner (2026-12-27): closed after "Force Quit", the numbers, the notification only if allowed, and no switch for all this in the settings.

Not covered: a crash in the first moments, before the watching process is ready, and a MarSpace that hangs.

## To check live, before the release with it

With the user at the Mac, in this order, about 7 minutes for 1 to 6. The times are expected, not measured: the log has the measured ones. It needs:
- this version as the installed app, once signed with the real certificate, and the permission granted;
- another copy of MarSpace in another folder, e.g. on its disk image;
- windows on at least two workspaces, so that some are hidden. `marspace list-windows --all` and `marspace list-workspaces --focused` before and after 3, 4 and 5 say whether something moved.

4 and 5 crash MarSpace on purpose. **Whoever does the check runs these commands only once the user has said yes to them**, at a moment at which nothing is at stake. The shell needs no focus: the user goes on working and watches.
`pgrep -x MarSpace` shows two numbers from now on: MarSpace is the older one (`pgrep -o -x MarSpace`), the other one watches it.

| # | Seconds | What is done | What the user sees |
|---|---|---|---|
| 1 | 20 | **The same app twice:** `open -n /Applications/MarSpace.app` | Nothing for about 3 s, then the window of MarSpace comes to the front. One item in the menu bar all the time. A shortcut still works. `pgrep` shows the same two numbers |
| 2 | 30 | **Another copy:** the user opens it in Finder | Nothing for about 3 s, then an alert: which version is running, and from where. "OK" closes it. Nothing else changes |
| 3 | 20 | **A restart by a script:** `killall MarSpace; open -n /Applications/MarSpace.app` | The windows of all workspaces come on the screen. Within about 4 s MarSpace is there again, and the windows are on their workspaces |
| 4 | 60 | **A crash, after the yes:** `kill -SEGV $(pgrep -o -x MarSpace)` | The menu bar item goes and comes back after a second or two. The same workspaces, layouts and focus, no question for the permission, shortcuts work. A notification, if they are allowed. macOS shows its own dialog about the crash too, unless that is turned off (`defaults read com.apple.CrashReporter DialogType` says `none`): "Ignore" closes it, "Reopen" only shows the window of MarSpace |
| 5 | 90 | **Two more crashes, after the yes**, within ten minutes of 4: the same command, and once more when MarSpace is back | After the first one MarSpace comes back. After the second one it doesn't: an alert says that it crashed 3 times, and doesn't take the keyboard from the app in front. The hidden windows stay in the corner. "Start MarSpace" brings everything back |
| 6 | 150 | **It stays closed when the user ends it**, four times, and opened again after each: "Quit" in the panel; ⌘Q in its window; `killall MarSpace`; "Force Quit" in Activity Monitor (the process with more memory) | It's gone, and still is after 5 s (`pgrep` shows nothing). The windows come on the screen, but not after "Force Quit": there the hidden ones stay in the corner until MarSpace is opened |

Later, each when it comes anyway:

| # | Seconds | When | What is looked at |
|---|---|---|---|
| 7 | 60 | After the next login, with "Open at login" on, and the yes of the user | 4 once more. A MarSpace that launchd started ends with its process group, and the watching process must not end with it |
| 8 | 30 | An update, together with the live checks of the updater | MarSpace comes back once, as the new version, and `pgrep` shows two numbers |
| 9 | 10 | After a day | `footprint $(pgrep -n -x MarSpace)` and the CPU time of that process in `ps`. The user sees nothing |

After each one the log has the outcome and the times (categories `start` and `crash`). An error is expected there only for the crashes of 4, 5 and 7.
