#!/usr/bin/env bash
# deploy.sh, make-dmg.sh and release-check.sh against fake ssh, rsync, scp and
# Mac tools in a sandbox repo. No network, no Mac. The Tiger-side hdiutil and
# the real md5 of a mounted image are not exercised: the fake ssh stands in for
# them, so a live make-dmg run is still the gate for those.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

mkdir -p "$T/scripts" "$T/bin" "$T/build" "$T/dist" "$T/code/libs/macosx" && mkdir -p "$T/docs" && cp "$ROOT/docs/CONTROLS.md" "$T/docs/CONTROLS.md"
cp "$ROOT/scripts/deploy.sh" "$ROOT/scripts/make-dmg.sh" "$ROOT/scripts/release-check.sh" "$ROOT/scripts/common.sh" \
   "$ROOT/scripts/rsync-extra.sh" "$ROOT/scripts/claim-self.sh" "$ROOT/scripts/macho-archs.sh" "$T/scripts/"
cp "$ROOT/scripts/plist-string.sh" "$T/scripts/"
cp -R "$ROOT/scripts/bundle" "$T/scripts/bundle"
# The controls gate itself is tested in old-mac-build-host; the fixture DMG is not a real image.
printf '#!/bin/sh\nexit 0\n' > "$T/scripts/check-controls.sh" && chmod +x "$T/scripts/check-controls.sh"
# notary-precheck is tested in old-mac-build-host; a FAIL verdict (exit 1) must not fail release-check.
printf '#!/bin/sh\necho "stub precheck for $1"\nexit 1\n' > "$T/scripts/notary-precheck.sh" && chmod +x "$T/scripts/notary-precheck.sh"
git -C "$T" init -q . && git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
echo sdl > "$T/code/libs/macosx/libSDL-1.2.0.dylib"

# Mach-O fixtures built from header bytes: the shim runs the vendored canonical script.
oct () { printf '\\%03o' "$1"; }
be32 () { oct $(( ($1 >> 24) & 255 )); oct $(( ($1 >> 16) & 255 )); oct $(( ($1 >> 8) & 255 )); oct $(( $1 & 255 )); }
fat () {  # "cpu sub" ...
  local s n=$# a; s="$(be32 $((0xcafebabe)))$(be32 "$n")"
  for a in "$@"; do set -- $a; s="$s$(be32 "$1")$(be32 "$2")$(be32 0)$(be32 0)$(be32 0)"; done
  printf "$s"
}
fat "18 9" "18 10" "7 3" "16777223 3" "16777228 0" > "$T/fat-ok"
fat "18 9" "16777223 3" > "$T/fat-short"
cp "$T/fat-ok" "$T/build/ioquake3-fat"

# Fake collaborators. Every ssh/rsync/scp call is appended to $T/calls.
cat > "$T/scripts/shared.sh" <<'EOS'
#!/bin/sh
case "$1" in
  --resolve) echo "$0.clq" ;;
  macho-archs.sh) shift; exec sh "$FAKE_CANON" "$@" ;;
  fleet-hosts.sh) [ "$2" = --os ] && [ "$3" = oldhost ] && echo 10.3; exit 0 ;;
esac
EOS
echo '#!/bin/sh' > "$T/scripts/shared.sh.clq"
cat > "$T/scripts/make-app.sh" <<'EOS'
#!/bin/sh
d="$(cd "$(dirname "$0")/.." && pwd)/build/ioquake3.app/Contents"
mkdir -p "$d/MacOS"; echo engine > "$d/MacOS/ioquake3"; echo sdl > "$d/MacOS/libSDL-1.2.0.dylib"
printf '<dict>\n<key>CFBundleVersion</key>\n<string>%s</string>\n</dict>\n' "${Q3_PORT_VERSION:-none}" > "$d/Info.plist"
EOS
cat > "$T/scripts/lsregister-app.sh" <<'EOS'
#!/bin/sh
echo "${FAKE_LS:-OK}"
EOS
cat > "$T/scripts/pick-bench-host.sh" <<'EOS'
#!/bin/sh
echo "pick $*" >> "$(dirname "$0")/../calls"
case "$1" in --acquire) [ "${FAKE_BUSY:-}" = "$2" ] && exit 1 ;; esac
exit 0
EOS
cat > "$T/bin/ssh" <<'EOS'
#!/bin/bash
echo "ssh $*" >> "$FAKE_CALLS"
[ "${FAKE_SSH_FAIL:-0}" = 1 ] && exit 255
case "$*" in
  *"bash -s"*)
    case "${FAKE_SUMS:-good}" in
      good) cat "$FAKE_GOOD_SUMS" ;;
      empty) ;;
      wrong) sed 's/^[0-9a-f]*/00000000000000000000000000000000/' "$FAKE_GOOD_SUMS" ;;
      fail) exit 7 ;;
    esac ;;
  *"md5 "*out.dmg*) md5sum "$FAKE_DMG" | cut -d' ' -f1 ;;
  *CFBundleVersion*) echo "${FAKE_INSTALLED:-}" ;;
  *"test -f /Applications/Quake3/ioquake3") [ "${FAKE_LOOSE:-0}" = 1 ] && exit 0; exit 1 ;;
  *) ;;
esac
exit 0
EOS
cat > "$T/bin/rsync" <<'EOS'
#!/bin/sh
echo "rsync $*" >> "$FAKE_CALLS"
EOS
cat > "$T/bin/scp" <<'EOS'
#!/bin/sh
echo "scp $*" >> "$FAKE_CALLS"
for last; do :; done
cp "$FAKE_DMG" "$last"
EOS
chmod +x "$T"/bin/* "$T"/scripts/*.sh "$T"/scripts/shared.sh.clq
export FAKE_CALLS="$T/calls" PATH="$T/bin:$PATH" FAKE_DMG="$T/fake.dmg"
echo dmgbytes > "$FAKE_DMG"
export FAKE_CANON="$ROOT/tests/fixtures/macho-archs.sh"
: > "$FAKE_CALLS"

# ---- deploy.sh ------------------------------------------------------------
rm "$T/build/ioquake3-fat"
out="$(cd "$T" && RETRO_BENCH_LOCK=h1 scripts/deploy.sh h1 2>&1)"; rc=$?
[ "$rc" = 1 ] && ok "deploy: no fat binary exits 1" || bad "deploy no fat rc=$rc"
case "$out" in *"run build-fat.sh first"*) ok "deploy: says to run build-fat.sh" ;; *) bad "deploy no fat msg: $out" ;; esac
cp "$T/fat-ok" "$T/build/ioquake3-fat"
: > "$FAKE_CALLS"
out="$(cd "$T" && RETRO_BENCH_LOCK=h1 scripts/deploy.sh h1 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "deploy: full run exits 0" || { bad "deploy rc=$rc"; echo "$out"; }
grep -q 'ssh -o BatchMode=yes -o ConnectTimeout=10 .* h1 rm -f /Applications/Quake3/ioquake3$' "$FAKE_CALLS" \
  && ok "deploy: ssh uses SSH_OPTS and clears the old loose name" || bad "deploy ssh calls: $(cat "$FAKE_CALLS")"
grep -q 'rsync .*ioquake3-fat h1:/Applications/Quake3/ioquake3-bench' "$FAKE_CALLS" \
  && ok "deploy: ships the fat binary as ioquake3-bench" || bad "deploy fat rsync"
grep -q 'protocol=29' "$FAKE_CALLS" && bad "deploy: a 10.4+ host got protocol 29" || ok "deploy: no protocol flag for a new host"
: > "$FAKE_CALLS"
( cd "$T" && RETRO_BENCH_LOCK=oldhost scripts/deploy.sh oldhost >/dev/null 2>&1 )
grep -q 'rsync .*--protocol=29' "$FAKE_CALLS" && ok "deploy: a 10.3 host gets --protocol=29" || bad "deploy old host rsync flags"
( cd "$T" && RETRO_BENCH_LOCK=h1 FAKE_SSH_FAIL=1 scripts/deploy.sh h1 >/dev/null 2>&1 ); rc=$?
[ "$rc" != 0 ] && ok "deploy: a failing ssh fails the deploy" || bad "deploy ssh failure exited 0"

# ---- make-dmg.sh ----------------------------------------------------------
# Expected sums of what the fake make-app stages: ioquake3 and the dylib.
good_sums() { ( cd "$T/build/ioquake3.app" && for f in ioquake3/ioquake3.app/Contents/MacOS/ioquake3 ioquake3/ioquake3.app/Contents/MacOS/libSDL-1.2.0.dylib; do
  printf '%s  %s\n' "$(md5sum "$T/build/ioquake3.app/${f#ioquake3/ioquake3.app/}" | cut -d' ' -f1)" "$f"; done ); }
mkdir -p "$T/build/ioquake3.app"; "$T/scripts/make-app.sh"
export FAKE_GOOD_SUMS="$T/good.sums"; good_sums > "$FAKE_GOOD_SUMS"
dmg() { ( cd "$T" && RETRO_BENCH_LOCK=dmghost DMG_HOST=dmghost "$@" scripts/make-dmg.sh v9.9.9 2>&1 ); }
dmg_env() { ( cd "$T" && env RETRO_BENCH_LOCK=dmghost DMG_HOST=dmghost "$@" scripts/make-dmg.sh v9.9.9 2>&1 ); }

: > "$FAKE_CALLS"
out="$(dmg_env FAKE_SUMS=good)"; rc=$?
[ "$rc" = 0 ] && [ -f "$T/dist/ioquake3-OldMac-v9.9.9.dmg" ] && ok "make-dmg: matching sums produce the dmg" || { bad "make-dmg good rc=$rc"; echo "$out" | tail -5; }
case "$out" in *"CFBundleVersion"*) bad "make-dmg: stamp check failed on a matching version" ;; *) ok "make-dmg: bundle version stamped as the release label" ;; esac
for mode in empty wrong fail; do
  rm -f "$T/dist/"*.dmg; : > "$FAKE_CALLS"
  out="$(dmg_env FAKE_SUMS=$mode)"; rc=$?
  n="$(grep -c 'bash -s' "$FAKE_CALLS")"
  [ "$rc" = 1 ] && [ "$n" = 3 ] && ok "make-dmg: $mode checksum capture retries 3 times, then exits 1" || bad "make-dmg $mode rc=$rc attempts=$n"
  [ ! -f "$T/dist/ioquake3-OldMac-v9.9.9.dmg" ] && ok "make-dmg: $mode leaves no dmg behind" || bad "make-dmg $mode left a dmg"
done
cp "$T/fat-short" "$T/build/ioquake3-fat"
out="$(dmg_env)"; rc=$?
cp "$T/fat-ok" "$T/build/ioquake3-fat"
[ "$rc" = 1 ] && ok "make-dmg: a fat missing a slice exits 1" || bad "make-dmg missing slice rc=$rc"
out="$(cd "$T" && env -u RETRO_BENCH_LOCK -u DMG_HOST FAKE_BUSY=dmghost DMG_HOST=dmghost scripts/make-dmg.sh v9.9.9 2>&1)"; rc=$?
[ "$rc" = 1 ] && ok "make-dmg: no claimable host exits 1" || bad "make-dmg busy rc=$rc"

# ---- release-check.sh -----------------------------------------------------
echo dmg > "$T/dist/ioquake3-OldMac-v9.9.9.dmg"
rc_of() { ( cd "$T" && env "$@" RELEASE_CHECK_ASSUME_CLICKED=1 scripts/release-check.sh v9.9.9 hostA >"$T/rc.out" 2>&1 ); echo $?; }
rc="$(rc_of FAKE_INSTALLED=v9.9.9)"
grep -q "notary-precheck FAIL" "$T/rc.out" && [ -f "$T/dist/ioquake3-OldMac-v9.9.9.notary-precheck.txt" ] && ok "release-check: precheck output saved next to the dmg, FAIL only warns" || bad "release-check precheck output"
[ "$rc" = 0 ] && ok "release-check: a good install passes" || { bad "release-check good rc=$rc"; cat "$T/rc.out"; }
rc="$(rc_of FAKE_INSTALLED=v0.0.1)"
[ "$rc" = 1 ] && grep -q "has 'v0.0.1', expected v9.9.9" "$T/rc.out" && ok "release-check: a wrong installed version fails" || bad "release-check wrong version rc=$rc"
rc="$(rc_of FAKE_INSTALLED=v9.9.9 FAKE_LOOSE=1)"
[ "$rc" = 1 ] && ok "release-check: a loose ioquake3 beside the app fails" || bad "release-check loose rc=$rc"
rc="$(rc_of FAKE_INSTALLED=v9.9.9 'FAKE_LS=no executable')"
[ "$rc" = 1 ] && ok "release-check: a LaunchServices record with no executable fails" || bad "release-check ls rc=$rc"
rc="$(rc_of FAKE_INSTALLED=v9.9.9 FAKE_BUSY=hostA)"
[ "$rc" = 0 ] && grep -q "busy" "$T/rc.out" && ok "release-check: a busy host is skipped, not failed" || bad "release-check busy rc=$rc"
rc="$(rc_of FAKE_INSTALLED=v9.9.9 FAKE_SSH_FAIL=1)"
[ "$rc" = 0 ] && grep -q "unreachable" "$T/rc.out" && ok "release-check: an unreachable host is skipped" || bad "release-check unreachable rc=$rc"
rm "$T/dist/"*.dmg
rc="$(rc_of FAKE_INSTALLED=v9.9.9)"
[ "$rc" = 1 ] && ok "release-check: no dmg fails" || bad "release-check no dmg rc=$rc"
( cd "$T" && scripts/release-check.sh v9.9.9 </dev/null >/dev/null 2>&1 ); rc=$?
[ "$rc" = 1 ] && ok "release-check: no terminal and no override fails the manual gate" || bad "release-check manual gate rc=$rc"

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
