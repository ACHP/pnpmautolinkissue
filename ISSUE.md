# Android autolinking cache can go permanently stale (installed native module missing from `autolinking.json` → `NativeModules.X === null`)

## Summary

On Android, `ReactSettingsExtension.autolinkLibrariesFromCommand` caches the generated
`autolinking.json` and can lock in a **stale** result that omits an installed native
module. The app then builds fine but the module resolves to `null` at runtime
(e.g. `Cannot read property 'RNFSFileTypeRegular' of null` for `react-native-fs`).

Two compounding problems:

1. **Cache validity is keyed on *declared* deps while the artifact reflects *installed* deps, and the cache SHA is written before the config command runs.** If any Gradle configuration happens in the window between a branch switch (which changes `package.json`) and `install` (which changes `node_modules`), the cache regenerates against a stale `node_modules` and records a SHA that already matches the target `package.json`. Nothing re-triggers it afterward.
2. **`pnpm-lock.yaml` is not in the tracked lockfile list.** On yarn/npm the lockfile changes on install and acts as a recovery signal; pnpm projects lose that safety net.

Repro repo: <link to your fork of pnpmautolinkissue>

## Environment

- react-native: 0.86.0 (also seen on 0.83.x)
- @react-native/gradle-plugin: 0.86.0
- Package manager: pnpm 10 (`node-linker=hoisted`)
- New Architecture: enabled
- Platform: Android
- Autolinking: community (`autolinkLibrariesFromCommand()`); also reproduces via Expo's `expoAutolinking.rnConfigCommand`, since both go through the same cached wrapper.

## Steps to reproduce

`git clone <repo> && ./reproduce.sh` (config-time only — no emulator; runs `./gradlew help`
and inspects `android/build/generated/autolinking/autolinking.json`). The script:

0. On a branch **without** `react-native-fs`: install + Gradle configure → `autolinking.json` correctly omits it.
1. `git checkout` a branch that **declares** `react-native-fs` — not yet installed (`node_modules` still from step 0).
2. **Gradle configures before `pnpm install`** (what Android Studio does on branch switch / focus). Cache sees `package.json` changed → regenerates against the stale `node_modules` → still no rnfs → records new SHAs.
3. `pnpm install` — `react-native-fs` enters `node_modules`; `pnpm-lock.yaml` was already the target version from the checkout, so install does not change it; `package.json` content unchanged.
4. Rebuild → cache considered valid → scan **skipped** → `autolinking.json` still omits `react-native-fs`.

An APK built from step 4 has `NativeModules.RNFSManager === null`.

## Expected

Installing a declared native dependency should result in it being autolinked; the cache
should not serve a result generated against a `node_modules` that no longer matches.

## Actual

`autolinking.json` is permanently stale until it is manually deleted. `pnpm install`,
rebuilds, and even `gradlew clean` (which itself fails at configuration on New Arch when
codegen dirs are absent) do not recover it. Only
`rm -f android/build/generated/autolinking/autolinking.json` does.

## Relevant code

`packages/gradle-plugin/settings-plugin/src/main/kotlin/com/facebook/react/ReactSettingsExtension.kt`

- Default `lockFiles` (no `pnpm-lock.yaml`):
  ```kotlin
  lockFiles: FileCollection =
      settings.layout.rootDirectory.dir("../")
          .files("yarn.lock", "package-lock.json", "package.json", "react-native.config.js")
  ```
- `isCacheDirty` calls `checkAndUpdateLockfiles`, which **writes the new SHA during the check** (before the command runs):
  ```kotlin
  if (shaFile.exists().not() || shaFile.readText() != sha) { shaFile.writeText(sha); changed = true }
  ```
- `checkAndUpdateCache` then runs the config command against the current `node_modules`.

## Which fixes actually work (measured in the repro repo)

| Change | Fixes repro? |
|---|---|
| none (default) | no |
| add `pnpm-lock.yaml` to `lockFiles` | **no** — the committed lock doesn't change during the step-3 install |
| delete `autolinking.json` on `postinstall` | yes |

## Proposed fix

- Persist the lockfile SHAs **only after** the config command has successfully run against the current `node_modules` (don't write them during the dirtiness check). This closes the poisoning window.
- Additionally include `pnpm-lock.yaml` (and `bun.lockb`) in the default `lockFiles` so pnpm/bun get the same install-time recovery signal as yarn/npm.

## Workaround

`postinstall` hook that deletes `android/build/generated/autolinking/autolinking.json`
(reliable), or delete that file manually to recover a stuck checkout.
