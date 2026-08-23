# RELEASE.md — Building and Deploying PiChat

One-command release:

```bash
Scripts/release.sh
```

That regenerates the project, builds the Release configuration, verifies the
bundle (including git tag/commit injection), installs it to `/Applications`,
and relaunches the app. Overrides: `PICHAT_RELEASE_DEST=<dir>` installs
elsewhere; `PICHAT_RELEASE_DERIVED=<dir>` chooses the DerivedData path
(default `/tmp/pichat-release-build`).

## Versioning

Same scheme as LLMServerPlus: **marketing version is the latest `v*` git tag**,
**build number is the short commit**. A post-build script writes those into the
*built* app's Info.plist. The repo plist stays at placeholder `1.0` / `1`.

```bash
git tag v0.2.0
git push origin v0.2.0
Scripts/release.sh
```

`Scripts/check_version.sh` (also invoked by `release.sh`) fails if the tree is
dirty, no `vN.N.N` tag exists, or a built app's plist does not match tag +
commit. Feature tags such as `multi-agent` are ignored (`--match 'v[0-9]*'`).

## What the script does, step by step

1. **`xcodegen generate`** — the Xcode project is generated; never edit it by hand.
2. **Release build via the scheme**
   ```bash
   xcodebuild -project PiChat.xcodeproj -scheme PiChat \
       -configuration Release -destination 'platform=macOS' \
       -derivedDataPath /tmp/pichat-release-build build
   ```
3. **Bundle verification** — `Info.plist` must lint clean, the executable must
   exist, the ad-hoc signature must verify, and `Scripts/check_version.sh`
   must confirm the injected version matches the `v*` tag and short commit.
   A partial bundle (empty `Contents/MacOS`, missing `Info.plist`) means the
   build failed partway; the script refuses to install it. The tree must be
   clean and a `v*` tag must exist or `release.sh` exits before building.
4. **Install** — quits any running instance, replaces `/Applications/PiChat.app` (and removes the legacy `PiChatApp.app`).
5. **Launch + health check** — the process must be alive 3 s after `open`.

## Why the scheme matters

`project.yml` scopes `PiChatUnitTests` to the **test action only**
(`PiChatUnitTests: [test]`). Release builds disable testability, so building
the unit-test target in Release fails on `@testable import PiChat` — and an
aborted build leaves a half-written app bundle behind. If you add new test
targets, keep them out of the scheme's `build.targets` (or scope them to
`[test]`).

## Session data (do not lose)

Sessions live in `~/Library/Application Support/PiChat/Sessions/*.json`.
The script never touches that directory. Unreadable files are quarantined by
the app itself into `Sessions/Corrupt/` at launch.

## Test hygiene (why the app won't show test sessions)

App-flow tests inject an isolated `sessionDirectory` into `AppState`
(`TestAppState`, `isolatedSessionDirectory()`); they never mutate the ambient
`SessionStore.directoryOverride`. Pure-disk store tests pin state atomically
via `SessionStore.withDirectoryOverride(_:body:)`. If you write a new test
that persists sessions, use one of those two mechanisms — a bare
`SessionStore.save(...)` in a test writes into the real store the app reads.

## Checklist

- [ ] Quality gates green (`AGENTS.md`): swiftlint --strict, swiftformat --lint,
      periphery scan, unit suite.
- [ ] `Scripts/release.sh` completes with `OK: installed and running`.
- [ ] App launches with the expected session list (no test sessions).
- [ ] Commit + push (`phase N:` or `fix:` convention).
