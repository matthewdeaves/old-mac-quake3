#!/usr/bin/env bash
# make-app.sh and the plist helper on a machine with no /usr/libexec/PlistBuddy (the Jenkins
# container is Linux): the real make-app.sh runs in a sandbox copy of the repo and must stamp
# the bundle's Info.plist, which make-dmg.sh then reads back with plist_get.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/make-app-test.XXXXXX")"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

mkdir -p "$T/scripts" "$T/code/libs/macosx" "$T/MacOSX" "$T/build/gamedylibs"
cp "$ROOT/scripts/make-app.sh" "$ROOT/scripts/plist-string.sh" "$T/scripts/"
cp -R "$ROOT/scripts/bundle" "$T/scripts/bundle"
echo fat > "$T/build/ioquake3-fat"; echo sdl > "$T/code/libs/macosx/libSDL-1.2.0.dylib"; echo icns > "$T/MacOSX/ioquake3.icns"
for m in cgame qagame ui; do for a in ppc x86_64; do echo d > "$T/build/gamedylibs/$m$a.dylib"; done; done
git -C "$T" init -q . && git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init

if [ -e /usr/libexec/PlistBuddy ]; then echo "note: this machine has PlistBuddy; the test never calls it"; fi
Q3_PORT_VERSION=v9.8.7 bash "$T/scripts/make-app.sh" > "$T/out" 2>&1; rc=$?
[ "$rc" = 0 ] && ok "make-app.sh runs without PlistBuddy" || { bad "make-app.sh rc=$rc"; sed 's/^/    /' "$T/out"; }
. "$T/scripts/plist-string.sh"
P="$T/build/ioquake3.app/Contents/Info.plist"
[ "$(plist_get CFBundleVersion "$P")" = v9.8.7 ] && ok "CFBundleVersion is the release label" || bad "CFBundleVersion: $(plist_get CFBundleVersion "$P")"
[ "$(plist_get CFBundleShortVersionString "$P")" = 1.36-oldmac-v9.8.7 ] && ok "CFBundleShortVersionString carries it" || bad "short version: $(plist_get CFBundleShortVersionString "$P")"
[ "$(plist_get CFBundleExecutable "$P")" = ioquake3 ] && ok "keys that were not set are untouched" || bad "CFBundleExecutable changed"
diff <(sed -e 's#<string>[^<]*</string>##' "$ROOT/scripts/bundle/Info.plist") <(sed -e 's#<string>[^<]*</string>##' "$P") >/dev/null && ok "only <string> values differ from the template" || bad "the stamped plist changed more than values"
plist_set NoSuchKey x "$P" 2>/dev/null; [ $? -ne 0 ] && ok "setting a missing key fails, never a silent no-op" || bad "missing key accepted"
plist_get NoSuchKey "$P" >/dev/null 2>&1; [ $? -ne 0 ] && ok "reading a missing key fails" || bad "missing key read"
exit "$fails"
