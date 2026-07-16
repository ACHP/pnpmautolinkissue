#!/usr/bin/env bash
#
# Reproduces: RN autolinking cache never invalidates on pnpm dependency changes,
# leaving a stale android/build/generated/autolinking/autolinking.json that omits an
# installed native module (-> NativeModules.RNFSManager === null at runtime).
#
# This is config-time only: it runs `./gradlew help` (which evaluates settings.gradle
# and therefore runs autolinking) and inspects the generated autolinking.json.
# No emulator / full APK build required. Runs in ~1-2 min after the first Gradle warmup.
#
# Exit 1 = bug reproduced. Exit 0 = not reproduced (e.g. after applying the fix).

set -euo pipefail
cd "$(dirname "$0")"

# Android SDK location: honor ANDROID_HOME/ANDROID_SDK_ROOT, else fall back to the
# platform default, else android/local.properties. Gradle needs this to configure the app module.
if [ -z "${ANDROID_HOME:-}" ] && [ -z "${ANDROID_SDK_ROOT:-}" ]; then
  for d in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk" "$LOCALAPPDATA/Android/Sdk"; do
    [ -d "$d" ] && export ANDROID_HOME="$d" && break
  done
fi
if [ -z "${ANDROID_HOME:-}" ] && [ -z "${ANDROID_SDK_ROOT:-}" ] && [ ! -f android/local.properties ]; then
  echo "ERROR: Android SDK not found. Set ANDROID_HOME or create android/local.properties (sdk.dir=...)." >&2
  exit 2
fi

AL="android/build/generated/autolinking/autolinking.json"
GRADLEW=(./gradlew help -q --console=plain)

say()  { printf '\n\033[1m=== %s ===\033[0m\n' "$1"; }
# grep -c prints the count but exits 1 when the count is 0; capture and normalise to one integer.
rnfs_in_autolink() { local c; c=$(grep -c '"react-native-fs"' "$AL" 2>/dev/null || true); echo "${c:-0}"; }
gate() { ( cd android && "${GRADLEW[@]}" >/dev/null ); }  # evaluates settings.gradle -> runs autolinking

trap 'echo; echo "Reproduction aborted (a command failed). Check output above."; exit 2' ERR

say "0. Clean baseline on the branch WITHOUT react-native-fs"
git checkout -q without-rnfs
rm -rf android/build node_modules
pnpm install --silent
gate
echo "  react-native-fs in autolinking.json: $(rnfs_in_autolink)  (expected 0 — branch has no rnfs)"

say "1. Switch to the branch WITH react-native-fs (package.json now declares it)"
git checkout -q with-rnfs
echo "  package.json declares react-native-fs: $(grep -c react-native-fs package.json)"
echo "  react-native-fs installed in node_modules yet? $([ -d node_modules/react-native-fs ] && echo yes || echo NO)"

say "2. Gradle configures BEFORE 'pnpm install' (mirrors Android Studio auto-syncing on branch open)"
gate
echo "  react-native-fs in autolinking.json: $(rnfs_in_autolink)  (regenerated against stale node_modules -> still 0)"
echo "  NOTE: package.json.sha is now updated to the with-rnfs package.json, even though the module is not installed."

say "3. pnpm install  (react-native-fs enters node_modules; pnpm-lock.yaml changes; package.json content does NOT)"
pnpm install --silent
echo "  react-native-fs installed in node_modules now? $([ -d node_modules/react-native-fs ] && echo yes || echo no)"

say "4. Rebuild config: cache is considered valid, autolinking scan is SKIPPED"
gate
N="$(rnfs_in_autolink)"
echo "  react-native-fs in autolinking.json: $N"

echo
if [ "$N" = "0" ]; then
  cat <<'EOF'
>>> BUG REPRODUCED
    react-native-fs is installed (node_modules + pnpm-lock.yaml) but is MISSING from
    autolinking.json. An APK built from this state has NativeModules.RNFSManager === null
    and crashes at import with: "Cannot read property 'RNFSFileTypeRegular' of null".

    Root cause (ReactSettingsExtension.autolinkLibrariesFromCommand):
      1. The SHA of the tracked files is rewritten DURING the dirtiness check (step 2),
         before the config command runs, and the command scans node_modules (installed
         state) while the SHA reflects package.json (declared state). The step-2 gate ran
         while node_modules was stale, poisoning autolinking.json and locking in a SHA
         that already matches the with-rnfs package.json.
      2. pnpm-lock.yaml (which DID change when the module was installed) is not in the
         tracked lockfile list, so step 3's install left no signal the cache watches.

    Recover this checkout: rm -f android/build/generated/autolinking/autolinking.json
    Reliable fix: see FIX.md (a postinstall hook that deletes autolinking.json).
      NOTE: merely adding pnpm-lock.yaml to lockFiles does NOT fix this mid-window case,
      because the committed lock does not change during step 3's install. Verified with
      ./test-workaround.sh lockfiles  vs  ./test-workaround.sh postinstall.
EOF
  exit 1
else
  echo ">>> NOT reproduced: autolinking.json includes react-native-fs (fix is applied, or cache busted)."
  exit 0
fi
