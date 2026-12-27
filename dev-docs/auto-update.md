# Automatic updates

Status: approved (2026-12-23, after two plan reviews), with the owner's decisions below; signing with Developer ID and
notarization were added after the approval (decision 4). Parts 1 and 2 are implemented; "Built otherwise" says where part 2 isn't what was approved.

MarSpace notices a new GitHub release, tells the user, installs it on a click (or by itself if the user turned that on)
and relaunches.

## Recommendation: an updater of our own, not Sparkle

**An update is accepted only if it satisfies the designated requirement of the running app.** macOS keys the
Accessibility permission to that requirement (for a Developer ID signature: bundle id, Apple anchor, Developer ID
intermediate and leaf, team), and only the holder of a Developer ID key of the owner's team can satisfy it. So one check authenticates the download and
keeps what the permission is keyed to. No new key, no feed file, no third-party code; one `unsafe` call, `renamex_np`.

The alternative, Sparkle 2.11.1, compiles clean under strict memory safety, has a `@MainActor` user driver and a well
tested installer. But it accepts an update when *either* the EdDSA signature *or* the code signature matches
(`SUUpdateValidator`), and no delegate can veto that, so a build signed by another identity is installed. It also adds a
second private key, a framework with helpers, and an rpath without which the plain SPM binary doesn't load.

## Who owns what

A library target `AppUpdate` (Foundation, Security, `Common`) holds what the app and the release tool both know.

| Knowledge | Owner |
|---|---|
| Where releases are, the name of the asset and what it says | `ReleaseFeed` (`AppUpdate`) |
| What a version is, which one is newer (`X.Y.Z` only) | `ReleaseVersion` (`AppUpdate`) |
| Which code may replace which | `CodeIdentity` (`AppUpdate`) |
| Download, verify, stage, swap | `UpdateInstaller` (`AppUpdate`), with `ReleaseAsset.download` and `DiskImage`, which the release tool uses too |
| Where the CLI is in the bundle | a constant in `Common` (the release tool puts it there, the CLI's messages name it) |
| What a process with only one job does | `SingleJob` (`AppBundle`), see "Relaunch" |
| Whether this copy can update itself | `UpdateSupport`, decided once at launch |
| The state, when to check, what a click does, what happens at exit | `UpdateController` (`AppBundle`, `@MainActor @Observable`, one) |
| Whether now is a good moment | `InstallWait` |
| The user's choice | `Settings.General.updates` |

## Data flow

```
 check ─▶ ReleaseFeed: GET releases/latest ─▶ Release(version, asset url, size, minimum macOS, page url)
   newer, and the running macOS is enough
     └▶ download the DMG ─▶ verify the DMG against the requirement (before anything mounts it)
          └▶ mount read-only, copy the app into a staging folder on the app's volume
               └▶ verify the app (strict, all architectures, nested code); version == release; LSMinimumSystemVersion
                    └▶ .ready
 click, or a quiet moment ─▶ .installing ─▶ NSApp.terminate
   └▶ runTerminationHandlerOnce: beforeTermination() (windows come on screen), then UpdateController's exit action:
        verify the staged app again ─▶ renamex_np(RENAME_SWAP) ─▶ start the helper from the swapped-out (old) bundle
          └▶ helper: waits for the old process ─▶ opens the new app
                opened: deletes the old bundle
                refused: swaps back, opens the old app with --update-failed, deletes the new bundle
        verification or swap failed ─▶ start the helper from the installed (old) bundle
          └▶ helper: waits for the old process ─▶ opens it with --update-failed
```

- **The swap is atomic:** `/Applications/MarSpace.app` is always one whole app, also through a power loss.
- **The minimum macOS** (owned by `MACOS_MIN_DEPLOYMENT_TARGET` in `generate.sh`) is in the asset name,
  `MarSpace-vX.Y.Z-macosA.B.dmg`, which the release tool takes from the built app's `LSMinimumSystemVersion`. A release
  that needs a newer macOS is never downloaded. The staged bundle's value is compared again (the sealed truth). Installed
  versions parse this name, so its format is frozen.

## Exit and relaunch

One question, asked by `runTerminationHandlerOnce()` after `beforeTermination()` (`UpdateController.act(atExitWith:)`):

```swift
enum ExitAction { case nothing, discard(StagedUpdate), swapAndRelaunch(StagedUpdate) }
// .installing → .swapAndRelaunch; .ready → .discard, the user didn't click yet; everything else → .nothing
```

`die()` calls `beforeTermination()` directly, so a crash never swaps. Part 4 adds `.swap` (a quit with the policy "install"), which deletes the
swapped-out bundle itself.

MarSpace starts its own binary for three jobs, dispatched on the first line of `initAppBundle()`. The third, the watching process, is in `start-and-restart.md`:

```swift
enum SingleJob { case answerPermission, relaunch(RelaunchRequest), watch(WatchRequest) }  // SingleJob(arguments:)?.run(), which never returns

struct RelaunchRequest: Codable { let parent: pid_t; let app: URL; let options: LaunchOptions; let outcome: Outcome }
enum Outcome { case swapped(SwappedUpdate), notSwapped(ReleaseVersion) }
struct LaunchOptions { var isReadOnly: Bool }                        // a part of ServerArgs
```

The request is JSON in one argument: the version that writes it is the one that reads it.

- **The helper is old code**, started from the swapped-out bundle. A future release need not understand the arguments, and
  a new app that macOS refuses to open doesn't take the helper with it. It doesn't notice an
  app that opens and then crashes: the watching process of that app does.
- **During an update the watching process ends last**, once the helper has started. Until then it brings back what is in the place of the app if MarSpace crashes.
- **The old process has usually ended before the helper watches it** (seen in the test below: no exit event ever comes).
  The kernel then answers "no such process", and the helper goes on at once (`ProcessEnd.of`). After any other error it looks itself until MarSpace has ended.
- **The user's launch options survive** (`--read-only` stays read-only), as the typed `LaunchOptions` of `ServerArgs`, not
  as the old process's argument list. **Their flags are frozen, like the asset name:** `initServerArgs` exits on a flag it
  doesn't know, macOS still reports such an app as opened, and the helper would delete the old bundle with nothing running.
  `--update-failed <version>` is no launch option: the helper adds it only when it reopens the old app, so it is never passed on.
- **The helper survives the job of its parent**, which matters for a MarSpace that was started at login. Tried with a
  throwaway launchd job: a child in the parent's process group (plain `posix_spawn`) is killed when the parent ends;
  Foundation's `Process`, which gives the child a group of its own, survives, as `setsid` does. So `Process` it is, and a
  test holds the child to its own group.
- Tried with a test bundle: the helper run from the swapped-out bundle; a new app with `LSMinimumSystemVersion` 99
  (`NSCocoaErrorDomain` 256), swapped back and the old one reopened with its arguments.

## What the user sees

```swift
enum UpdateState {
    case idle(LastCheck)
    case checking
    case available(Release)
    case downloading(Release, progress: Double)
    case ready(StagedUpdate)
    case installing(StagedUpdate)
    case failed(UpdateFailure, ReleaseVersion)
}
enum LastCheck { case never, upToDate(Date), failed(ReleaseFeedError, Date), needsNewerMacOS(ReleaseVersion, MacOSVersion) }
enum UpdateFailure { case install(InstallFailure), cameBack }   // cameBack: from --update-failed
enum UpdateSupport {
    case installs(UpdateInstaller, current: ReleaseVersion)
    case byHand(ByHandReason, current: ReleaseVersion)   // .notWritable, .readOnlyVolume: stops at .available, leads to the release page
    case developmentBuild       // no bundle, debug id, or a version that isn't X.Y.Z: never asks the network
}
```

- **One click does all of it** ("Update and Restart"): it downloads, checks and restarts. If a fullscreen Space is shown when the download is done, it stops at
  `.ready` and waits for another click.
- One view, `UpdateRow`: in the menu panel only when a release waits or an install failed, and in the window under Behavior,
  which also shows the last check (also a failed one), the picker and "Check now". The new window and panel use
  `UpdateController` the same way.
- **A system notification once per new version**, for the policies that check by themselves, so that someone who never
  opens the panel hears of it. The permission is asked for when there is first something to say; a click on it opens the
  window at the row. The notified version is kept in the user defaults (state, not a setting), once macOS has taken the notification.

## Settings and checking

`Settings.General.updates: UpdatePolicy`, an enum, so that "install without checking" can't be written:

| Case | Checks by itself | Downloads | Installs |
|---|---|---|---|
| `.manual` | no | on a click | on a click |
| `.notify` (default) | yes | on a click | on a click |
| `.install` (part 4) | yes | at once | at a quiet moment, or at the next quit |

Compiled to `Config.updatePolicy`, applied by diff. A check by itself runs after each start and then every 24 h. It
**waits for the network** (`waitsForConnectivity`, so "Open at login" before the network is up loses nothing), and a
failed one is retried after 1 h (shorter than a day's session; 1 request an hour is far within GitHub's 60). A release
that was refused after its download isn't fetched again by itself in that run.

**`.checking` is only "Check now".** A check by itself leaves the state as it is (the last result) until it has an answer:
it may wait for hours, and URLSession tells when a task starts to wait
(`URLSessionTaskDelegate.urlSession(_:taskIsWaitingForConnectivity:)`, once per task) but not when its request then goes
out. The logged duration is that of `URLSessionTaskTransactionMetrics`, `requestStartDate` to `responseEndDate`; the waiting
signal only marks that the check waited. "Check now" cancels a check by itself and sends its own, which doesn't wait:
offline, it fails at once. A failed one leaves a check by itself waiting or scheduled, if the policy has them: it is
started anew, so one click while offline doesn't cost the wait that covers "Open at login".

## When it installs

`InstallWait(showsFullscreenSpace:)`, nil = now. Part 2 has it for the click; part 4 adds the trigger "by itself" and its conditions.

| Condition | Blocks a click | Blocks "by itself" |
|---|---|---|
| A monitor shows a macOS fullscreen Space (`MonitorSpace`) | yes | yes |
| A window is dragged with the mouse | no | yes |
| `WindowServerBlindness`: locked, displays asleep, session off the console | no | yes |
| Input idle for less than half the display sleep time | no | yes |
| An app keeps the display awake (video, call: IOPM assertion) | no | yes |
| The window of MarSpace is open | no | yes |

- A blocked click doesn't install later by surprise: the row says why, the button stays.
- **The idle time follows the Mac.** The display's sleep time is read with `IOPMGetAggressiveness(kPMMinutesToDim)` (public;
  10 on this Mac on power, as `pmset` says; on battery, 2 min here, it is not tried). Half of it: the user has left, and
  as long again remains before the display sleeps and blocks. Never sleeping: 5 min
  (`idleWhenTheDisplayNeverSleeps`, half of the 10 min above). The next look is scheduled for when the idle time would be
  reached, not polled.
- After part 3 a relaunch still loses MarSpace fullscreen and the binding mode.

## The `marspace` CLI

The release puts it into the bundle, `Contents/Helpers/marspace`, sealed by the app's signature; an update replaces both
at once. The user links it once: `ln -sf /Applications/MarSpace.app/Contents/Helpers/marspace <where the copy is>`.
`Contents/Helpers/aerospace`, its former name, is a link to it (`formerCliPathInBundle`): the links that users made before lead there, and an update must not break them.

Who keeps the copy that the release notes told them to make: it goes stale at the first update. While
`SOCKET_PROTOCOL_VERSION` is equal, commands work, and the warning appears only with `--version` or when a command fails.
After a change of the protocol the CLI refuses everything. From part 1 on, the CLI's messages (both version warnings and
the protocol error) name the link, if the app that is running has the CLI in its bundle, so the link always leads somewhere. A copy of 0.0.7 or older prints its old texts whatever we change, so only the release
notes of part 1 reach it: they say to replace the copy by the link.

## Privacy

- `GET https://api.github.com/repos/denizmaral/MarSpace/releases/latest` (drafts and prereleases are left out): after each
  start, every 24 h, the retry, and "Check now". Headers: `Accept`, `User-Agent: MarSpace` (the default carries the app's
  build and the OS version), `Accept-Language: en` (the default is the user's languages). Ephemeral session: no cookies,
  no cache.
- The DMG (https, GitHub redirects to its file host), once per new version.

Nothing about the user or the Mac is sent; GitHub sees the IP address and the time.

## Releasing

A Swift executable target `ReleaseTool` that imports `AppUpdate`:

```
swift run -c release ReleaseTool build [--codesign-identity <id>] [--build-version <v>]     # .release/
swift run -c release ReleaseTool publish --notes notes.md --codesign-identity <id> (--notary-profile <name> | --not-notarized)
                                         [--dry-run | --prerelease] [--accept-changed-signing-identity]
```

`build` carries every step of the former `build-release.sh` and `validate-release-binaries.sh`, with any identity:

1. `./generate.sh`, then refuse uncommitted files. `generate.sh` needs bash 5 and swiftly.
2. Version from `xcode/project.yml`; the build-info file (version, commit).
3. CLI: universal, warnings as errors, build info linked in. App: `xcodebuild clean build`, log kept.
4. Fresh `.release/`; strip the CLI's non-portable rpaths; CLI into `Contents/Helpers`; sign inside out (CLI,
   app). The tool does all the signing, `xcodebuild` signs ad hoc. The app gets the entitlements of `resources/AeroSpace.entitlements`, not those that Xcode gave it, which may
   have `get-task-allow` (0.0.7 has it; notarization refuses it).
5. Validate: bundle layout (with `Helpers`), rpaths, linked libraries, universal, signatures, commit hash in both. The
   former script's library lists were older than the app: they are taken from the 0.0.7 binaries, without the library that the
   compiler adds to the app for macOS before 26.

Everything that the tool signs has the **hardened runtime** (decision 6): the CLI, the app and the disk image, of `build` and of `publish`, with every identity, also ad hoc.
`publish` with a Developer ID adds a secure timestamp. Only it does: Apple's timestamp server may not serve a certificate that Apple didn't issue.

6. **Before the build**, which takes minutes: refuses an identity that isn't a **Developer ID Application** certificate,
   uncommitted files, a commit that isn't `origin/main`, an existing tag, a version not newer than the latest release.
   The certificate is asked, not its name: a copy of a system binary is signed with the identity and checked against
   `certificate leaf[field.1.2.840.113635.100.6.1.13]` (Apple's extension for Developer ID Application, below its
   intermediate `...6.2.6`).
7. After the build, **always** downloads the latest published release and refuses a build that doesn't satisfy its app's
   requirement. Only `--accept-changed-signing-identity` overrides, only that one failure (a build that is damaged or can't
   be read is never released), and says that every installed
   MarSpace will refuse the update. (0.0.7 has only a zip: the tool reads it for the first publish. That reader goes when a release with a disk image is out.)
8. Makes the DMG (APFS: the files of an HFS+ image from `hdiutil makehybrid` get Finder information, and the app in it fails its strict check), signs it with the app's
   identifier, so the same requirement verifies it.
9. **Notarizes:** `notarytool submit <dmg> --keychain-profile <name> --wait --output-format json`, which ends when Apple
   is done (no time limit of ours: whoever runs the tool can stop it, and a new run is a new build and submission). Only the
   status `Accepted` goes on; otherwise it prints Apple's log of the submission and stops. Then `stapler staple` and
   `stapler validate`, and the app's requirement is checked on the image as it is then, which is the file that is uploaded.
   The tool knows the name of the keychain profile and nothing else: no Apple ID, no password.
10. `gh release create vX.Y.Z --repo denizmaral/MarSpace --target <commit> --notes-file notes.md <dmg>`.

`--dry-run` does everything but step 10, so it also notarizes: that is how a release is tried before it exists.

`--not-notarized` waives the Developer ID certificate of step 6 and step 9 up to the ticket, nothing else (decision 4). The app and the image are signed as `build` signs
them, without the timestamp: what was tried with `build` is what is released.

`--prerelease` makes step 10 a prerelease. `releases/latest`, which the installed copies ask, doesn't show it, so the update to exactly this file can be tried first ("To check
live"). `gh release edit vX.Y.Z --repo denizmaral/MarSpace --prerelease=false --latest` then makes it the release.

The ticket is stapled to the disk image, not to the app in it: the first start of an app that was copied by hand from the
image asks Apple once, and needs the network. (An updater's download has no quarantine, so nothing asks.)

**Entitlements under the hardened runtime.** MarSpace itself needs none: the accessibility API, the event tap and the
hotkeys need no entitlement, it loads only system libraries, and it has no JIT and reads no
`DYLD_` variables. But `exec-and-forget` runs the user's scripts, and macOS holds MarSpace responsible for what they
do: a script that sends Apple events (`osascript -e 'tell application …'`) needs
`com.apple.security.automation.apple-events` and `NSAppleEventsUsageDescription` on MarSpace, or it is refused without a
question. Both are added, nothing else: a script that uses the camera, the microphone, the location, the contacts, the calendars or the photos is
refused. It was before, too: MarSpace has no usage description for them. This rests on
Apple's documented rules, not on a trial (live check 10).

What else the runtime takes away, tried with small programs that were signed ad hoc with and without it (macOS 27.2, 2026-12-26):

- **Libraries of others.** `DYLD_INSERT_LIBRARIES` and a `dlopen` of a library that neither Apple nor the same team signed get no code into MarSpace anymore: that is
  what it's for. MarSpace loads none itself, `Validation.swift` lists what it links.
- **`DYLD_` variables of MarSpace's own environment** are gone when it runs, so its `exec-and-forget` children don't inherit them. An app that Finder or the login opens
  has none, and a script can still set them for what it starts.
- **Debugging.** `lldb` can't attach to the app, which has no `get-task-allow` (Apple's rules, not tried): use a debug build, it isn't built by this tool. `sample`, `vmmap`,
  `heap`, `leaks` and `footprint` work as well as without it.
- **Not the identity.** What an installed copy requires of its update names the identifier and the certificate, not the runtime
  (`ReleaseCheckTest.aReleaseWithoutTheHardenedRuntimeAcceptsTheBuild`), and macOS keys the permission to the same requirement.

Changed with the tool: `README.md` (the build command, where the CLI is), `CLAUDE.md` (the table row, the `xcodebuild`
recipe, the target list), `dev-docs/development.md` (the script table), the comment in
`Sources/Common/buildInfo.swift`, `script/setup.sh` (`xcodebuild-pretty` and the `xcbeautify` entry, used by nothing
else). With part 2: the architecture in `CLAUDE.md` (`SingleJob`, the exit action). `README.md` offers the download since 0.0.8, which isn't
notarized, and says how to open it ("Open Anyway"): that sentence goes with the first notarized release.

**What the change of certificate costs, once.** Releases up to 0.0.7 are signed with an "Apple Development" certificate.
The first Developer ID release doesn't satisfy their requirement: it is published with
`--accept-changed-signing-identity`, installed by hand, and gets the permission to control the windows again. That is why
it was meant to happen in part 1, before the first release that updates itself (0.0.8 came first: decision 4).

**Signing key.** The requirement of a Developer ID signature names the team, not one certificate: a renewed certificate,
or a second Developer ID Application certificate of the same team, satisfies it, and installed versions accept the
update. With the secure timestamp a release stays valid after its certificate expired, so the expiry of the old
certificate (April 2027) is no question once releases are signed with Developer ID. Keep the private key: export the Developer
ID Application identity (Keychain Access, that one identity) and keep file and password outside the Mac. A lost key is
replaced by a new certificate of the team.

## Failure cases

| Case | What happens |
|---|---|
| Offline at a check | a check by itself waits; "Check now" shows the failure |
| HTTP error, rate limit, unknown JSON | `LastCheck.failed`: Settings shows it, the panel stays quiet |
| Identity isn't Developer ID Application | without `--not-notarized`: `publish` stops before the build |
| Notarization refused or unreadable answer | without `--not-notarized`, which asks Apple nothing: `publish` prints Apple's log (if there is a submission), nothing is published |
| Stapling fails, or the image fails the requirement | nothing is published. With `--not-notarized` nothing is stapled, the image is checked all the same |
| No DMG in the release | `LastCheck.failed`, with a link to the releases |
| Newer release needs a newer macOS | `LastCheck.needsNewerMacOS`, no download |
| The old app doesn't get its place back | it's opened from the staging folder: better than no MarSpace. Install a release by hand |
| More or fewer bytes than the API declares | download canceled, file removed |
| Signed differently, damaged, tampered with | nothing mounted or swapped; `.failed(.wrongSigner)` |
| Version not the release's, or not newer | refused: a feed can't bring back an old release |
| Disk full, mount or copy fails, staging folder purged | staging removed, installed app untouched |
| MarSpace quits while it downloads or unpacks | nothing is installed. The folder stays until macOS empties the folder for temporary files, an image that was being copied (seconds) stays mounted, unseen and read only: the first update after macOS has removed its file gives it back, or a restart of the Mac |
| Something reads the image when the app is copied (Spotlight, a virus scanner) | it's detached by force, by its device: the copy is complete. By its folder macOS doesn't find an image that is unmounted, but still attached |
| A program has the device of the image open (seen once, on a busy Mac) | macOS refuses to detach it by force too. The update goes on, the copy is complete. The image stays attached, unseen, with the space of its file, and the next update gives it back: `DiskImage.withMounted` first looks for images of the user with the name of its own (`UpdateInstaller.imageName`, frozen) whose file is gone. The release tool has a name of its own too |
| A later macOS has no `hdiutil` anymore: deprecated in 27, for `diskutil image attach` and `diskutil eject` | `.failed(.staging)`: "It couldn't be unpacked", with the link "Download It Yourself". The app keeps it for now, because the way to an update has to work on macOS 26 too. On 27.2 `diskutil image attach --plist --nobrowse --readOnly --mountPoint` works and names the devices otherwise (`disk10`, not `/dev/disk10`); on 26 nobody has tried it here. The change is due once it was tried there, or when 27 is the minimum |
| The registry of the kernel has the attached images under other names. `DiskImage.attachedImages()` asks for the class `IOHDIXHDDrive` with `image-path` and `owner-uid`, which Apple doesn't document. They were checked on 27.2.1 only: macOS 26 is open. Images that `diskutil image attach` attaches aren't there | The update goes on. Its image is found by the folder where it's mounted, and what is left attached stays until a restart of the Mac. The log says so with the first update: "is attached, but not found in the registry" |
| App folder not writable, read-only volume (the disk image, or the copy that macOS runs of an app that was never moved) | `.byHand`, before any download |
| The second verification (at exit) or the swap fails | old app stays; MarSpace comes back: the helper opens it with `--update-failed` |
| macOS refuses to open the new app | swapped back, old app opened with `--update-failed` |
| The helper can't be started | logged; the new app is in place and starts at the next login or launch |
| The new app crashes after opening | it's started again, up to the third crash within ten minutes. Then install an older release by hand |

## Instrumentation

Log category `update`, a signpost per step (`UpdateStep`). Each step logs its duration and the footprint, also when it fails; the download also its bytes of
how many, the check its HTTP status. An error above the limit of the step:

| `UpdateStep.limit` | Value | Source |
|---|---|---|
| `.verification` | 1 s | 82 ms measured for the app of 0.0.7 |
| `.staging` (give back what was left, mount, copy, detach) | 30 s | 0.8 to 9.8 s measured, the longest on a busy Mac; 10.9 s for the first mount of an image. In it: 80 ms for the list of 148 attached images, 1.1 to 1.6 s for a forced detach that is refused |
| `.swap` | 100 ms | 0.4 to 0.6 ms measured |

The relaunched app logs the time from the swap until the windows are arranged again (`RestartClock`, in the user defaults: a new version doesn't get to know it
from its arguments, they are frozen, and so is the key). An error above 5 s (`RestartClock.limit`): 0.8 s was measured, but only once, and macOS opening the app is in it. Above it something
held the start up, e.g. a question of macOS or the permission that is gone.

## Parts

Each is a pull request of its own, complete and in use when merged.

1. **Release tool and CLI in the bundle.** `AppUpdate` with `ReleaseFeed`, `ReleaseVersion`, `CodeIdentity`; `ReleaseTool`,
   with Developer ID and notarization; the CLI messages; documents. Installed by hand, the permission given again once,
   the link made.
2. **The updater, `.manual` and `.notify`.** Installer, controller, `SingleJob`, exit action, `installWait` with the
   fullscreen condition, notification, `UpdateRow`, the setting, `docs/guide.md`. Also installed by hand: the first
   release that updates itself. The comment "todo rename to '--disabled'" at `--read-only` in `initAppBundle.swift` is
   replaced by why the flag must stay: the relaunch options are frozen.
3. **A restart keeps what each monitor shows** (`WindowPlacementStore`: the shown workspaces and the focused one). Of use
   at every restart. **After `wip/layouts-across-reboots`**, which takes file version 6: this part builds on it and takes
   version 7.
4. **`.install`:** the case, the other conditions of `installWait`, `.swap` at quit.

## Tests

Each fails without its code. Network, idle time, swap and open are parameters; signatures are ad hoc, with a requirement
given to the check.

| Part | Test | Shows |
|---|---|---|
| 1 | `ReleaseVersionTest` | 0.0.10 is newer than 0.0.9; `0.0.0-SNAPSHOT`, `v1`, empty don't parse |
| 1 | `ReleaseFeedTest` | version, asset and minimum macOS from an answer in the API's format; no DMG and broken answers are typed failures; exactly the three headers; only a check by itself waits for connectivity |
| 1 | `CodeIdentityTest` | a signed bundle passes; other identifier, changed resource, changed helper, unsigned fail |
| 1 | `ReleaseCheckTest` | publish refuses a build the previous app's requirement refuses; only the override passes it; a release without the hardened runtime accepts one that has it; only a prerelease is hidden from the installed copies |
| 1 | `NotarizationTest` | without `--not-notarized` an identity without a Developer ID Application certificate is refused, and nothing is published unless the answer is `Accepted` and the ticket is stapled; a refusal prints the log; a stapled image that fails the requirement isn't published. With `--not-notarized` Apple isn't asked, and the image is checked against the requirement all the same. `--dry-run` publishes nothing either way, `--prerelease` creates one. The answers are written after `notarytool`'s format, none is recorded yet (live check 12) |
| 1 | `SigningTest` | every build is signed with the hardened runtime, the app with the entitlements of the repository and without `get-task-allow`; only a release asks for a timestamp |
| 1 | `ToolCommandTest` | `publish` needs either `--notary-profile` or `--not-notarized`, `--dry-run` and `--prerelease` exclude each other, and `build` takes no option of `publish` |
| 2 | `UpdateInstallerTest`, `ReleaseDownloadTest` | stages from a disk image that a test server sends; an image or an app of somebody else is refused, the image before it's mounted; older or mismatching version refused; a bundle that needs a newer macOS is a typed failure; a file of another size isn't kept; an app that was changed or removed after its check isn't swapped; nothing is left of a refused release; the image that an earlier update left is given back |
| 2 | `UpdateSupportTest` | each reason |
| 2 | `UpdateControllerTest` | `.manual` never asks by itself; `.notify` downloads on a click only; `.byHand` never downloads; a release for a newer macOS isn't downloaded; a check by itself leaves the state as it is while it waits and until it answers; "Check now" is `.checking` and replaces it; a failed "Check now" leaves the check by itself waiting or scheduled; a failed check is in the state and is retried; a refused release isn't fetched again |
| 2 | `UpdateNotificationTest`, `UserNotificationTest` | one notification per version, also after a restart; one that macOS didn't take is told again; a click leads to the updates, also on one of an earlier version |
| 2 | `PanelMouseTest`, `WindowPagesTest` | the panel has the row only while there is something to do about a new version; clicks on its buttons check, install and restart; the window goes to the row, wherever it is on its page |
| 2 | `DiskImageTest` | an image is unmounted while something reads it, and after a failure; one that macOS is busy with doesn't undo what was done with it, and is given back later |
| 2 | `UpdateControllerTest`, `UpdateWordsTest` | a fullscreen Space blocks a click, the row says why, and nothing restarts later |
| 2 | `UpdateControllerTest` | a quit while idle, available or ready doesn't swap; a failed swap brings the old app back |
| 2 | `TerminationTest` | the exit action runs after `beforeTermination()`, once. No test ends its process with `die()`: that it swaps nothing is in `terminationHandler`, which it calls and which knows no updater |
| 2 | `RelaunchTest` | the request round-trips, `--read-only` kept; a failed update followed by a successful one opens the new app without `--update-failed`; a process that already ended; an open error swaps back and opens the old app; a failed verification at exit reopens the old app; the helper has its own process group; who deletes what |
| 2 | `SettingsDecodingTest`, `SettingsCharacterizationTest` | old settings load with `.notify` |
| 3 | `WindowPlacementStoreTest` | the shown workspaces come back |
| 4 | `InstallWaitTest` | one test per condition and trigger, also a fullscreen Space "by itself", and that the other conditions leave a click alone; the idle time for 2 min, 10 min and never |
| 4 | `ExitActionTest` | a quit with a staged update and `.install` swaps without relaunching |

## Built otherwise

What part 2 does in another way than the approved design, and why:

- **A failure has the version, not the release.** The app that comes back with `--update-failed` knows only the version. "Try again" is "Check Now", which finds the
  release as it is then: a release that was refused may have been replaced.
- **"Translocated" is no reason of its own.** macOS runs the copy from a read-only volume, which is asked anyway, and the user does the same about both: move the
  app. That a volume is a translocation is only said by its path or by a function without a header.
- **`.ready` discards at a quit**, or 35 MB would stay in the folder for temporary files until macOS empties it.
- **The helper opens the app without questions of macOS** (`promptsUserIfNeeded`): an app that isn't open for sure isn't, and the old one comes back.

Tried on this Mac (macOS 27.2, 2026-12-26) with the debug binary as the helper and small apps without a window: it waited for a process that ran for 2 s more, opened the
new app with `--read-only` and removed the old one; with the new app gone it opened the old one from the staging folder with `--update-failed 1.0.1`.

## To check live, before the first release with the updater

0.0.8 is that release. None of these was run with the real certificate while the updater was built, so 0.0.8 became the latest release only after them (the results are below):

- 1, 4 and 8 by themselves, in the background, before the merge.
- 0.0.8 is published with `--prerelease`, from `origin/main`. A throwaway build (never released) that calls itself 0.0.7 and asks for the tag `v0.0.8` instead of the latest
  release takes the place of the installed app, and the user clicks **Update and Restart**: 1 to 4, 6 and 7 with the file that everybody gets. Only then it becomes the latest
  release. The throwaway is built from the commit of 0.0.8, so it's the updater of 0.0.8 that is tried, and a copy of the app that was installed is kept: the helper removes what
  it replaces. If a check fails, the prerelease is deleted and the fix gets the next version: a prerelease is public, somebody may have the file.
- 5 and 9 need a login, 2 on macOS 27.3 and 26 a Mac that has it: they stay open, and the result says so.

Results on macOS 27.2.1, 2026-12-26, with a windowless app of another id that has the real `AppUpdate`, `Relaunch.swift` and `UpdateSupport.swift`, and the real certificate:

- **1 passed**, without a ticket: the requirement of the installed MarSpace accepts the image, signed as `build` signs and with the hardened runtime and a timestamp. It refuses
  another identifier and an ad hoc signature (-67050) and an image with one byte changed (-67061).
- **4 passed** for the update: the download of 0.0.7 from GitHub and the staged app have no quarantine, and the helper opened the staged app without a dialog. The first launch after
  a download in a browser is blocked, as it must be without notarization (decision 4).
- **8 passed** for the decision: a folder or an app that isn't writable and an app on a mounted image get `.byHand`. A second account without admin rights wasn't tried.

Results of the update with the published file, macOS 27.2.1, 2026-12-27 00:39, with the real certificate: the throwaway of the commit of 0.0.8 (`f5cb80d1`) that called itself 0.0.7, in
`/Applications`, and the owner clicked **Update and Restart**. After that 0.0.8 became the latest release.

- **1 passed** for the published image, without a ticket: it was checked in 14 ms, the app in it in 96 ms and again before the swap in 87 ms.
- **2 passed** on this Mac: the permission is still granted, and no dialog of macOS was on the screen.
- **3 passed:** the swap took less than 1 ms, nothing refused it.
- **4 passed** for the update: the new app has no quarantine and a valid signature, and it opened without a dialog. The first Developer ID release is open.
- **6 passed in part:** the notification about 0.0.8 appeared, as the owner reported. Open: whether it also does while the window of MarSpace is in front, and the line in the log of a check
  without a network.
- **7 passed:** the 9 windows with their workspaces and layouts, the visible and the focused workspace, the compiled settings and the settings file were the same before and after. The windows
  were arranged 825 ms after the swap.
- Besides: the download of 10,771,654 bytes took 1.1 s, the staging 2.4 s. No image stayed mounted, and nothing of the update was left in the caches or in `/Applications`.
- **5, 9 and 2 on macOS 27.3 and 26 are open.**

The list, signed with the real certificate:

1. The DMG signed with the app's identifier passes the installed app's requirement, also after stapling (tried ad hoc
   only, without a ticket).
2. After the update the permission is still granted, without a prompt. On **27.2.1** (this Mac). **27.3, whose permission
   works differently, is unverified** and needs a Mac that has it; so is macOS 26.
3. macOS doesn't block the swap ("App Management"): an app may update itself when the team is the same.
4. No Gatekeeper dialog at the relaunch (a `URLSession` download from a probe had no quarantine attribute), and none
   beyond "downloaded from the internet" when the first Developer ID release is installed by hand.
5. "Open at login" still works after an update and a reboot.
6. The notification arrives, also while the window of MarSpace is in front. A check that MarSpace makes by itself without a network has its line in the log.
7. Windows, workspaces and layouts afterwards; how long the relaunch takes: the line in the log comes when the windows are arranged.
8. A user who can't write `/Applications` gets `.byHand`.
9. A MarSpace that was **started at login** updates and comes back (tried with a launchd job, not with a login item).

With the first build that has the hardened runtime, together with the user, before it's released (0.0.8 and the releases before it don't have it). It needs no
Developer ID: `ReleaseTool build` with the certificate of the installed release, installed over it. First `codesign --display --verbose=2 /Applications/MarSpace.app` and
the same of `Contents/Helpers/marspace` in it: both have `flags=0x10000(runtime)`.

10. **A custom command that controls another app.** Bind a shortcut to a custom command line `exec-and-forget osascript -e 'tell application "Finder" to make new Finder window'` and press it.
    - macOS asks once whether MarSpace may control Finder, with the sentence "Your custom commands run scripts that control other apps." After "OK" Finder opens a
      window, and at the next press without a question. If it was allowed before, there is no question: `tccutil reset AppleEvents com.denizmaral.MarSpace` makes macOS ask again.
    - Wrong is: nothing happens and nothing asks. Then the entitlement or the usage description is missing in the build.
    - The scripts that the user has in their settings run as before, above all those that use a tool of Homebrew.
11. **The app does its work.**
    - It starts, and the permission to control the windows is still granted: no prompt, `marspace list-windows --all` answers (that is the CLI in the app, too).
    - New windows are tiled, each shortcut works, also those that move a window to another workspace, and the modes.
    - On a scrolling workspace two fingers sideways scroll the columns (the event tap), and a sideways swipe over a row in Mail stays Mail's.
    - The borders, the panel, the window with the settings and "Open at login" are as before.
    - `log show --last 10m --predicate 'process == "MarSpace" OR process == "amfid" OR process == "tccd"'` has no line that refuses a library or a permission of MarSpace.
    - The update from it to the next version installs and restarts (the list above): the helper is the same binary, so it has the runtime, too.

With the first notarized release, once the certificate and the keychain profile exist:

12. `publish --dry-run`: the requirement accepts the owner's certificate, notarytool's answer is read, the ticket is
    stapled. A refused submission prints the log. Then the real answers of `notarytool` (accepted and refused) are
    recorded and replace the written ones in `NotarizationTest`.

## Decisions

Decided by the owner (2026-12-23):

1. **An updater of our own**, no Sparkle.
3. **The default policy is `.notify`:** it looks by itself, and installs only on a click.
4. **Developer ID and notarization.** The owner has a paid Apple Developer membership. Releases are signed with a
   Developer ID Application certificate and notarized, starting with part 1's release.
   **Put off for 0.0.8 (2026-12-26):** Apple gives a Developer ID certificate only to the Account Holder of the team, and Xcode refused it to the
   account on the releasing Mac. So 0.0.8 is signed with the "Apple Development" certificate of the releases before it and isn't notarized
   (`publish --not-notarized`). What it costs: macOS blocks the first launch after a download, and the
   first Developer ID release has to be installed by hand by everybody who has 0.0.8 or a later one signed like it.
5. **The release tool replaces `build-release.sh`.** It needs bash 5 and swiftly on the releasing Mac for `generate.sh`
   (`brew install bash swiftly`).
6. **The hardened runtime for every build of the tool (2026-12-26)**, not only for a notarized release as decided at first ("`build`'s signature stays as it was").
   0.0.8 was released without it, so any program of the user could start it with a library of its own, and macOS takes that code for MarSpace, which may control every app.

Built as recommended, the owner hasn't said anything about it yet:

2. **How a user hears of an update:** a system notification once per version, and the row in the panel. A dot on the menu bar item instead would need no
   permission, but touches the styles.
