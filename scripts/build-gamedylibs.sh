#!/usr/bin/env bash
#
# build-gamedylibs.sh [arm64] - the native cgame, qagame and ui dylibs in
# build/gamedylibs/: cgame/qagame/ui + ppc (fat ppc750+ppc7400) and x86_64, built
# on a claimed Intel host; or, with `arm64`, the three arm64 ones, built locally
# on an Apple Silicon Mac. Why and how they load: docs/adr/0008 (native modules),
# docs/adr/0003 (re-stamp and assert), docs/adr/0017 (arm64, vmMain).
#
set -euo pipefail

# HERE is resolved up front: the EXIT trap below must still find the picker
# after any cd.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
. "$HERE/common.sh"

# Native arm64 on Apple Silicon: the Intel build hosts cannot make arm64.
# BUILD_MISSIONPACK=0 (we ship baseq3 only). CFLAGS and SHLIBLDFLAGS are make
# arguments because the Makefile assigns both itself; -Wl,-U,_com_altivec stays
# because the modules reference com_altivec and the engine supplies it. The
# modules are signed: an unsigned arm64 Mach-O is SIGKILLed on load, and a
# module that fails to load is silently replaced by the QVM.
build_arm64_local() {
  local proj vmin="$Q3_ARM64_MIN" out m f got
  proj="$(cd "$HERE/.." && pwd)"; out="$proj/build/gamedylibs"
  [ "$(uname -m)" = "arm64" ] || { echo "build-gamedylibs: arm64 needs an Apple Silicon Mac (uname -m says $(uname -m))" >&2; exit 1; }
  mkdir -p "$out"
  echo "==> building cgame/qagame/ui (arm64, macOS $vmin)"
  ( cd "$proj" && PLATFORM=darwin ARCH=arm64 make clean >/dev/null 2>&1 || true )
  ( cd "$proj" && PLATFORM=darwin ARCH=arm64 CC=/usr/bin/clang \
      CFLAGS="-arch arm64 -mmacosx-version-min=$vmin -O3 -Qunused-arguments" \
      BUILD_CLIENT=0 BUILD_SERVER=0 BUILD_GAME_SO=1 BUILD_GAME_QVM=0 \
      BUILD_MISSIONPACK=0 USE_CURL=0 USE_OPENAL=0 USE_CODEC_VORBIS=0 USE_LOCAL_HEADERS=1 \
      make -j"$(sysctl -n hw.ncpu)" HAVE_VM_COMPILED= NOTSHLIBCFLAGS= \
        SHLIBLDFLAGS="-dynamiclib -arch arm64 -mmacosx-version-min=$vmin -Wl,-U,_com_altivec" )
  for m in cgame qagame ui; do
    f="$out/${m}arm64.dylib"
    cp "$proj/build/release-darwin-arm64/baseq3/${m}arm64.dylib" "$f" || { echo "build-gamedylibs: make produced no ${m}arm64.dylib" >&2; exit 1; }
    chmod u+w "$f"; strip -x "$f"
    codesign --force --sign - "$f"; codesign --verify --verbose=1 "$f"
    got=$(lipo -info "$f" | sed 's/.*: //' | tr -d ' ')
    [ "$got" = "arm64" ] || { echo "build-gamedylibs: ${m} is '$got', want 'arm64'" >&2; exit 1; }
    echo "    ${m}arm64.dylib  $got"
  done
}
if [ "${1:-}" = arm64 ]; then build_arm64_local; exit 0; fi

claim_build_host "build-gamedylibs"
trap '[ -z "${LOCK_HELD:-}" ] || rm -rf "$LOCK"; [ "$BUILD_HOST_CLAIMED" = 1 ] && "$HERE/pick-build-host.sh" --release "$BUILD_HOST" >/dev/null 2>&1; true' EXIT
PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
# Same owned child as build.sh.
PROJ_REMOTE="oldmac/quake3/src"
case "$PROJ_REMOTE" in
  oldmac/quake3/src) ;;
  *) echo "build-gamedylibs: PROJ_REMOTE must be oldmac/quake3/src, got $PROJ_REMOTE" >&2; exit 3 ;;
esac
LOCK="$PROJ_LOCAL/build/.build.lock.d"
OUT="$PROJ_LOCAL/build/gamedylibs"
MODS="cgame qagame ui"

mkdir -p "$OUT"

lock_acquire "$LOCK" 900 || { echo "build-gamedylibs: lock timeout on $LOCK"; exit 1; }
LOCK_HELD=1

rsync_tree() {
  ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "mkdir -p $PROJ_REMOTE"
  rsync -az -e "ssh ${SSH_OPTS[*]}" --delete --exclude='.git' --exclude='build/' --exclude='benchmarks/' \
    --exclude='.venv/' --exclude='.claude/' --exclude='*.o' --exclude='*.d' "$PROJ_LOCAL/" "$BUILD_HOST:$PROJ_REMOTE/"
}

# $1=target(g3|g4|lion) - build the three game dylibs for one slice on the build host,
# pull them to $OUT/<mod>-<tag>.dylib and (for ppc) re-stamp the cpusubtype.
build_slice() {
  local T="$1" tag stamp
  slice_flags "$T" || { echo "build-gamedylibs: bad target '$T'"; exit 2; }
  case "$T" in g3) tag=g3; stamp='\x09' ;; g4) tag=g4; stamp='\x0a' ;; *) tag=x86_64; stamp= ;; esac
  local want="$SUBTYPE"
  echo "==> [$T] make game dylibs (ARCH=$ARCH)"
  ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "cd $PROJ_REMOTE
  ${SDK_PREP:+$SDK_PREP || exit 1}
    PLATFORM=darwin ARCH=$ARCH make clean >/dev/null 2>&1 || true
    PLATFORM=darwin ARCH=$ARCH CC='$CC' CFLAGS=\"$CPUFLAGS\" \\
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
    # Apple ld stamps the game dylib ppc subtype 0; re-stamp so the two ppc slices differ.
    if [ -n "$stamp" ]; then
      printf "$stamp" | dd of="$OUT/${m}-${tag}.dylib" bs=1 seek=11 count=1 conv=notrunc 2>/dev/null
    fi
    got=$("$HERE/macho-archs.sh" "$OUT/${m}-${tag}.dylib" || true)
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
  got=$("$HERE/macho-archs.sh" "$OUT/${m}ppc.dylib" || true)
  [ "$got" = "ppc750 ppc7400" ] || { echo "build-gamedylibs: ${m}ppc.dylib is '$got', want 'ppc750 ppc7400'"; exit 1; }
done

echo "==> build/gamedylibs/ (six shipping dylibs):"
for f in "$OUT"/*.dylib; do
  printf '    %-22s ' "$(basename "$f")"
  "$HERE/macho-archs.sh" "$f" || true
done
