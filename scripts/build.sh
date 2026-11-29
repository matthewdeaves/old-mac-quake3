#!/usr/bin/env bash
#
# build.sh <g3|g4|lion|i386>: cross-compile ONE ioquake3 slice on a cross-build
# host. Adapted from ~/quakespasm/scripts/build.sh.
#
# IMPORTANT: ioquake3 uses its own top-level `Makefile` (env-var driven),
# NOT Quake/Makefile.darwin like QuakeSpasm. Baseline is the last SDL 1.2
# commit (branch master, rooted at 4432a80a); see ../CLAUDE.md.
#
# VALIDATED — this builds each of the four cross-buildable slices and they run
# on real hardware (arm64 is built by scripts/build-arm64.sh, not here). The
# two items that were open at kickoff are both resolved (2026-05-26): the fat
# SDL 1.2 dylib is QuakeSpasm's Panther-safe 1.2.15 with SDLMain.m compiled
# from source (the bundled 10.4+ libSDLmain.a SIGSEGVs on Panther), and 2013
# ioquake3 compiles clean against the 10.3.9 SDK with gcc-4.0. See ../CLAUDE.md
# for the resolved-items list and ../MISTAKES.md for the SDL detail.
#
set -euo pipefail

TARGET="${1:?usage: build.sh <g3|g4|lion|i386>}"
PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
# <build host>:oldmac/quake3/src/ (old-mac-quake3#50, old-mac-build-host#73: nothing
# loose in a fleet Mac's home). Only this one owned child: the rsync below runs
# --delete, and ~/oldmac itself also holds old-mac-halflife's tree, the SDL trees
# and oldmac/quake2. Never widen it to oldmac/ or point it at a sister port.
# src/, not oldmac/quake3 itself: the shared deploy-dmg.sh keeps its state in
# oldmac/quake3/deploy on every host, the minis included, and this --delete
# would wipe it mid-deploy.
PROJ_REMOTE="oldmac/quake3/src"
case "$PROJ_REMOTE" in
  oldmac/quake3/src) ;;
  *) echo "build.sh: PROJ_REMOTE must be oldmac/quake3/src, got $PROJ_REMOTE" >&2; exit 3 ;;
esac

# The cross-build host is any idle Intel build host from the fleet table.
# When the caller has not pinned one, ask pick-build-host.sh for a host that is
# reachable and idle, and CLAIM it for the duration so nothing takes it mid-build.
# The claim is a lock ON the host, so it is visible to the Q1/Q2/Half-Life sister
# projects too — the lock below only serialises builds from THIS checkout.
# build-fat.sh pins BUILD_HOST for all four slices, so this only fires for a
# standalone build.sh run.
# shellcheck source=common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
claim_build_host "build.sh $TARGET"
trap '[ -z "${LOCK_HELD:-}" ] || rm -rf "$LOCK"; [ "$BUILD_HOST_CLAIMED" = 1 ] && "$PROJ_LOCAL/scripts/pick-build-host.sh" --release "$BUILD_HOST" >/dev/null 2>&1; true' EXIT

LOCK="$PROJ_LOCAL/build/.build.lock.d"

mkdir -p "$PROJ_LOCAL/build"

# Serialize g3+g4: both are ARCH=ppc, rsync to the same remote tree and make
# in the same dir; concurrent runs race .o files and stamp the wrong CPU
# subtype (a g3 binary that reports ppc7400 crashes in AppKit on Panther).

lock_acquire "$LOCK" 600 || { echo "build.sh: lock timeout on $LOCK"; exit 1; }
LOCK_HELD=1

GCC14_HOME="$(gcc14_home "$BUILD_HOST")"
case "$TARGET" in
  g3)
    ARCH=ppc; SDK=/Developer/SDKs/MacOSX10.3.9.sdk; VMIN=10.3; SUBTYPE=ppc750
    if [ -n "$GCC14_HOME" ]; then
      # GCC14 cross-compiler path (#39, build-host). Apple's own gcc-4.0
      # does not exist on Sequoia at all - this is a different toolchain,
      # not just a different SDK path. Recipe proven end-to-end by
      # old-mac-quakespasm#37 (same SDK, same toolchain install) before
      # being adapted here; see scripts/gcc14-ptrdiff-compat.h for the
      # ptrdiff_t shim this path needs and why.
      #
      # gcc14-ppc-objc, NOT gcc14-ppc: the plain toolchain has no cc1obj,
      # so sys_osx.m / SDLMain.m cannot compile on it at all. Hardcoded
      # $GCC14_HOME is the build host's home: this string is expanded HERE
      # before being embedded in the remote ssh/make command below.
      CC14BASE="$GCC14_HOME/gcc14-ppc-objc"
      GCCINCBASE="$CC14BASE/lib/gcc/powerpc-apple-darwin8/14.2.0"
      SDK="$GCC14_HOME/SDKs/MacOSX10.3.9.sdk"
      CC="$CC14BASE/bin/powerpc-apple-darwin8-gcc"
      # -nostdinc + explicit -isystem order: without it GCC14's own
      # fixincludes pulls a mismatched machine/ansi.h regardless of SDK.
      # -fnext-runtime: this GCC defaults to the GNU ObjC runtime, which
      # cannot talk to real Cocoa/Foundation; applies repo-wide via CFLAGS
      # since ioquake3's Makefile has no separate OBJCFLAGS - harmless on
      # the .c files it also touches.
      # -Wno-error=incompatible-pointer-types: rend2 passes a uint32_t* where
      # code/SDL12/include/SDL_opengl.h's own `typedef unsigned long GLuint`
      # wants a GLuint* (tr_bsp.c R_MergeLeafSurfaces). Same 4-byte type on
      # this 32-bit target either way - Apple's gcc-4.0 only ever warned on
      # it; GCC14 makes this class of mismatch a hard error by default. Flag
      # only, no source change - downgrades it back to a warning.
      CPUFLAGS="-isysroot $SDK -arch ppc -mcpu=750 -mmacosx-version-min=$VMIN -O3 -nostdinc -isystem $GCCINCBASE/include -isystem $GCCINCBASE/../../../../powerpc-apple-darwin8/include -isystem $SDK/usr/include -iframework $SDK/System/Library/Frameworks -include scripts/gcc14-ptrdiff-compat.h -fnext-runtime -Wno-error=incompatible-pointer-types"
    else
      CC=/usr/bin/gcc-4.0
      # -arch ppc750 stamps cpusubtype 9 AND leaves __ALTIVEC__ undefined,
      # so no AltiVec instructions reach the 449 MHz G3 (no vector unit).
      CPUFLAGS="-isysroot $SDK -arch ppc750 -mcpu=750 -mmacosx-version-min=$VMIN -O3"
    fi ;;
  g4)
    ARCH=ppc; SDK=/Developer/SDKs/MacOSX10.3.9.sdk; VMIN=10.3; SUBTYPE=ppc7400
    # 10.3.9 SDK at min 10.3, NOT 10.4u/min-10.4, on both toolchain paths:
    # dyld grades slices by CPU subtype alone, so a G4 on Panther is handed
    # this slice with no fallback to the min-10.3 ppc750 one. A 10.4-built
    # slice is simply dead there. AltiVec codegen is independent of the SDK,
    # so this costs nothing on Tiger.
    if [ -n "$GCC14_HOME" ]; then
      # GCC14 cross-compiler path (#39, build-host) - see the g3 case above
      # for the ansi.h/ptrdiff_t/ObjC-runtime rationale, identical here
      # since this is the same 10.3.9 SDK and same toolchain install. GCC14
      # bundles its own altivec.h (found via -isystem $GCCINCBASE/include
      # above); code/client/snd_mix.c's own include guard was fixed to
      # actually pull it in on this path (df911b97).
      #
      # -maltivec -mabi=altivec, NOT -faltivec: FSF GCC's flag spelling,
      # not Apple gcc's. cpusubtype is patched post-link below regardless
      # of what -arch/-mcpu produces here, same as the Apple-toolchain path.
      CC14BASE="$GCC14_HOME/gcc14-ppc-objc"
      GCCINCBASE="$CC14BASE/lib/gcc/powerpc-apple-darwin8/14.2.0"
      SDK="$GCC14_HOME/SDKs/MacOSX10.3.9.sdk"
      CC="$CC14BASE/bin/powerpc-apple-darwin8-gcc"
      CPUFLAGS="-isysroot $SDK -arch ppc -mcpu=7400 -maltivec -mabi=altivec -mmacosx-version-min=$VMIN -O3 -nostdinc -isystem $GCCINCBASE/include -isystem $GCCINCBASE/../../../../powerpc-apple-darwin8/include -isystem $SDK/usr/include -iframework $SDK/System/Library/Frameworks -include scripts/gcc14-ptrdiff-compat.h -fnext-runtime -Wno-error=incompatible-pointer-types"
    else
      CC=/usr/bin/gcc-4.0
      # -arch ppc7400 stamps cpusubtype 10 AND defines __ALTIVEC__; -faltivec
      # enables the AltiVec ABI/codegen, -mtune=7450 schedules for the G4 line.
      # -isystem is required because <altivec.h> is a *compiler* header and
      # -isysroot hides it.
      CPUFLAGS="-isysroot $SDK -arch ppc7400 -mcpu=7400 -faltivec -mtune=7450 -mmacosx-version-min=$VMIN -O3 -isystem /usr/lib/gcc/powerpc-apple-darwin10/4.0.1/include"
    fi ;;
  lion)
    ARCH=x86_64; CC=/usr/bin/clang
    SDK=;        VMIN=10.6; SUBTYPE=x86_64
    # min 10.6, not 10.7: a 64-bit Intel Mac on Snow Leopard grades to this
    # slice too. The shipped libSDL-1.2.0.dylib is already built at 10.6.
    CPUFLAGS="-arch x86_64 -mmacosx-version-min=$VMIN -O3 -Qunused-arguments" ;;
  i386)
    # 32-bit-only Intel: the 2006 Core Solo / Core Duo machines (Mac mini 1,1,
    # iMac 4,1, MacBook 1,1, MacBook Pro 1,1). The only Intel Macs with no
    # 64-bit mode, and they stop at 10.6.8.
    #
    # dyld grades by CPU subtype alone and never falls back, so without this
    # slice those machines are handed nothing at all and the app does not
    # launch. The shipped code/libs/macosx/libSDL-1.2.0.dylib already carries
    # an i386 slice, so nothing else has to move.
    #
    # min 10.4, lower than the x86_64 slice's 10.6: an i386-only Mac may still
    # be on Tiger or Leopard and there is nothing below this slice.
    #
    # ARCH=x86 rather than i386: that is what ioquake3's Makefile calls it,
    # and q_platform.h keys ARCH_STRING "i386" off __i386__ regardless.
    #
    # NOT TESTED ON HARDWARE: no 32-bit-only Intel Mac exists in the fleet.
    ARCH=x86;    CC=/usr/bin/clang
    SDK=;        VMIN=10.4; SUBTYPE=i386
    CPUFLAGS="-arch i386 -mmacosx-version-min=$VMIN -O3 -Qunused-arguments" ;;
  arm64)
    echo "build.sh: arm64 cannot be built on a Lion mini (its Xcode 4.6" >&2
    echo "build.sh: toolchain predates arm64), and the SDL 1.2 this engine" >&2
    echo "build.sh: links has no arm64 build. See docs/adr/0015." >&2
    exit 2 ;;
  *) echo "build.sh: unknown target '$TARGET' (want g3|g4|lion|i386)"; exit 2 ;;
esac

echo "==> [$TARGET] rsync $PROJ_LOCAL/ -> $BUILD_HOST:$PROJ_REMOTE/"
rsync -az -e "ssh ${SSH_OPTS[*]}" --delete \
  --exclude='.git' --exclude='build/' --exclude='benchmarks/' \
  --exclude='.venv/' --exclude='.claude/' --exclude='*.o' --exclude='*.d' \
  "$PROJ_LOCAL/" "$BUILD_HOST:$PROJ_REMOTE/"

echo "==> [$TARGET] make on $BUILD_HOST (ARCH=$ARCH CC=$CC min=$VMIN)"
# Lean first-build config: client only (no dedicated server), no game libs
# (QVMs already ship inside baseq3/pak8.pk3), optional deps off to shrink the
# dependency surface against the old SDKs. USE_RENDERER_DLOPEN=0 links the
# opengl1 renderer straight into the binary -> a single Mach-O to deploy (no
# separate renderer_*.dylib). Make also builds rend2 executables; this script
# selects GL1 for legacy GPUs. build-arm64.sh selects rend2 for Apple Silicon.
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "cd $PROJ_REMOTE
  PLATFORM=darwin ARCH=$ARCH make clean >/dev/null 2>&1 || true
  PLATFORM=darwin ARCH=$ARCH CC='$CC' \\
    CFLAGS='$CPUFLAGS' \\
    BUILD_CLIENT=1 BUILD_SERVER=0 BUILD_GAME_SO=0 BUILD_GAME_QVM=0 \\
    USE_RENDERER_DLOPEN=0 \\
    USE_CURL=0 USE_OPENAL=0 USE_CODEC_VORBIS=0 USE_LOCAL_HEADERS=1 \\
    make -j2"

# ioquake3 emits build/release-darwin-<arch>/ioquake3.<arch>. Both ppc slices
# share that name, so rename by TARGET as we pull back.
REMOTE_BIN="$PROJ_REMOTE/build/release-darwin-$ARCH/ioquake3.$ARCH"
LOCAL_BIN="$PROJ_LOCAL/build/ioquake3-$TARGET"
echo "==> [$TARGET] retrieve $REMOTE_BIN"
ssh "${SSH_OPTS[@]}" "$BUILD_HOST" "test -f $REMOTE_BIN || { echo 'MISSING $REMOTE_BIN — build output dir:'; ls -la $PROJ_REMOTE/build/release-darwin-$ARCH/ 2>/dev/null; exit 1; }"
# Drop any previous artifact first: if the scp below fails, the verify step must
# not pass on a stale binary left from an earlier run.
rm -f "$LOCAL_BIN"
scp -q "${SSH_OPTS[@]}" "$BUILD_HOST:$REMOTE_BIN" "$LOCAL_BIN"
[ -f "$LOCAL_BIN" ] || { echo "build.sh: retrieve produced no $LOCAL_BIN"; exit 1; }

# Re-stamp the Mach-O cpusubtype for the ppc slices. Apple's ld stamps the link
# as generic ppc (subtype 0) because the bundled libSDLmain.a / crt objects are
# generic — even though our codegen is target-specific (g3: no AltiVec, built
# -arch ppc750; g4: AltiVec, built -arch ppc7400). Two subtype-0 slices would
# COLLIDE in lipo and dyld couldn't route G3 vs G4. Patch the 4-byte big-endian
# cpusubtype field (offset 8; only the low byte at 11 is non-zero) so the slices
# are distinct: ppc750=9, ppc7400=10. lion (x86_64) needs no fixup. See MISTAKES.md.
case "$TARGET" in
  g3) printf '\x09' | dd of="$LOCAL_BIN" bs=1 seek=11 count=1 conv=notrunc 2>/dev/null ;;
  g4) printf '\x0a' | dd of="$LOCAL_BIN" bs=1 seek=11 count=1 conv=notrunc 2>/dev/null ;;
esac

echo "==> [$TARGET] verify (expect CPU subtype: $SUBTYPE)"
# Assert on the decoded subtype, not just the byte we wrote: -faltivec is known
# to defeat -mcpu='s stamping outright, and a generic `ppc` member is fatal (it
# matches every PowerPC host, so a G3 can be handed the AltiVec slice). Trust
# Decode numeric headers: modern lipo no longer names PowerPC slices.
if command -v otool >/dev/null 2>&1; then
  . "$(dirname "$0")/macho-archs.sh"
  got=$(macho_archs "$LOCAL_BIN")
else
  got=$(python3 -c "
import struct, sys
data = open('$LOCAL_BIN', 'rb').read(12)
if len(data) >= 12:
    magic = struct.unpack('>I', data[:4])[0]
    if magic == 0xfeedface:
        t, s = struct.unpack('>II', data[4:12])
        print({(18, 9): 'ppc750', (18, 10): 'ppc7400', (18, 100): 'ppc970', (18, 0): 'ppc'}.get((t, s & 0xffffff), f'cputype({t}) cpusubtype({s})'))
    elif magic == 0xcefaedfe:
        t, s = struct.unpack('<II', data[4:12])
        print({(7, 3): 'i386'}.get((t, s & 0xffffff), f'cputype({t}) cpusubtype({s})'))
    elif magic == 0xcffaedfe:
        t, s = struct.unpack('<II', data[4:12])
        print({(0x01000007, 3): 'x86_64', (0x0100000c, 0): 'arm64'}.get((t, s & 0xffffff), f'cputype({t}) cpusubtype({s})'))
" 2>/dev/null || echo "")
fi
echo "    cpusubtype: $got (want $SUBTYPE)"
[ "$got" = "$SUBTYPE" ] || { echo "build.sh: cpusubtype is '$got', want '$SUBTYPE' - re-stamp failed"; exit 1; }
file "$LOCAL_BIN" | sed 's/^/    /'

# SDL linkage: the binary references @executable_path/libSDL-1.2.0.dylib, so the
# fat dylib (code/libs/macosx/) just needs to sit next to it — deploy.sh ships it.
echo "==> [$TARGET] done -> build/ioquake3-$TARGET"
