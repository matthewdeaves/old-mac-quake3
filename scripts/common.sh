# shellcheck shell=bash
# common.sh - sourced by the workstation scripts: the one SSH_OPTS definition
# and res_guard.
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
