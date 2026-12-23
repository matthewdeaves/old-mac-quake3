#!/usr/bin/env bash
# gate.sh - the repo's one gate: what CI runs (hermetic, no fleet host, no network) plus tests/test-standard.sh.
# usage: tests/gate.sh   (from anywhere). Runs from scripts/push.sh and .githooks/pre-push.
# SC2337 (grep -q after a pipe under pipefail) is excluded: newer shellcheck flags long-standing, harmless uses.
# The shellcheck step runs through docker (koalaman/shellcheck-alpine, --init) and prints SKIP when docker is absent.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO" || exit 1
FAILED=0
step () { # name, command...
	local n="$1"; shift
	if "$@" >"${TMPDIR:-/tmp}/gate-$$.out" 2>&1; then echo "ok   $n"
	else echo "FAIL $n"; sed 's/^/     /' "${TMPDIR:-/tmp}/gate-$$.out" | tail -30; FAILED=1; fi
	rm -f "${TMPDIR:-/tmp}/gate-$$.out"
}
syntax () { local f rc=0; for f in scripts/*.sh scripts/host-bin/*.sh tests/*.sh .githooks/pre-push; do bash -n "$f" || { echo "syntax: $f"; rc=1; }; done; return $rc; }
step "bash -n every script" syntax
for t in test-repo test-join-log test-macho-archs test-host-scripts test-shims test-release-scripts test-make-app test-build-fat-tail test-lease-arm64 test-deferred-quit test-standard; do
	step "$t" bash "tests/$t.sh"
done
pyt () { local t rc; for t in tests/*.py; do python3 -I "$t"; rc=$?; [ "$rc" = 0 ] || [ "$rc" = 77 ] || return "$rc"; done; }
step "python tests" pyt
if command -v docker >/dev/null 2>&1; then
	sc () { docker run --rm --init -v "$REPO:/mnt:ro" -w /mnt koalaman/shellcheck-alpine:stable sh -c \
		"shellcheck -S warning -e SC2337 \$(ls scripts/*.sh scripts/host-bin/*.sh | grep -v '^scripts/shared\.sh\$') tests/*.sh"; }
	step "shellcheck (docker)" sc
else
	echo "SKIP shellcheck (docker absent)"
fi
[ "$FAILED" = 0 ] && echo "gate: PASS" || echo "gate: FAIL" >&2
exit "$FAILED"
