# Fixes / workarounds

Empirically tested against `reproduce.sh` (the mid-window scenario) in this repo:

| Workaround | Fixes the repro? |
|---|---|
| (none — default) | 🐛 no, bug present |
| A. Track `pnpm-lock.yaml` in `settings.gradle` lockFiles | ❌ no (see caveat) |
| B. Delete autolinking.json on `postinstall` | ✅ yes |

Reproduce the table yourself: `./test-workaround.sh lockfiles` and `./test-workaround.sh postinstall`.

## Recover a checkout that is already stale (one-off)

```bash
rm -f android/build/generated/autolinking/autolinking.json   # then rebuild
```

`gradlew clean` is supposed to do this (the file is under `build/`), but on New
Architecture projects `clean` often fails at configuration (`add_subdirectory ...
codegen/jni ... which is not an existing directory` — CMake configures before codegen
runs), deleting nothing. Delete the file directly.

## Workaround B — delete the cache on every install (RECOMMENDED, reliable)

```jsonc
// package.json
"scripts": {
  "postinstall": "rm -f android/build/generated/autolinking/autolinking.json"
}
```

Forces a fresh autolinking scan after every install, so the config is always rebuilt
against the just-installed `node_modules`. This is the only workaround that also covers
the mid-window poisoning (a Gradle configure that runs between a branch switch and
`install`). Verified: `./test-workaround.sh postinstall` → FIXED.

## Workaround A — track `pnpm-lock.yaml` in `settings.gradle` (partial)

```groovy
// android/settings.gradle
extensions.configure(com.facebook.react.ReactSettingsExtension) { ex ->
    def lockFiles = settings.layout.rootDirectory.files(
        "../pnpm-lock.yaml",          // adjust to where your lockfile actually is
        "../package.json",
        "../react-native.config.js",
    )
    ex.autolinkLibrariesFromCommand(
        ["npx", "@react-native-community/cli", "config"],
        settings.layout.rootDirectory.dir("..").asFile,
        lockFiles,
    )
}
```

Helps for the class of changes where an **install actually rewrites the lockfile**
(transitive updates, or a lockfile that was out of date). It does **not** fix the
mid-window scenario reproduced here: when you switch branches the committed
`pnpm-lock.yaml` arrives with the checkout, so the subsequent `install` does not change
it — nothing the cache watches changes after the poisoning gate. Verified:
`./test-workaround.sh lockfiles` → STILL BROKEN.

## Why A is not enough — the ordering bug

`checkAndUpdateLockfiles` writes the new SHA **as a side effect of the dirtiness check**,
before the config command runs, and the command scans `node_modules` (installed) while
the SHA is taken from `package.json`/lockfiles (declared). If any Gradle configuration
runs in the window between a branch switch and `install`, the cache is regenerated
against a stale `node_modules` and the SHA is locked in — a later install that does not
change a tracked file cannot recover it. The robust fixes are (B) above, or upstream:
persist SHAs only after the command has succeeded against the current `node_modules`.
