#!/usr/bin/env bash
# build-fat.sh's last line runs file(1) for information only: with file(1) absent the
# script must still exit 0 (a trailing `cmd && cmd` would leak exit 1 under set -e callers).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/build-fat-tail.XXXXXX")"; trap 'rm -rf "$T"' EXIT
last="$(tail -n 1 "$ROOT/scripts/build-fat.sh")"
case "$last" in "if command -v file"*) ;; *) echo "FAIL last line of build-fat.sh is not the guarded file(1) call: $last"; exit 1;; esac
mkdir "$T/bin"; ln -s "$(command -v bash)" "$T/bin/bash"; ln -s "$(command -v sed)" "$T/bin/sed"
echo x > "$T/ioquake3-fat"
OUT="$T" PATH="$T/bin" bash -c "set -e; $last"; rc=$?
if [ "$rc" = 0 ]; then echo "ok   build-fat.sh tail exits 0 without file(1)"; else echo "FAIL tail rc=$rc without file(1)"; exit 1; fi
