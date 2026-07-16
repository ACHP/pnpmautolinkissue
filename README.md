# pnpm-autolinking-issue

Minimal reproduction: **React Native's Android autolinking cache can go permanently stale
on pnpm projects**, so an installed native module is silently omitted from
`autolinking.json`. At runtime the module resolves to `null`
(`Cannot read property 'RNFSFileTypeRegular' of null` for `react-native-fs`).

- react-native: **0.86.0**
- @react-native/gradle-plugin: 0.86.0
- Package manager: **pnpm 10** (`node-linker=hoisted`, see `.npmrc`)
- New Architecture: enabled (default)
- Autolinking: plain community (`autolinkLibrariesFromCommand()` in `android/settings.gradle`)

## Branches

| branch | state |
|---|---|
| `without-rnfs` (== `main`) | no `react-native-fs`; plain `App.tsx` |
| `with-rnfs` | declares `react-native-fs` + `App.tsx` imports and uses it |

## Requirements

- Android SDK (set `ANDROID_HOME`, or have `android/local.properties` with `sdk.dir=`)
- `pnpm`, `node`, JDK 17
- No emulator needed — the reproduction is **config-time only** (`./gradlew help`
  evaluates `settings.gradle`, which runs autolinking; we then inspect the generated
  `android/build/generated/autolinking/autolinking.json`).

## Reproduce

```bash
./reproduce.sh        # exit 1 = bug reproduced, exit 0 = not
```

What it does (mirrors switching branches with an IDE Gradle sync in between):

0. `without-rnfs` + install + Gradle configure → `autolinking.json` correctly has no rnfs.
1. `git checkout with-rnfs` — `package.json` now declares `react-native-fs`, but it is
   **not installed yet** (`node_modules` still from step 0).
2. **Gradle configures here, before `pnpm install`** (this is what Android Studio does on
   branch switch / window focus). The cache sees `package.json` changed, regenerates
   `autolinking.json` against the stale `node_modules` (→ still no rnfs), and locks in the
   new SHAs.
3. `pnpm install` — `react-native-fs` enters `node_modules`; `pnpm-lock.yaml` was already
   the `with-rnfs` version from the checkout, so the install does not change it, and
   `package.json` content is unchanged.
4. Rebuild → cache considered valid → autolinking scan **skipped** → `autolinking.json`
   still omits `react-native-fs`. An APK built now crashes at import.

## Root cause

`@react-native/gradle-plugin` → `ReactSettingsExtension.autolinkLibrariesFromCommand`.
Two compounding problems:

1. **Ordering / declared-vs-installed.** `checkAndUpdateLockfiles` writes the new SHA as a
   side effect of the dirtiness *check* (`isCacheDirty` → line ~130), before the config
   command runs. The command scans `node_modules` (installed state) while cache validity
   is keyed on `package.json`/lockfiles (declared state). A Gradle configure in the window
   between a branch switch and `install` poisons `autolinking.json` and records a SHA that
   already matches the target `package.json` — so nothing re-triggers it afterward.
2. **pnpm not covered.** The default `lockFiles` list is
   `yarn.lock, package-lock.json, package.json, react-native.config.js` — `pnpm-lock.yaml`
   is absent. On yarn/npm the lockfile changes on install and provides a recovery signal;
   on pnpm that safety net is gone.

## Which workaround actually fixes it (measured in this repo)

| Workaround | `reproduce.sh` |
|---|---|
| none (default) | 🐛 reproduced |
| track `pnpm-lock.yaml` in `settings.gradle` lockFiles | ❌ still broken |
| `postinstall` deletes `autolinking.json` | ✅ fixed |

Verify: `./test-workaround.sh lockfiles` and `./test-workaround.sh postinstall`.
See `FIX.md` for the snippets and why the lockfile-only fix is insufficient for the
mid-window case.

## Recover a stuck checkout

```bash
rm -f android/build/generated/autolinking/autolinking.json
```

(`gradlew clean` tends to fail at configuration on New Arch — see `FIX.md`.)
