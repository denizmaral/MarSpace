# Development

## Setup

1. Install Xcode with Swift 6.4 (the version in `.swift-version`).
2. For the scripts in the repo root, install [swiftly](https://github.com/swiftlang/swiftly) (it uses exactly the Swift
   version of `.swift-version`) and bash 5: `brew install swiftly bash`.
3. For the app bundle, create a code signing certificate in Keychain Access: Keychain Access › Certificate Assistant ›
   Create a Certificate…, name `aerospace-codesign-certificate`, identity type Self-Signed Root, certificate type Code
   Signing. Or pass your own identity to the release tool with `--codesign-identity`. Not needed for debug builds.

Without swiftly or bash 5, `/usr/bin/swift build --build-tests` and `/usr/bin/swift test` still work, as long as Xcode's Swift matches
`.swift-version`.

## Scripts

| Script | What it does |
|---|---|
| `build-debug.sh` | Debug build with SPM into `.debug` |
| `run-debug.sh` | Runs the debug build (a running MarSpace is turned off meanwhile) |
| `run-cli.sh <args>` | Runs the `marspace` CLI against the running server |
| `swift-test.sh` | The unit tests, with the Swift of Xcode: the test program of swift.org is linked with the SDK of macOS 14, and SwiftUI behaves as in that one (`TestHostTest`) |
| `test.sh` | What a review checks, but for the conformance test below: a build with warnings as errors, the tests, `lint.sh`, `generate.sh`, and no uncommitted generated files |
| `test-mcp.sh` | The conformance test of the MCP server, a gate for merges (`.claude/gates.json`). GitHub doesn't enforce it: the merge hook on the maintainer's Mac does, which merges a `wip` branch only after the script passed on its last commit. A `wip` branch that doesn't have the script yet takes `main` in first. While there is no server, it says that it tested nothing |
| `format.sh`, `lint.sh` | swiftformat; swiftformat + swiftlint + periphery (unused code). The tools are downloaded into `.deps` |
| `generate.sh` | Regenerates the generated files: the CLI help from `docs/marspace-*.adoc`, `xcode/AeroSpace.xcodeproj` from `xcode/project.yml` |
| `script/readme-pictures.sh` | Draws the pictures of the README into `docs/screenshots`, from the real views and without showing anything. Needs `ffmpeg` for the film |
| `script/clean-project.sh` | Cleans the build when something went wrong |

## Releases

The release tool is a Swift program (`Sources/ReleaseTool`), run in the root of the repository:

```
swift run -c release ReleaseTool build [--codesign-identity <id>] [--build-version <version>]
swift run -c release ReleaseTool publish --notes <file> --codesign-identity <id> (--notary-profile <name> | --not-notarized)
                                         [--dry-run | --prerelease] [--accept-changed-signing-identity]
```

`build` makes the signed `.release/MarSpace.app`, with the `marspace` CLI in `Contents/Helpers`, and checks what is in
it. The app has the hardened runtime, with every identity: no debugger can attach to it, use a debug build. It needs what `generate.sh` needs, and a committed tree. `publish` builds and makes the GitHub release with the disk
image: only of `origin/main`, only a newer version (`MARKETING_VERSION` in `xcode/project.yml`), and only signed so that
the latest release accepts it as its update. Without `--not-notarized` the identity must be a Developer ID Application certificate, and the release
is notarized. `--dry-run` does everything but create the release.
`--not-notarized` is for an identity without Developer ID, as for 0.0.8 (`dev-docs/auto-update.md`, decision 4): macOS then blocks the first launch
after a download. `--prerelease` publishes the file without offering it to anybody, to try the update to it first.

`--notary-profile` names credentials in the keychain, stored once with
`xcrun notarytool store-credentials <name>`.

The app needs the permission to control other apps (`WindowControlPermission`; "System & App Protection Override" since macOS
27.3). Open the bundle (`open .release/MarSpace.app`) rather than running its binary: otherwise macOS asks for the permission for the parent process.

## Editors

- Xcode: open `Package.swift` (not `xcode/AeroSpace.xcodeproj`, which only wraps the package into an app bundle for the
  release build). In Edit Scheme › Options › Console, choose Terminal: the permission is then asked for Terminal once,
  instead of for every unsigned debug build.
- Any editor with [sourcekit-lsp](https://github.com/apple/sourcekit-lsp).

## Tips

- Accessibility Inspector (comes with Xcode) shows the accessibility properties of windows
- [DeskPad](https://github.com/Stengo/DeskPad) or [BetterDisplay](https://github.com/waydabber/BetterDisplay) emulate
  more monitors
