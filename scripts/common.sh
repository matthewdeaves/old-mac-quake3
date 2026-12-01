# shellcheck shell=bash
# common.sh - sourced by the workstation scripts: the one SSH_OPTS definition
# and res_guard.
# Minimum macOS the arm64 (Apple Silicon) slice targets; build-arm64.sh and
# build-gamedylibs.sh both read it.
# shellcheck disable=SC2034 # read by build-arm64.sh and build-gamedylibs.sh, which source this file
Q3_ARM64_MIN=11.0
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

# res_guard <host> <WxH>: exit 2 unless the resolution is safe on that host.
# A machine in `fleet-hosts.sh --gpu rv351` hangs on any fullscreen mode but
# its native one, so it may only run at `fleet-hosts.sh --native <alias>`. A
# failed lookup, or no native recorded for it, refuses: never guess.
res_guard() {
	_rg_shared="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/shared.sh"
	_rg_list="$("$_rg_shared" fleet-hosts.sh --gpu rv351 2>/dev/null)" || {
		echo "res-guard: cannot read the fleet table; refusing $2 on $1" >&2; exit 2; }
	printf '%s\n' "$_rg_list" | grep -qx -- "$1" || return 0
	_rg_native="$("$_rg_shared" fleet-hosts.sh --native "$1" 2>/dev/null)" || _rg_native=""
	[ -n "$_rg_native" ] && [ "$_rg_native" = "$2" ] && return 0
	echo "res-guard: $1 hangs on a non-native fullscreen mode; native is '${_rg_native:-unknown}', got $2" >&2
	exit 2
}

# gcc14_home <host>: print the host's $HOME if it carries the GCC 14 PowerPC
# cross toolchain (~/gcc14-ppc-objc), else nothing. The toolchain, not the
# host's name, picks the compiler path in build.sh.
gcc14_home() {
	ssh "${SSH_OPTS[@]}" "$1" 'test -x "$HOME/gcc14-ppc-objc/bin/powerpc-apple-darwin8-gcc" && echo "$HOME"' 2>/dev/null || true
}

# gcc14_sdk <host> <home>: the 10.3.9 SDK the GCC 14 cross compiler builds against. The copy at
# <home>/SDKs/MacOSX10.3.9.sdk when it has usr/include, else the Xcode one at
# /Developer/SDKs (a mini whose ~/SDKs was cleared kept the compiler and every PowerPC slice
# then died "assert.h: No such file"). Prints nothing, and fails, when neither has headers.
gcc14_sdk() {
	local host="$1" home="$2" sdk
	for sdk in "$home/SDKs/MacOSX10.3.9.sdk" /Developer/SDKs/MacOSX10.3.9.sdk; do
		if ssh "${SSH_OPTS[@]}" "$host" "test -f '$sdk/usr/include/assert.h'" 2>/dev/null; then
			printf '%s\n' "$sdk"; return 0
		fi
	done
	return 1
}

# lock_acquire <dir> <max-seconds>: mkdir lock (flock is absent on macOS); a
# lock whose owner pid is gone is reclaimed.
lock_acquire() {
	local dir="$1" waited=0 max="$2"
	until mkdir "$dir" 2>/dev/null; do
		if [ -s "$dir/pid" ] && ! kill -0 "$(cat "$dir/pid")" 2>/dev/null; then rm -rf "$dir"; continue; fi
		[ "$waited" -lt "$max" ] || return 1
		sleep 2; waited=$((waited + 2))
	done
	echo $$ > "$dir/pid"
}

# claim_build_host <label>: pin ONE Intel build host in BUILD_HOST (exported) and
# set BUILD_HOST_CLAIMED=1 if this call took the lock; the caller releases it
# from its EXIT trap with pick-build-host.sh --release. A BUILD_HOST set by an
# outer script that holds the claim says so with BUILD_HOST_PRECLAIMED=1;
# otherwise it is claimed here (old-mac-quake3#34).
# BENCH_LOCK_CLAIM is exported BEFORE the acquire so the release from a trap
# uses the same nonce; without it two sessions in one repo could drop each
# other's lock (old-mac-build-host#7).
claim_build_host() {
	_cb_pick="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pick-build-host.sh"
	export BUILD_HOST_CLAIMED=0
	if [ -z "${BUILD_HOST:-}" ]; then
		export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
		BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" "$_cb_pick" --acquire "quake3 $1")" || {
			echo "$1: no free Intel build host; see scripts/pick-build-host.sh --status" >&2
			exit 1
		}
		export BUILD_HOST_CLAIMED=1
		echo "==> claimed build host: $BUILD_HOST"
	elif [ "${BUILD_HOST_PRECLAIMED:-0}" != 1 ]; then
		export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
		"$_cb_pick" --acquire-host "$BUILD_HOST" "quake3 $1" >/dev/null || {
			echo "$1: $BUILD_HOST is not available; see scripts/pick-build-host.sh --status $BUILD_HOST" >&2
			exit 1
		}
		export BUILD_HOST_CLAIMED=1
		echo "==> claimed caller-pinned build host: $BUILD_HOST"
	fi
	export BUILD_HOST
}

# slice_flags <g3|g4|lion|i386>: set ARCH CC SDK VMIN SUBTYPE CPUFLAGS for one
# slice on the Apple toolchain (gcc-4.0 for PowerPC, clang for Intel). The one
# table build.sh and build-gamedylibs.sh share; build.sh overrides CC, SDK and
# CPUFLAGS where the GCC 14 cross-compiler is installed. Returns 2 if unknown.
# shellcheck disable=SC2016  # $HOME is expanded by the build host's shell, not here
INTEL_SDK='$HOME/local/sdks/MacOSX10.10.sdk'
# shellcheck disable=SC2016
INTEL_CC='/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang'
# shellcheck disable=SC2016
INTEL_OVL='$HOME/oldmac/quake3/sdk1010-ovl'
# shellcheck disable=SC2016
INTEL_SDK_PREP='mkdir -p "$HOME/oldmac/quake3/sdk1010-ovl/Foundation" && sed "s/^\(#define NS_RETURNS_INNER_POINTER\).*/\1/" "$HOME/local/sdks/MacOSX10.10.sdk/System/Library/Frameworks/Foundation.framework/Headers/NSObjCRuntime.h" > "$HOME/oldmac/quake3/sdk1010-ovl/Foundation/NSObjCRuntime.h"'
# shellcheck disable=SC2034  # the sourcing script reads these
slice_flags() {
	SDK_PREP=
	case "$1" in
	g3)   ARCH=ppc; CC=/usr/bin/gcc-4.0; SDK=/Developer/SDKs/MacOSX10.3.9.sdk; VMIN=10.3; SUBTYPE=ppc750
	      # -arch ppc750 stamps subtype 9 and leaves __ALTIVEC__ undefined: no vector code for the G3.
	      CPUFLAGS="-isysroot $SDK -arch ppc750 -mcpu=750 -mmacosx-version-min=$VMIN -O3" ;;
	g4)   ARCH=ppc; CC=/usr/bin/gcc-4.0; SDK=/Developer/SDKs/MacOSX10.3.9.sdk; VMIN=10.3; SUBTYPE=ppc7400
	      # -isystem: <altivec.h> is a compiler header and -isysroot hides it.
	      CPUFLAGS="-isysroot $SDK -arch ppc7400 -mcpu=7400 -faltivec -mtune=7450 -mmacosx-version-min=$VMIN -O3 -isystem /usr/lib/gcc/powerpc-apple-darwin10/4.0.1/include" ;;
	# Intel: the real MacOSX10.10.sdk on the build host, linked by Xcode 4.6's clang 4.2 and
	# ld64-136, so each slice carries an honest version command (sdk 10.10) for Developer ID
	# notarisation; the floors (VMIN) are unchanged. $HOME is the build host's: the remote
	# shell expands it. INTEL_SDK_PREP (run there first) writes the shadow NSObjCRuntime.h:
	# clang 4.2 cannot parse the 10.10 Foundation headers (NS_RETURNS_INNER_POINTER on
	# @property, an ARC-only macro; this code is not ARC). The SDK itself is never edited.
	# BUGFIXES.md "Notarisation: Intel slices against the 10.10 SDK".
	lion) ARCH=x86_64; CC="$INTEL_CC"; SDK="$INTEL_SDK"; SDK_PREP="$INTEL_SDK_PREP"; VMIN=10.6; SUBTYPE=x86_64
	      CPUFLAGS="-arch x86_64 -isysroot $SDK -mmacosx-version-min=$VMIN -I$INTEL_OVL -O3 -Qunused-arguments" ;;
	i386) ARCH=x86; CC="$INTEL_CC"; SDK="$INTEL_SDK"; SDK_PREP="$INTEL_SDK_PREP"; VMIN=10.4; SUBTYPE=i386
	      CPUFLAGS="-arch i386 -isysroot $SDK -mmacosx-version-min=$VMIN -I$INTEL_OVL -O3 -Qunused-arguments" ;;
	*) return 2 ;;
	esac
}
