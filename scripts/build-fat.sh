#!/usr/bin/env bash
#
# build-fat.sh — build the four cross-buildable ioquake3 slices and lipo them
# into one fat binary. Adapted from ~/quakespasm/scripts.
#
# Built here: ppc750, ppc7400, x86_64, i386. Fused as well, when present:
# arm64, which no Intel mini can build and which scripts/build-arm64.sh
# produces separately. So a full release fat has FIVE slices, not three.
# Verify with `lipo -archs`, never from a comment.
# This is the only binary we deploy. dyld picks the slice per CPU at runtime;
# multi-subtype ppc lipo (ppc750 + ppc7400) is proven to work by QuakeSpasm.
#
# Validated — produces the shipping fat binary for the whole fleet (g3 and g4
# both against the 10.3.9 SDK at min 10.3, lion x86_64 at min 10.6, lipo'd with
# re-stamped and asserted ppc cpusubtypes).
#
# NEVER run this piped through `| tail` (or anything else) without `set -o
# pipefail` first: without it, a shell reports the PIPELINE's exit status
# (the last command's — tail's, 0), not this script's, so a real failure here
# (e.g. a stale arm64 slice below, which exits 1 and skips the lipo entirely)
# reads as success. Bit an agent on 2026-09-25: build/ioquake3-fat was not
# regenerated, `build-fat.sh | tail -80` still reported exit 0. old-mac-quake3#67.
#
set -euo pipefail
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PROJ_LOCAL/build"
# Belt-and-suspenders freshness check (this script's own exit-1 paths already
# cover the known stale/missing cases; this catches any future path that
# forgets to). Compared at the end against build/ioquake3-fat's mtime.
BUILD_FAT_START_TS="$(date +%s)"

# Source hashing for the arm64 slice. See scripts/source-stamp.sh, which is a
# byte-identical copy of the canonical file in old-mac-build-host; a drift check
# enforces that, so do not edit it here.
#
# THE EXCLUDE LIST IS THIS REPO'S, not the primitive's. It has no default on
# purpose. These four names mirror scripts/build.sh's rsync excludes, so what is
# hashed is what is shipped to the mini: anything outside the set cannot affect a
# build, anything inside it must change the hash. build/ is this repo's build
# output living inside the source tree, and hashing it would move the hash
# whenever a build had run.
# shellcheck source=/dev/null
. "$("$HERE/shared.sh" --resolve source-stamp.sh)"
Q3_STAMP_EXCLUDES='.git/
build/
benchmarks/
.venv/
*.o
*.d'

# Remote scratch dir for the lipo step, and the host claim, both undone on any exit.
RDIR="/tmp/q3fat.$$"
CLAIMED=
RDIR_MADE=
cleanup_exit() {
  [ -z "$RDIR_MADE" ] || ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "rm -rf $RDIR" >/dev/null 2>&1
  [ -z "$CLAIMED" ] || "$HERE/pick-build-host.sh" --release "$BUILD_HOST" >/dev/null 2>&1
  return 0
}
trap cleanup_exit EXIT

# Pin ONE Intel build host for the whole fat build and claim it up front, so all
# four cross-built slices and the final lipo use the same mini and no sister project
# (Q1/Q2/Half-Life) takes the box between slices. Explicit BUILD_HOST always wins.
if [ -z "${BUILD_HOST:-}" ]; then
  # Export a claim nonce BEFORE the acquire so the EXIT trap below releases with
  # the same one. Without it the picker falls back to matching user@host:repo,
  # which is identical for two sessions in this repo, and either could drop the
  # other's lock. old-mac-build-host#7.
  #
  # It must be exported, not just set: the release runs from a trap, and if the
  # nonce did not reach it the picker would meet a claim= it cannot match and
  # strand the lock until the 90 minute reclaim. That round trip is the test.
  export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
  BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" \
    "$HERE/pick-build-host.sh" --acquire "quake3 build-fat")" || {
    echo "build-fat.sh: no free Intel build host; see scripts/pick-build-host.sh --status" >&2
    exit 1
  }
  export BUILD_HOST
  CLAIMED=1
  echo "==> claimed build host: $BUILD_HOST (held for all four slices + lipo)"
else
  export BUILD_HOST
  # A pre-set BUILD_HOST used to mean "trust that whoever set this already
  # claimed it" with no way to tell an outer wrapper (fine) from a session
  # pinning a host directly (not fine): the latter ran a real build with the
  # lock never taken at all. Issue #34. BUILD_HOST_PRECLAIMED is the actual
  # "an outer caller holds this" signal now; a session setting BUILD_HOST on
  # its own does not set it, so it falls into the claim branch below.
  if [ "${BUILD_HOST_PRECLAIMED:-0}" = 1 ]; then
    echo "==> using pre-claimed build host: $BUILD_HOST"
  else
    export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
    "$HERE/pick-build-host.sh" --acquire-host "$BUILD_HOST" "quake3 build-fat" >/dev/null || {
      echo "build-fat.sh: $BUILD_HOST is not available; see scripts/pick-build-host.sh --status $BUILD_HOST" >&2
      exit 1
    }
    CLAIMED=1
    echo "==> claimed caller-pinned build host: $BUILD_HOST (held for all four slices + lipo)"
  fi
fi
# Tell the build.sh calls below the host is already claimed for this whole
# run, whichever branch above got us here - same purpose as RETRO_BENCH_LOCK
# elsewhere in this repo, scoped to the build-host picker instead.
export BUILD_HOST_PRECLAIMED=1

# Clear last run's slices first: if a build.sh invocation fails we must not lipo
# a stale ioquake3-<target> from an earlier commit into the shipping fat.
#
# NOT build/ioquake3-arm64: this script cannot build it (no mini can), so it is
# produced separately by scripts/build-arm64.sh and would be destroyed here for
# no reason. It is picked up below if it exists.
rm -f "$OUT"/ioquake3-g3 "$OUT"/ioquake3-g4 "$OUT"/ioquake3-lion "$OUT"/ioquake3-i386 "$OUT"/ioquake3-fat

# Serialize the four cross-built slices (build.sh flocks anyway; this just
# sequences them).
for T in g3 g4 lion i386; do
  echo "############ building slice: $T ############"
  "$HERE/build.sh" "$T"
done

for T in g3 g4 lion i386; do
  test -f "$OUT/ioquake3-$T" || { echo "build-fat.sh: missing slice build/ioquake3-$T"; exit 1; }
done

# arm64 is OPTIONAL, and its absence is a Rosetta 2 downgrade rather than a
# fault: a fat with no arm64 member still runs on Apple Silicon, via the x86_64
# slice. Say which of the two happened either way, so a release is never
# silently short a slice. scripts/build-arm64.sh produces it.
SLICES="ioquake3-g3 ioquake3-g4 ioquake3-lion ioquake3-i386"
WANT="ppc750 ppc7400 i386 x86_64"
if [ -f "$OUT/ioquake3-arm64" ]; then
  # Existence is not currency. This used to be the whole check, and it would
  # fuse an arm64 slice built from source that has since moved, printing a
  # success line while doing it. Issue #20.
  #
  # A mismatch is refused rather than warned about: it is a PROVEN stale slice,
  # and the shipping fat binary is the one artifact where quietly carrying old
  # code is worst. A missing stamp is refused too but named differently, because
  # it is a different situation: not proven stale, just not proven current.
  _want_stamp="$(source_stamp_compute "$PROJ_LOCAL" "$Q3_STAMP_EXCLUDES")"
  # Capture the status explicitly. Reading $? inside an else branch is ambiguous
  # under set -e, and the two failure codes have to be told apart: 1 is stale,
  # 3 is no stamp at all.
  _stamp_rc=0
  source_stamp_verify "$OUT/.arm64-stamp" "$_want_stamp" || _stamp_rc=$?
  if [ "$_stamp_rc" -ne 0 ]; then
    case "$_stamp_rc" in
      3) echo "build-fat.sh: build/ioquake3-arm64 has NO source stamp, so it" >&2
         echo "  cannot be shown to match this tree. Re-run scripts/build-arm64.sh" >&2
         echo "  on the orchestration Mac, or delete build/ioquake3-arm64 to fuse" >&2
         echo "  four slices deliberately." >&2 ;;
      *) echo "build-fat.sh: build/ioquake3-arm64 is STALE. It was built from" >&2
         echo "  different source than this tree." >&2
         echo "    tree now : $_want_stamp" >&2
         echo "    slice    : $(source_stamp_read "$OUT/.arm64-stamp")" >&2
         echo "  Re-run scripts/build-arm64.sh on the orchestration Mac." >&2 ;;
    esac
    exit 1
  fi
  SLICES="$SLICES ioquake3-arm64"
  WANT="$WANT arm64"
  echo "==> arm64 slice present and current, fusing five"
else
  echo "==> NO arm64 slice (build/ioquake3-arm64 absent), fusing four"
  echo "    Apple Silicon will run the x86_64 slice under Rosetta 2."
  echo "    Run scripts/build-arm64.sh on the orchestration Mac to include it."
fi

echo "==> lipo on $BUILD_HOST"
RDIR_MADE=1
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "mkdir -m 700 $RDIR"
# shellcheck disable=SC2086  # SLICES is a deliberate word-split list
( cd "$OUT" && scp -q "${SSH_OPTS[@]}" $SLICES "$BUILD_HOST:$RDIR/" )
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "cd $RDIR
  lipo -create $SLICES -output ioquake3-fat
  lipo -info ioquake3-fat"
scp -q "${SSH_OPTS[@]}" "$BUILD_HOST:$RDIR/ioquake3-fat" "$OUT/ioquake3-fat"

# Lion's lipo WRITES an arm64 member correctly but cannot NAME it, so the
# remote lipo -info above prints "cputype (16777228)" for that slice. That is
# cosmetic. The gate below decodes numeric headers on this workstation.
#
# Compared as a SET, not as a string. lipo lists members in the order they were
# fused, not in any canonical order, so an ordered compare asserts the argument
# order of the lipo call rather than the contents of the file. That is exactly
# how this gate broke when the i386 slice was added: the slice was fused
# correctly and the build still failed, on 'ppc750 ppc7400 x86_64 i386' not
# matching a hardcoded 'ppc750 ppc7400 x86_64'.
if command -v otool >/dev/null 2>&1; then
  . "$HERE/macho-archs.sh"
  GOT=$(macho_archs "$OUT/ioquake3-fat")
else
  GOT=$(python3 -c "
import struct
data = open('$OUT/ioquake3-fat', 'rb').read(4096)
magic, nfat = struct.unpack('>II', data[:8])
m = {(18,9):'ppc750',(18,10):'ppc7400',(18,100):'ppc970',(18,0):'ppc',(7,3):'i386',(0x01000007,3):'x86_64',(0x0100000c,0):'arm64',(0x0100000c,2):'arm64'}
print(' '.join(m.get((t, s&0xffffff), f'cputype({t})') for t, s in [struct.unpack('>II', data[8+i*20:16+i*20]) for i in range(nfat)]))
" 2>/dev/null || echo "")
fi
GOT_SET=$(printf '%s\n' $GOT | LC_ALL=C sort | tr '\n' ' ')
WANT_SET=$(printf '%s\n' $WANT | LC_ALL=C sort | tr '\n' ' ')
[ "$GOT_SET" = "$WANT_SET" ] || {
  echo "build-fat.sh: fat is '$GOT', want the set '$WANT'"; exit 1; }

# A generic `ppc` member would be graded onto EVERY PowerPC host and shadow the
# right slice, so assert its absence explicitly rather than relying on the
# string compare above to have caught it.
case " $GOT " in
  *" ppc "*) echo "build-fat.sh: fat contains a generic ppc member"; exit 1;;
esac

# Freshness assert (see the BUILD_FAT_START_TS comment near the top): every
# exit-1 path above already stops before this point, so this should never
# trip. It exists for the path nobody has written yet.
FAT_MTIME="$(stat -c %Y "$OUT/ioquake3-fat" 2>/dev/null || stat -f %m "$OUT/ioquake3-fat" 2>/dev/null || echo 0)"
if [ "$FAT_MTIME" -lt "$BUILD_FAT_START_TS" ]; then
  echo "build-fat.sh: build/ioquake3-fat predates this run (mtime $FAT_MTIME <" \
    "start $BUILD_FAT_START_TS) -- refusing to call this done" >&2
  exit 1
fi

echo "==> fat binary -> build/ioquake3-fat"
echo "    architectures: $GOT"
file "$OUT/ioquake3-fat" | sed 's/^/    /'
