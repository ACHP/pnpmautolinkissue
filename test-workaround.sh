#!/usr/bin/env bash
# Tests whether a given workaround fixes the mid-window poisoning reproduction.
# Usage: test-workaround.sh none|lockfiles|postinstall
# Re-applies the fix after each `git checkout -f` so branch switches don't clobber it.
set -euo pipefail
cd "$(dirname "$0")"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
FIX="${1:-none}"
AL="android/build/generated/autolinking/autolinking.json"
cnt() { local c; c=$(grep -c '"react-native-fs"' "$AL" 2>/dev/null || true); echo "${c:-0}"; }
gate() { ( cd android && ./gradlew help -q --console=plain >/dev/null ); }

apply_fix() {
  case "$FIX" in
    lockfiles)
      # replace only the autolink call, keep the rest of settings.gradle intact
      perl -0pi -e 's/ex\.autolinkLibrariesFromCommand\(\)/ex.autolinkLibrariesFromCommand(["npx","\@react-native-community\/cli","config"], settings.layout.rootDirectory.dir("..").asFile, settings.layout.rootDirectory.files("..\/pnpm-lock.yaml","..\/package.json","..\/react-native.config.js"))/' android/settings.gradle
      grep -q 'pnpm-lock.yaml' android/settings.gradle || { echo "  ERROR: fix injection failed"; exit 3; }
      ;;
    postinstall)
      node -e 'let p=require("./package.json"); p.scripts=p.scripts||{}; p.scripts.postinstall="rm -f android/build/generated/autolinking/autolinking.json"; require("fs").writeFileSync("./package.json", JSON.stringify(p,null,2)+"\n")'
      ;;
  esac
}

echo "### workaround = $FIX"
git checkout -qf without-rnfs; apply_fix
rm -rf node_modules android/build; pnpm install --silent >/dev/null; gate
echo "  step0 (without-rnfs): rnfs=$(cnt)  (expect 0)"

git checkout -qf with-rnfs; apply_fix
echo "  step1 checked out with-rnfs (rnfs declared, not installed)"
gate
echo "  step2 mid-window gate: rnfs=$(cnt)  (expect 0)"

pnpm install --silent >/dev/null   # postinstall (if set) fires here
gate
N=$(cnt)
echo "  step4 after install+rebuild: rnfs=$N"
if [ "$N" = "0" ]; then echo "  => STILL BROKEN with workaround '$FIX'"; else echo "  => FIXED by workaround '$FIX'"; fi
git checkout -qf with-rnfs >/dev/null   # restore clean tree
