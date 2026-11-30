#!/usr/bin/env bash
# Fixture test for the host-facing script helpers: parallel-bench.sh (fake
# safebench.sh, so it runs on u26 with no Mac), claim-self.sh (fake picker),
# rsync-extra.sh and common.sh (fake shared.sh, fake ssh). Never reaches a Mac.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

# Sandbox repo layout: scripts/ with the real helpers and fake collaborators.
mkdir -p "$T/scripts" "$T/benchmarks"
cp "$ROOT/scripts/parallel-bench.sh" "$ROOT/scripts/claim-self.sh" "$ROOT/scripts/rsync-extra.sh" "$ROOT/scripts/common.sh" \
   "$ROOT/scripts/screenshot.sh" "$T/scripts/"
cp "$ROOT/scripts/safebench.sh" "$T/scripts/safebench.real.sh"
git -C "$T" init -q . && git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# safebench fake: fps = 100 for run 1 (cold), 200 for later runs; host "dead" prints no fps.
cat > "$T/scripts/safebench.sh" <<'EOS'
#!/bin/sh
n="$(cat "$0.$1.n" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" > "$0.$1.n"
[ "$1" = dead ] && { echo "[$1 $2] NO-FPS-LINE"; exit 1; }
f=200; [ "$n" = 1 ] && f=100
echo "[$1 $2] 10 frames 1.0 seconds $f.0 fps 1/2/3/4 ms"
EOS
chmod +x "$T/scripts/safebench.sh"

# Fake shared.sh = fake fleet-hosts.sh: rvhost is an rv351 machine whose native
# mode is 1440x900; rvnone is rv351 with no native recorded; vmhost is a VM.
cat > "$T/scripts/shared.sh" <<'EOS'
#!/bin/sh
[ "$1" = fleet-hosts.sh ] || exit 3
case "$2" in
  --os) case "$3" in old) echo 10.3 ;; new) echo 10.4 ;; *) exit 1 ;; esac ;;
  --gpu) [ "${FAKE_FLEET_DOWN:-0}" = 1 ] && exit 2; printf 'rvhost\nrvnone\n' ;;
  --native) [ "$3" = rvhost ] && echo 1440x900; exit 0 ;;
  --role) [ "$3" = vm ] && echo vmhost; exit 0 ;;
esac
EOS
chmod +x "$T/scripts/shared.sh"

# parallel-bench: median drops the cold run; NA leg fails the script.
( cd "$T" && RESES=800x600 RUNS=3 scripts/parallel-bench.sh hostA >/dev/null 2>&1 ); rc=$?
row="$(grep ',hostA,' "$T/benchmarks/results.csv" | tail -1)"
[ "$rc" = 0 ] && ok "parallel-bench: good leg exits 0" || bad "parallel-bench: good leg rc=$rc"
case "$row" in *,four,800x600,100.0,200.0,200.0,200.00,*) ok "parallel-bench: CSV row has runs and median" ;; *) bad "parallel-bench: CSV row: $row" ;; esac
( cd "$T" && RESES=800x600 RUNS=1 scripts/parallel-bench.sh dead >/dev/null 2>&1 ); rc=$?
[ "$rc" = 1 ] && ok "parallel-bench: NA leg exits 1" || bad "parallel-bench: NA leg rc=$rc"
( cd "$T" && scripts/parallel-bench.sh >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "parallel-bench: no hosts is a usage error" || bad "parallel-bench: no hosts rc=$rc"
( cd "$T" && scripts/parallel-bench.sh --bogus x >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "parallel-bench: unknown flag exits 2" || bad "parallel-bench: unknown flag rc=$rc"

# claim_self: re-execs under the picker unless the same host is already claimed.
cat > "$T/scripts/pick-bench-host.sh" <<'EOS'
#!/bin/sh
echo "PICK $*"
EOS
chmod +x "$T/scripts/pick-bench-host.sh"
cat > "$T/scripts/t.sh" <<'EOS'
#!/bin/bash
. "$(dirname "${BASH_SOURCE[0]}")/claim-self.sh"
claim_self "$1" lbl "$0" "$@"
echo BODY
EOS
chmod +x "$T/scripts/t.sh"
out="$(env -u RETRO_BENCH_LOCK "$T/scripts/t.sh" h1 2>&1)"
case "$out" in "PICK --run h1 lbl -- $T/scripts/t.sh h1") ok "claim_self: re-execs under the picker" ;; *) bad "claim_self: $out" ;; esac
out="$(RETRO_BENCH_LOCK=h1 "$T/scripts/t.sh" h1 2>&1)"
[ "$out" = BODY ] && ok "claim_self: same-host claim is reentrant" || bad "claim_self reentrant: $out"
out="$(RETRO_BENCH_LOCK=other "$T/scripts/t.sh" h1 2>&1)"
case "$out" in PICK*) ok "claim_self: a claim on another host does not skip" ;; *) bad "claim_self other: $out" ;; esac
out="$(BENCH_NO_LOCK=1 env -u RETRO_BENCH_LOCK "$T/scripts/t.sh" h1 2>&1)"
[ "$out" = BODY ] && ok "claim_self: BENCH_NO_LOCK skips" || bad "claim_self BENCH_NO_LOCK: $out"

# rsync_extra: protocol 29 only for a 10.3 host.
# shellcheck source=../scripts/rsync-extra.sh
. "$T/scripts/rsync-extra.sh"
[ "$(rsync_extra old)" = "--protocol=29" ] && ok "rsync_extra: 10.3 gets protocol 29" || bad "rsync_extra old"
[ -z "$(rsync_extra new)" ] && ok "rsync_extra: 10.4 gets nothing" || bad "rsync_extra new"
[ -z "$(rsync_extra unknown)" ] && ok "rsync_extra: unknown host gets nothing" || bad "rsync_extra unknown"

# res_guard (E7.2): an rv351 host runs only at its recorded native mode.
( cd "$T" && RESES=1440x900 RUNS=1 scripts/parallel-bench.sh rvhost >/dev/null 2>&1 ); rc=$?
[ "$rc" = 0 ] && ok "res_guard: rv351 host at its native mode runs" || bad "res_guard native rc=$rc"
( cd "$T" && RESES="1440x900 1024x768" RUNS=1 scripts/parallel-bench.sh rvhost >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "res_guard: rv351 host at a non-native mode is refused" || bad "res_guard non-native rc=$rc"
( cd "$T" && RESES=1440x900 RUNS=1 scripts/parallel-bench.sh rvnone >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "res_guard: rv351 host with no native recorded is refused" || bad "res_guard no native rc=$rc"
( cd "$T" && FAKE_FLEET_DOWN=1 RESES=1440x900 RUNS=1 scripts/parallel-bench.sh hostA >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "res_guard: unreadable fleet table refuses" || bad "res_guard fleet down rc=$rc"
( cd "$T" && RETRO_BENCH_LOCK=rvhost scripts/safebench.real.sh rvhost 1024x768 >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "safebench: refuses a non-native mode on rv351 before any ssh" || bad "safebench guard rc=$rc"
( cd "$T" && RETRO_BENCH_LOCK=rvhost SHOT_RES=1024x768 scripts/screenshot.sh rvhost >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "screenshot: refuses a non-native mode on rv351 before any ssh" || bad "screenshot guard rc=$rc"

# gcc14_home / claim_build_host with fake ssh and picker.
mkdir -p "$T/bin"
cat > "$T/bin/ssh" <<'EOS'
#!/bin/sh
case "$*" in
  *gcc14-ppc-objc*) [ "$FAKE_GCC14" = 1 ] && echo /home/x ;;
  *"test -f '"*assert.h*) for d in $FAKE_SDKS; do case "$*" in *"'$d/usr/include/assert.h'"*) exit 0 ;; esac; done; exit 1 ;;
esac
exit 0
EOS
chmod +x "$T/bin/ssh"
cat > "$T/scripts/pick-build-host.sh" <<'EOS'
#!/bin/sh
case "$1" in --acquire) echo buildhost ;; --acquire-host) [ "${FAKE_BUSY:-0}" = 1 ] && exit 1 ;; esac
EOS
chmod +x "$T/scripts/pick-build-host.sh"
out="$(PATH="$T/bin:$PATH" FAKE_GCC14=1 bash -c '. "$1"; gcc14_home h' _ "$T/scripts/common.sh")"
[ "$out" = /home/x ] && ok "gcc14_home: toolchain present prints the remote home" || bad "gcc14_home present: $out"
out="$(PATH="$T/bin:$PATH" FAKE_GCC14=0 bash -c '. "$1"; gcc14_home h' _ "$T/scripts/common.sh")"
[ -z "$out" ] && ok "gcc14_home: no toolchain prints nothing" || bad "gcc14_home absent: $out"
out="$(PATH="$T/bin:$PATH" FAKE_SDKS="/home/x/SDKs/MacOSX10.3.9.sdk /Developer/SDKs/MacOSX10.3.9.sdk" bash -c '. "$1"; gcc14_sdk h /home/x' _ "$T/scripts/common.sh")"
[ "$out" = /home/x/SDKs/MacOSX10.3.9.sdk ] && ok "gcc14_sdk: the copy under the toolchain's home wins" || bad "gcc14_sdk home copy: $out"
out="$(PATH="$T/bin:$PATH" FAKE_SDKS="/Developer/SDKs/MacOSX10.3.9.sdk" bash -c '. "$1"; gcc14_sdk h /home/x' _ "$T/scripts/common.sh")"
[ "$out" = /Developer/SDKs/MacOSX10.3.9.sdk ] && ok "gcc14_sdk: a cleared ~/SDKs falls back to Xcode's /Developer/SDKs" || bad "gcc14_sdk fallback: $out"
out="$(PATH="$T/bin:$PATH" FAKE_SDKS="" bash -c '. "$1"; gcc14_sdk h /home/x' _ "$T/scripts/common.sh")"
[ -z "$out" ] && ok "gcc14_sdk: no SDK with headers prints nothing" || bad "gcc14_sdk none: $out"
out="$(env -u BUILD_HOST bash -c '. "$1"; claim_build_host t >/dev/null; echo "$BUILD_HOST $BUILD_HOST_CLAIMED"' _ "$T/scripts/common.sh")"
[ "$out" = "buildhost 1" ] && ok "claim_build_host: picks and claims a host" || bad "claim_build_host pick: $out"
out="$(BUILD_HOST=pinned BUILD_HOST_PRECLAIMED=1 bash -c '. "$1"; claim_build_host t >/dev/null; echo "$BUILD_HOST $BUILD_HOST_CLAIMED"' _ "$T/scripts/common.sh")"
[ "$out" = "pinned 0" ] && ok "claim_build_host: a pre-claimed host is not claimed again" || bad "claim_build_host preclaimed: $out"
BUILD_HOST=pinned FAKE_BUSY=1 bash -c '. "$1"; claim_build_host t' _ "$T/scripts/common.sh" >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && ok "claim_build_host: a busy pinned host fails" || bad "claim_build_host busy rc=$rc"

# slice_flags: the one table build.sh and build-gamedylibs.sh share.
out="$(bash -c '. "$1"; slice_flags g4 && echo "$ARCH $SUBTYPE $VMIN $CC"' _ "$T/scripts/common.sh")"
[ "$out" = "ppc ppc7400 10.3 /usr/bin/gcc-4.0" ] && ok "slice_flags: g4 is ppc7400 at min 10.3" || bad "slice_flags g4: $out"
out="$(bash -c '. "$1"; slice_flags g3 && echo "$CPUFLAGS"' _ "$T/scripts/common.sh")"
case "$out" in *"-arch ppc750"*"-O3") ok "slice_flags: g3 flags stamp ppc750" ;; *) bad "slice_flags g3: $out" ;; esac
out="$(bash -c '. "$1"; slice_flags lion && echo "$ARCH $SUBTYPE $VMIN"' _ "$T/scripts/common.sh")"
[ "$out" = "x86_64 x86_64 10.6" ] && ok "slice_flags: lion is x86_64 at min 10.6" || bad "slice_flags lion: $out"
bash -c '. "$1"; slice_flags arm64' _ "$T/scripts/common.sh"; rc=$?
[ "$rc" = 2 ] && ok "slice_flags: an unknown target returns 2" || bad "slice_flags unknown rc=$rc"

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
