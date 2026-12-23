# Automatic updates

Status: proposed (2026-12-23), waiting for the plan review.

MarSpace notices a new GitHub release, says so in its own UI, installs it on a click (or by itself if the user turned
that on) and relaunches.

## Recommendation: an updater of our own, not Sparkle

The one property that must hold is: **an update is accepted only if it satisfies the designated requirement of the
running app**. macOS keys the Accessibility permission to that requirement (bundle id, Apple anchor, the name of the
signing certificate, Apple's intermediate), and only the holder of the owner's private key can satisfy it. So this one
check is both the authentication of the download and the guarantee that the permission survives. It needs no new key, no
feed file and no third-party code, and it fits the strict memory safety of the package
(`SecStaticCodeCheckValidity` needs no `unsafe`).

**The alternative, Sparkle 2.11.1.** It compiles clean against Swift 6 with strict memory safety, its
`SPUUserDriver` is `@MainActor` and can draw our UI, and its installer is well tested (authorization for users who
can't write the app, translocation, deltas). Against it: it accepts an update when *either* the EdDSA signature *or* the
code signature matches (`SUUpdateValidator.validateUpdateForHost`), so a build signed by another identity with a good
EdDSA signature is installed and loses the permission, and no delegate can veto it; it adds a second private key that
must never be lost; it embeds a framework with a helper, an app and XPC services into an app of one binary; the plain SPM
debug binary doesn't even load without an extra rpath (`dyld: Library not loaded: @rpath/Sparkle.framework`); and we would
write the user driver and the delegate anyway.

## Who owns what

A new library target `AppUpdate` (Foundation, Security, `Common`) holds what the app and the release tool both need to
know. `AppBundle/update/` holds what needs the window manager.

| Knowledge | Owner |
|---|---|
| Where releases are, the name of the asset | `ReleaseFeed` (`AppUpdate`) |
| What a version is and which one is newer (`X.Y.Z` only) | `ReleaseVersion` (`AppUpdate`) |
| Which code may replace which (the requirement check) | `CodeIdentity` (`AppUpdate`) |
| Where the CLI is in the bundle | `BundleLayout` (`AppUpdate`) |
| Download, verify, stage, swap | `UpdateInstaller` (`AppUpdate`) |
| Whether this copy of MarSpace can update itself | `UpdateSupport`, decided once at launch |
| The state the UI shows, when to check, what a click does | `UpdateController` (`AppBundle`, `@MainActor @Observable`, one) |
| Whether now is a good moment | `installWait(_:for:)`, a pure function (`AppBundle`) |
| The relaunch | `Relaunch` (`AppUpdate`): the request and the waiting helper |
| The user's choice | `Settings.General.updates` |

The views read `UpdateController` and call `check()` and `install()`. The old and the new window and panel only show it.

## Data flow

```
 start, every 24 h, "Check now"
   └▶ ReleaseFeed: GET releases/latest ─▶ Release(version, asset url, size, page url)
        └▶ newer than the running version?
             └▶ download the DMG ─▶ verify the DMG against the requirement (before anything mounts it)
                  └▶ mount read-only, copy the app into a staging folder on the app's volume
                       └▶ verify the app (strict, all architectures, nested code); bundle version == release version
                            └▶ .ready
 click, or a quiet moment
   └▶ NSApp.terminate ─▶ termination handler (windows come on screen, as at every quit)
        └▶ verify the staged app again ─▶ renamex_np(RENAME_SWAP) staged <-> installed ─▶ start the helper ─▶ exit
             └▶ helper: waits for the old process to end ─▶ opens the app (without activating it)
                  └▶ startup restores workspaces and layouts (`WindowPlacementStore`), as after every restart
```

- **The swap is atomic.** At every instant `/Applications/MarSpace.app` is the whole old or the whole new app, also
  through a power loss. There is no moment without an app, and no installer script.
- **The swap comes after the termination handler**, not before: the windows are brought on screen through the
  accessibility API by a process whose code on disk hasn't changed yet.
- **The helper** is the app's own executable with a `--relaunch-after <pid>` argument, handled at the top of
  `initAppBundle()` before anything else. It only waits and calls `NSWorkspace.openApplication`. Tried with a test bundle:
  a plain `Process` child survives its parent and opens the swapped bundle.
- **One install path.** A quit of any kind (menu, logout, `kill`) with a staged update and the policy "install" swaps too,
  without relaunching: `enum QuitPurpose { case quit, relaunch }`.

## What the user sees

```swift
enum UpdateState {
    case idle(LastCheck)                // .never, .upToDate(at:)
    case checking
    case available(Release)             // found, not downloaded
    case downloading(Release, Double?)  // nil: size unknown
    case ready(StagedUpdate)
    case installing(StagedUpdate)
    case failed(UpdateFailure, Release?)
}
enum UpdateSupport {
    case installs(UpdateInstaller)
    case byHand(ByHandReason)   // .notWritable, .translocated, .readOnlyVolume
    case developmentBuild       // no bundle, the debug id, or a version that isn't X.Y.Z
}
```

Only `.installs` has an installer, so the other two can't reach `.downloading`. `.byHand` stops at `.available`, with a
button that opens the release page. `.developmentBuild` never asks the network and shows nothing. (A local build with
`MARKETING_VERSION=0.0.0-SNAPSHOT` is one: a release never overwrites the owner's own build of that kind.)

The UI part is one view, `UpdateRow` (text, button, progress), used by the menu panel (only when there is something to
say) and by Settings > General, which also has the picker and "Check now". It links to the release page for the notes.
The new window and panel (`window-architecture.md`) use `UpdateController` the same way; an update is not part of
`Health`. No notification and no new permission.

## Settings

One field: `Settings.General.updates: UpdatePolicy`.

| Case | Checks by itself | Downloads | Installs |
|---|---|---|---|
| `.manual` | no ("Check now" only) | on a click | on a click |
| `.notify` (default) | yes | on a click | on a click |
| `.install` | yes | at once | at a quiet moment, or at the next quit |

An enum, so that "install without checking" can't be written. Compiled to `Config.updatePolicy`, applied by diff; the
recorded result in `SettingsCharacterizationTest` changes deliberately. Nothing else is stored: no "last checked", no
"skipped version". A check happens at every start and then every 24 h, and the state is in memory.

## When it installs

`installWait(conditions, for: trigger) -> InstallWait?`, nil = now.

| Condition | Blocks a click | Blocks "install by itself" |
|---|---|---|
| A monitor shows a macOS fullscreen Space (`MonitorSpace`) | yes | yes |
| A window is dragged with the mouse | no | yes |
| Screen locked, displays asleep, session off the console (`WindowServerBlindness`) | no | yes |
| Input idle less than 120 s | no | yes |
| An app keeps the display awake (video, call, presentation: IOPM assertion) | no | yes |
| The settings window is open | no | yes |

- A click in a blocked moment does not install later by surprise: the row says why ("Leave the fullscreen app to
  install") and the button stays.
- "By itself" asks again every minute while it is `.ready`. 120 s: longer than a pause to read, short of the few minutes
  after which the screen may lock (a restart behind the lock sees no window). A lock in the 2 s of a relaunch is covered
  by the deferred restore of the trees.
- What a restart loses today, and so does an update: which workspace each monitor shows (except the focused one),
  MarSpace fullscreen, the binding mode. The known swap of two columns after a restart applies too. See "Decisions".

## The `aerospace` CLI

Today the zip has it in `bin/`, the user copies it onto `PATH` once, and it goes stale with the next app.

The release puts it into the bundle, `Contents/Helpers/aerospace`, sealed by the app's signature, so one check covers
both and an update replaces both at once. The user makes a symlink once (in the release notes and the guide):
`ln -sf /Applications/MarSpace.app/Contents/Helpers/aerospace ~/.local/bin/aerospace`. An update then needs nothing.
Someone who keeps a copy gets the CLI's existing version warning. The updater knows nothing about the CLI.

## Feed, privacy

The feed is the releases API: `GET https://api.github.com/repos/denizmaral/MarSpace/releases/latest`. It leaves out drafts
and prereleases, and there is no feed file that can disagree with the release.

Requests, all with an ephemeral `URLSession` (no cookies, no cache):
- that GET, once after each start and every 24 h while the policy checks, and on "Check now". Headers: `Accept`,
  `User-Agent: MarSpace` (set, because the default one carries the app's build and the OS version), `Accept-Language: en`
  (set, the default is the user's languages);
- the DMG of the release (https, GitHub redirects to its file host), once per new version.

Nothing about the user or the Mac is sent. GitHub sees the IP address and the time, as for any download. The limit of the
API without a login, 60 requests an hour, is far away. macOS itself may check certificates online when the new app starts.

## Releasing

One command, in Swift (an executable target `ReleaseTool` that imports `AppUpdate`, so the asset name, the bundle layout
and the requirement check exist once):

```
swift run -c release ReleaseTool publish --notes notes.md [--compatible-with /Applications/MarSpace.app]
```

It takes over `build-release.sh` and `script/validate-release-binaries.sh`, which are deleted (they need bash 5 and
swiftly, which the owner's Mac doesn't have, and a second release script beside them would know the build twice):

1. Refuses a dirty tree, a commit that isn't `origin/main`, a tag that exists, a version that isn't newer than the latest
   release.
2. Builds the CLI (universal) and the app (`xcodebuild`), puts the CLI into `Contents/Helpers`, signs inside out with a
   **secure timestamp** (`--timestamp`), so that the signature stays valid after the certificate expires (the current one:
   April 2027).
3. Validates what `validate-release-binaries.sh` validates today.
4. **Refuses a build that the installed MarSpace would not accept** (`--compatible-with`): the guard against a changed
   certificate or bundle id, before anyone has the release.
5. Makes `MarSpace-vX.Y.Z.dmg` and signs it with the app's identifier, so that the same requirement verifies it.
6. `gh release create vX.Y.Z --repo denizmaral/MarSpace --target <commit> --notes-file notes.md <dmg>`.

`publish --dry-run` stops before step 6. The version stays in `xcode/project.yml`, bumped in a pull request as today. The
first release with the updater is installed by hand, like every release so far.

**Signing key.** No new one. The key that exists is now the only way to ship an update that keeps the permission: back up
certificate and private key once, `security export -k login.keychain-db -t identities -f pkcs12 -o
marspace-signing.p12` (asks for a password), and keep the file and the password outside the Mac.

**Changing the identity** (e.g. to a Developer ID) makes the old app refuse the new one, and macOS ask for the permission
again. So decide about it before the first release with the updater.

## Failure cases

| Case | What happens |
|---|---|
| Offline, HTTP error, rate limit, unknown JSON | `.failed` after "Check now"; a check by itself stays quiet, logs, and tries again in 24 h |
| No DMG asset in the release | `.failed`: "install by hand" with the release page |
| Declared size over 100 MB (releases are 9 MB), or more or fewer bytes than declared | download canceled, file removed |
| DMG or app signed differently, damaged, or tampered with | nothing is mounted or swapped; `.failed(.wrongSigner)`; error log with the status of the check |
| Bundle version not the release's, or not newer | refused, so a feed can't bring back an old release |
| Disk full, mount or copy fails | staging folder removed, installed app untouched |
| Staged folder purged before the install | the second verification fails, download again |
| App folder not writable, translocated, on a read-only volume | `.byHand`, decided before any download |
| Swap fails | the old app stays; the helper opens it with `--update-failed`, the row says so |
| Power loss at any point | whole old or whole new app; a left-over staging folder is in the temporary folder, which macOS empties |
| The new version crashes at its start | install an older release by hand. No automatic rollback |
| MarSpace quits while downloading | nothing was changed; the next start checks again |
| The certificate is renewed with another name | the release tool refuses (step 4) |

## Instrumentation

A log category `update`, and a signpost around each step:

| Step | Logged | Error when |
|---|---|---|
| check | duration, HTTP status, version found | it takes more than 30 s (the request's timeout) |
| download | bytes, duration, footprint | size mismatch, or over 100 MB |
| verify (DMG, app) | duration, status | over 2 s (the app of 0.0.7 takes 82 ms) |
| mount and copy | duration, bytes | over 10 s |
| swap | duration | over 1 s (it is one rename), or it fails |
| relaunch | the new process logs the version it came from and the time since the swap | — |

## Tests

Each fails without its code. The network, the idle time and the swap's target are parameters; the signatures in the tests
are ad hoc, with a requirement given to the check.

| Test | Shows |
|---|---|
| `ReleaseVersionTest` | 0.0.10 is newer than 0.0.9; `0.0.0-SNAPSHOT`, `v1`, empty don't parse |
| `ReleaseFeedTest` | a recorded API answer gives version and asset; no asset, a draft-like or broken answer is a typed failure; the request has exactly the three headers |
| `CodeIdentityTest` | a signed bundle passes its requirement; another identifier, a changed resource, a changed helper in `Contents/Helpers` fail; unsigned fails |
| `UpdateInstallerTest` | from a local DMG: stages the app; a wrong DMG is never mounted; an older or mismatching version is refused; the swap exchanges the two folders; a failing swap leaves the installed one; a purged stage is reported |
| `UpdateSupportTest` | each reason: no bundle, debug id, snapshot version, not writable, translocated, read-only |
| `UpdateControllerTest` | with a fake feed: every policy to its end state; a click in `.notify` downloads and installs; `.manual` never asks by itself; `.byHand` never downloads; a failed check by itself is quiet |
| `InstallWaitTest` | one test per condition and trigger |
| `RelaunchTest` | the arguments round-trip; the helper opens only after the process has ended |
| `TerminationTest` | the swap happens after the windows are on screen, with `.quit` and `.relaunch` |
| `SettingsDecodingTest`, `SettingsCharacterizationTest` | old settings load with `.notify`; the compiled policy |

## To check live, before the first release with the updater

Two releases signed with the real certificate, served from a test feed (a parameter of `ReleaseFeed`, not a setting), in a
copy of the app with the owner's agreement:

1. The DMG signed with the app's identifier passes the installed app's requirement (tried only ad hoc so far).
2. After the update the Accessibility permission is still granted, without a prompt.
3. macOS does not block the swap ("App Management"): an app may update itself when the team is the same.
4. No Gatekeeper dialog at the relaunch (the download carries no quarantine attribute).
5. "Open at login" still works after an update and a reboot.
6. Windows, workspaces and layouts are as before; what moves on screen during the 2 s.
7. A user who can't write `/Applications` gets `.byHand`.
8. A timestamped signature is made by `codesign --timestamp` with this certificate.

## Decisions for the owner

1. **Own updater or Sparkle.** Recommended: own (above).
2. **Default of the policy.** Recommended: `.notify`: one request a day to GitHub without asking first, nothing is
   installed without a click.
3. **Developer ID and notarization.** The app is not notarized (`spctl`: rejected), so each first install needs "Open
   Anyway". Recommended: if a paid developer membership is there or wanted, switch before the first release with the
   updater, in the release tool. Later costs every user the permission once.
4. **The release tool replaces `build-release.sh`.** Recommended: yes.
5. **A dot on the menu bar item when an update waits.** Without it, only who opens the panel or the settings sees it.
   Recommended: with the new menu bar styles, not in this change.
6. **Remember the shown workspace of each monitor across restarts** (`WindowPlacementStore`). Recommended: yes, as its own
   change before "install by itself" is offered.
