# shellcheck shell=bash
# claim-self.sh - sourced. claim_self <host> <label> <script> [args...]
#
# Re-exec the calling script under pick-bench-host.sh --run, so the host lock
# is held for the whole invocation and released however it exits (a release
# trap here would be replaced by the caller's own trap). The lock lives on the
# target, so it serialises across repos and workstations, and a host booted
# into an OS its alias does not name is refused.
#
# RETRO_BENCH_LOCK names the host already claimed, so a nested call on the SAME
# host skips the claim; compare it to the target, never merely test it is set.
# BENCH_NO_LOCK=1 skips the lock (for debugging the picker itself).
claim_self() {
	_cs_host="$1"; _cs_label="$2"; shift 2
	_cs_pick="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pick-bench-host.sh"
	if [ "${RETRO_BENCH_LOCK:-}" != "$_cs_host" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ]; then
		[ -x "$_cs_pick" ] || { echo "claim-self: no picker at $_cs_pick; refusing to touch $_cs_host unclaimed (BENCH_NO_LOCK=1 to override)" >&2; exit 2; }
		export RETRO_BENCH_LOCK="$_cs_host"
		exec "$_cs_pick" --run "$_cs_host" "$_cs_label" -- "$@"
	fi
}
