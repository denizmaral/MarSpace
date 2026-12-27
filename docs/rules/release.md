---
paths:
  - "Sources/ReleaseTool/**"
  - "Sources/AppUpdate/**"
  - "Sources/Common/appBundle.swift"
  - "generate.sh"
---

# Releases

- A release file is checked as it's uploaded: after the last step that writes into it.
- A command that a message tells the user to run names only what was found to exist.
- An override waives the one failure that it's named for, an error case of its own, never every error of a check.
- The tool is tried by the command that the documentation names, `swift run` of swiftly. Evidence: started by Xcode's swift it
  worked, and with the `TOOLCHAINS` that swiftly sets, `xcodebuild` couldn't read the package.
- What a release contains depends on `MACOS_MIN_DEPLOYMENT_TARGET`: a change of it is tried with a whole release build. Evidence: with 26
  the compiler no longer adds `libswiftCompatibilitySpan.dylib`, and `Validation.swift` refused the app without it.
- What the app links depends on the APIs that it uses, too: a change that uses a function of the system for the first time, or removes or replaces a part of the UI, is
  tried with a whole release build. No debug build, test or linter shows it. Evidence: the last `symbolEffect` went with the old panel, and `Validation.swift` refused the
  app without `Symbols.framework`; `CGDisplayCreateUUIDFromDisplayID` came with the way back of the workspaces, and it refused the app with `ColorSync.framework`.
- What macOS lends (an attached disk image) is given back by what names it in every state, its device, by force if it has to be, and also after a failure. Evidence: an image
  that is unmounted but still attached isn't found by its folder, `hdiutil` fails, and macOS has it until the Mac restarts (`DiskImageTest`).
- macOS can refuse it all the same, for as long as another program has the device open. That's no failure of the work that is done, and nothing waits for it: `DiskImage.withMounted`
  first gives back what was left under the name of its file, so that name is the caller's own, never the one that the release gives it. Evidence: an update that was copied and checked was given up because `hdiutil detach -force` ended with 16 (`anImageThatMacOSIsBusyWithIsGivenBackLater`).
- What is attached is asked of `DiskImage.attachedImages()`, never of `hdiutil info`. Evidence: while other programs attached images, 58 of 1283 lists of `hdiutil info` ended early, without
  an error, and one had an image that was already given back.
- A device is looked up before each detach, the forced one too, by the id that the image has in the registry: the number of the device goes to the next image at once, and a detach that
  is refused takes a while. Evidence: a leftover was gone by the first detach, and the forced one ran for the same device all the same (`theImageIsLookedUpBeforeEachDetach`).
- What isn't documented is tried on something that is known to be there, and an error in the log says when it isn't found: an empty answer looks the same as "nothing there". Evidence:
  `DiskImage.justAttached`.
- Every refusal of `validateLayout` has a test that gets as far as it, and says what is wrong in its own words. Those of `validate(_:commit:)` (architectures, libraries, the commit, the
  signature) are reached by a whole release build only. Evidence: the check of the link `aerospace` came after the check of the
  layout, which every test failed first, and for a copy of the tool in its place it gave an error of Foundation (`BuildTest`).
- What a guard of `publish` refuses gets an option of `publish` that waives this one guard, not a release by hand: that skips every other check too. Evidence: 0.0.8 without
  Developer ID, `--not-notarized`.
- "To check live" in a design record is done and its results are written there before the release that it names. Evidence: the updater was merged and about to be released in 0.0.8
  without one of its nine checks (`dev-docs/auto-update.md`).
