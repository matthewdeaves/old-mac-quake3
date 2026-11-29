#!/usr/bin/env bash
#
# build-gamedylibs.sh — build the three game modules (cgame, qagame, ui) as
# NATIVE dylibs for all three arches and lipo the PPC pair, producing six files
# in build/gamedylibs/:
#
#   cgameppc.dylib  qagameppc.dylib  uippc.dylib       (fat ppc750 + ppc7400)
#   cgamex86_64.dylib  qagamex86_64.dylib  uix86_64.dylib
#
# WHY: the stock ppc build already JIT-compiles the QVM bytecode to native PPC
# (vm_powerpc.c, vm_cgame/game/ui default "2"=VMI_COMPILED), so this is NOT an
# "interpreter -> native" win — it's a real-compiler-over-JIT + dropped-QVM-
# sandbox-masking win, measured at +1.3% fps on quicksilver (see docs/PROFILING.md).
#
# make-app.sh drops these into ioquake3.app/Contents/MacOS/baseq3/. On macOS that
# path is fs_apppath/baseq3 (files.c #ifdef MACOS_X), a search dir that FS_FindVM
# scans BEFORE the user's pak8.pk3 QVM — so with vm_cgame/game/ui 0 (set in the
# arch autoexec cfgs) the engine loads these instead of JIT-compiling the QVM.
# dyld selects the arch slice from the fat dylib; FS_FindVM auto-falls-back to the
# QVM if a dylib is missing, wrong-arch, or the client is on a pure server
# (!fs_numServerPaks). So the single fat .app self-selects and degrades safely.
#
# Mirrors build-fat.sh: per-slice flags match build.sh; lipo runs on mini-intel
# (no lipo on Linux); ppc cpusubtypes are re-stamped (ppc750=9, ppc7400=10) before
# lipo so a G3 loads the no-AltiVec slice and a G4 the AltiVec one. Every stamp is
# then asserted with lipo — never assume the compiler got it right.
#
# Both ppc members build against the 10.3.9 SDK at min 10.3 and the x86_64 one at
# min 10.6, matching build.sh: dyld grades by CPU subtype alone, so the OS floor
# of a slice has to be the lowest OS its CPU family can run.
#
set -euo pipefail

# Pin ONE Intel build host for the whole run and claim it, exactly as build.sh /
# build-fat.sh do — this script rsyncs, builds three slices and lipos, so it must
# hold the same box throughout and must not have another project take it midway.
# Explicit BUILD_HOST always wins. See scripts/pick-build-host.sh --status.
# HERE is resolved ONCE, up front: the EXIT trap below must still find the picker
# even if this script later cd's, and re-deriving it from $0 inside the trap would
# break silently there (the release is stderr-suppressed, so the lock would just
# leak until the stale sweep reclaimed it).
HERE="$(cd "$(dirname "$0")" && pwd)"
# Modern lipo prints PowerPC slices as "unknown" (#57); read the headers instead.
# shellcheck source=scripts/macho-archs.sh
. "$HERE/macho-archs.sh"
BUILD_HOST_CLAIMED=0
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
    "$HERE/pick-build-host.sh" --acquire "quake3 build-gamedylibs")" || {
    echo "build-gamedylibs: no free Intel build host; see scripts/pick-build-host.sh --status" >&2
    exit 1
  }
  BUILD_HOST_CLAIMED=1
  echo "==> claimed build host: $BUILD_HOST (held for all three slices + lipo)"
fi
trap '[ -z "${LOCK_HELD:-}" ] || rm -rf "$LOCK"; [ "$BUILD_HOST_CLAIMED" = 1 ] && "$HERE/pick-build-host.sh" --release "$BUILD_HOST" >/dev/null 2>&1; true' EXIT
PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
# Same owned child as build.sh; see the note there before changing it.
PROJ_REMOTE="oldmac/quake3/src"
case "$PROJ_REMOTE" in
  oldmac/quake3/src) ;;
  *) echo "build-gamedylibs: PROJ_REMOTE must be oldmac/quake3/src, got $PROJ_REMOTE" >&2; exit 3 ;;
esac
LOCK="$PROJ_LOCAL/build/.build.lock.d"
OUT="$PROJ_LOCAL/build/gamedylibs"
MODS="cgame qagame ui"

mkdir -p "$OUT"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

# mkdir lock (flock is absent on macOS); a lock whose owner pid is gone is reclaimed.
lock_acquire() {
  local dir="$1" waited=0 max="$2"
  until mkdir "$dir" 2>/dev/null; do
    if [ -s "$dir/pid" ] && ! kill -0 "$(cat "$dir/pid")" 2>/dev/null; then rm -rf "$dir"; continue; fi
    [ "$waited" -lt "$max" ] || return 1
    sleep 2; waited=$((waited + 2))
  done
  echo $$ > "$dir/pid"
}
lock_acquire "$LOCK" 900 || { echo "build-gamedylibs: lock timeout on $LOCK"; exit 1; }
LOCK_HELD=1

rsync_tree() {
  ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "mkdir -p $PROJ_REMOTE"
  rsync -az -e "ssh ${SSH_OPTS[*]}" --delete --exclude='.git' --exclude='build/' --exclude='benchmarks/' \
    --exclude='.venv/' --exclude='.claude/' --exclude='*.o' --exclude='*.d' "$PROJ_LOCAL/" "$BUILD_HOST:$PROJ_REMOTE/"
}

# $1=target(g3|g4|lion) — build the three game dylibs for one slice on mini-intel,
# pull them to $OUT/<mod><tag>.dylib and (for ppc) re-stamp the cpusubtype.
build_slice() {
  local T="$1" ARCH CC SDK CPUFLAGS tag stamp want
  case "$T" in
    g3)   ARCH=ppc;    CC=/usr/bin/gcc-4.0; SDK=/Developer/SDKs/MacOSX10.3.9.sdk
          CPUFLAGS="-isysroot $SDK -arch ppc750 -mcpu=750 -mmacosx-version-min=10.3 -O3"
          tag=g3; stamp='\x09'; want=ppc750 ;;
    g4)   ARCH=ppc;    CC=/usr/bin/gcc-4.0; SDK=/Developer/SDKs/MacOSX10.3.9.sdk
          CPUFLAGS="-isysroot $SDK -arch ppc7400 -mcpu=7400 -faltivec -mtune=7450 -mmacosx-version-min=10.3 -O3 -isystem /usr/lib/gcc/powerpc-apple-darwin10/4.0.1/include"
          tag=g4; stamp='\x0a'; want=ppc7400 ;;
    lion) ARCH=x86_64; CC=/usr/bin/clang
          CPUFLAGS="-arch x86_64 -mmacosx-version-min=10.6 -O3 -Qunused-arguments"
          tag=x86_64; stamp=; want=x86_64 ;;
    *) echo "build-gamedylibs: bad target '$T'"; exit 2 ;;
  esac
  echo "==> [$T] make game dylibs (ARCH=$ARCH)"
  ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "cd $PROJ_REMOTE
    PLATFORM=darwin ARCH=$ARCH make clean >/dev/null 2>&1 || true
    PLATFORM=darwin ARCH=$ARCH CC='$CC' CFLAGS='$CPUFLAGS' \\
      BUILD_CLIENT=0 BUILD_SERVER=0 BUILD_GAME_SO=1 BUILD_GAME_QVM=0 BUILD_MISSIONPACK=0 \\
      USE_RENDERER_DLOPEN=0 USE_CURL=0 USE_OPENAL=0 USE_CODEC_VORBIS=0 USE_LOCAL_HEADERS=1 \\
      make -j2 >/dev/null 2>&1"
  local m got
  for m in $MODS; do
    # Clear the previous artifact first — a failed scp must not leave a stale
    # dylib from an earlier run to be stamped and lipo'd as if it were fresh.
    rm -f "$OUT/${m}-${tag}.dylib"
    scp -q "${SSH_OPTS[@]}" "$BUILD_HOST:$PROJ_REMOTE/build/release-darwin-$ARCH/baseq3/${m}${ARCH}.dylib" "$OUT/${m}-${tag}.dylib"
    [ -f "$OUT/${m}-${tag}.dylib" ] || { echo "build-gamedylibs: no ${m}-${tag}.dylib retrieved"; exit 1; }
    # Apple ld stamps the generic-crt game dylib as ppc subtype 0; re-stamp so the
    # two ppc slices are distinct (else they collide in lipo and dyld mis-routes).
    if [ -n "$stamp" ]; then
      printf "$stamp" | dd of="$OUT/${m}-${tag}.dylib" bs=1 seek=11 count=1 conv=notrunc 2>/dev/null
    fi
    # Assert rather than assume. -faltivec defeats -mcpu='s stamping, and a
    # generic `ppc` member here would be graded onto every PowerPC host.
    if command -v otool >/dev/null 2>&1; then
      got=$(macho_archs "$OUT/${m}-${tag}.dylib" || true)
    else
      got=$(python3 -c "
import struct
data = open('$OUT/${m}-${tag}.dylib', 'rb').read(12)
if len(data) >= 12:
    magic = struct.unpack('>I', data[:4])[0]
    if magic == 0xfeedface:
        t, s = struct.unpack('>II', data[4:12])
        print({(18, 9): 'ppc750', (18, 10): 'ppc7400', (18, 100): 'ppc970', (18, 0): 'ppc'}.get((t, s & 0xffffff), f'cputype({t}) cpusubtype({s})'))
    elif magic == 0xcffaedfe:
        t, s = struct.unpack('<II', data[4:12])
        print({(0x01000007, 3): 'x86_64', (0x0100000c, 0): 'arm64'}.get((t, s & 0xffffff), f'cputype({t}) cpusubtype({s})'))
" 2>/dev/null || echo "")
    fi
    [ "$got" = "$want" ] || { echo "build-gamedylibs: ${m}-${tag}.dylib is '$got', want '$want'"; exit 1; }
    echo "    cpusubtype OK: ${m}-${tag}.dylib = $got"
  done
}

echo "############ build-gamedylibs: rsync + three slices ############"
rsync_tree
build_slice g3
build_slice g4
build_slice lion

echo "==> lipo ppc pairs on $BUILD_HOST -> fat <mod>ppc.dylib"
for m in $MODS; do
  scp -q "${SSH_OPTS[@]}" "$OUT/${m}-g3.dylib" "$BUILD_HOST:/tmp/${m}-g3.dylib"
  scp -q "${SSH_OPTS[@]}" "$OUT/${m}-g4.dylib" "$BUILD_HOST:/tmp/${m}-g4.dylib"
done
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "cd /tmp
  for m in $MODS; do
    lipo -create \${m}-g3.dylib \${m}-g4.dylib -output \${m}ppc.dylib
  done"
for m in $MODS; do
  scp -q "${SSH_OPTS[@]}" "$BUILD_HOST:/tmp/${m}ppc.dylib" "$OUT/${m}ppc.dylib"
  cp "$OUT/${m}-x86_64.dylib" "$OUT/${m}x86_64.dylib"
done
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "rm -f /tmp/cgame-*.dylib /tmp/qagame-*.dylib /tmp/ui-*.dylib /tmp/cgameppc.dylib /tmp/qagameppc.dylib /tmp/uippc.dylib"

# tidy the per-slice intermediates, keep only the six shipping dylibs
rm -f "$OUT"/*-g3.dylib "$OUT"/*-g4.dylib "$OUT"/*-x86_64.dylib

# Final gate: the fat ppc dylibs must carry exactly the two distinct subtypes.
# If lipo silently collapsed them (both stamped the same) a G3 would load the
# AltiVec module and trap on the first vector instruction.
for m in $MODS; do
  if command -v otool >/dev/null 2>&1; then
    got=$(macho_archs "$OUT/${m}ppc.dylib" || true)
  else
    got=$(python3 -c "
import struct
data = open('$OUT/${m}ppc.dylib', 'rb').read(4096)
magic, nfat = struct.unpack('>II', data[:8])
m = {(18,9):'ppc750',(18,10):'ppc7400'}
print(' '.join(m.get((t, s&0xffffff), f'cputype({t})') for t, s in [struct.unpack('>II', data[8+i*20:16+i*20]) for i in range(nfat)]))
" 2>/dev/null || echo "")
  fi
  [ "$got" = "ppc750 ppc7400" ] || { echo "build-gamedylibs: ${m}ppc.dylib is '$got', want 'ppc750 ppc7400'"; exit 1; }
done

echo "==> build/gamedylibs/ (six shipping dylibs):"
for f in "$OUT"/*.dylib; do
  printf '    %-22s ' "$(basename "$f")"
  if command -v otool >/dev/null 2>&1; then
    macho_archs "$f" || true
  else
    python3 -c "
import struct
data = open('$f', 'rb').read(4096)
if len(data) >= 12:
    magic = struct.unpack('>I', data[:4])[0]
    m = {(18,9):'ppc750',(18,10):'ppc7400',(18,100):'ppc970',(18,0):'ppc',(7,3):'i386',(0x01000007,3):'x86_64',(0x0100000c,0):'arm64'}
    if magic == 0xcafebabe:
        nfat = struct.unpack('>I', data[4:8])[0]
        print(' '.join(m.get((t, s&0xffffff), f'cputype({t})') for t, s in [struct.unpack('>II', data[8+i*20:16+i*20]) for i in range(nfat)]))
    elif magic == 0xfeedface:
        t, s = struct.unpack('>II', data[4:12])
        print(m.get((t, s & 0xffffff), f'cputype({t})'))
    elif magic == 0xcffaedfe:
        t, s = struct.unpack('<II', data[4:12])
        print(m.get((t, s & 0xffffff), f'cputype({t})'))
" 2>/dev/null || echo ""
  fi
done
