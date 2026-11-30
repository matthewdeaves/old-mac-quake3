#!/usr/bin/env bash
# lease-arm64.sh run: order of the lease steps (clean, rsync out, build, rsync back,
# clean again), the cleanup on a failed build, and the refusal without a bundle.
# Fake ssh and rsync only log; nothing here touches a VM.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

mkdir -p "$T/scripts" "$T/bin" "$T/bundle"
cp "$ROOT/scripts/lease-arm64.sh" "$T/scripts/"
printf '#!/bin/sh\necho arm64\n' > "$T/scripts/macho-archs.sh"
printf '#!/bin/sh\necho "ssh $*" >> "$LOG"\ncase "$*" in *run-on-vm*) [ -z "$FAIL_BUILD" ] || exit 1;; esac\n' > "$T/bin/ssh"
printf '#!/bin/sh\necho "rsync $*" >> "$LOG"\nfor a; do last=$a; done; case "$last" in /*) mkdir -p "$last"; : > "$last/ioquake3-arm64";; esac\n' > "$T/bin/rsync"
chmod +x "$T"/scripts/*.sh "$T"/bin/*
printf '#!/bin/sh\n' > "$T/bundle/run-on-vm.sh"; chmod +x "$T/bundle/run-on-vm.sh"
echo "commit abc" > "$T/bundle/BUILD-INFO"

export LOG="$T/log" FAIL_BUILD=
PATH="$T/bin:$PATH" "$T/scripts/lease-arm64.sh" run "$T/bundle" "$T/out" >"$T/stdout" 2>&1; rc=$?
[ "$rc" = 0 ] && ok "run succeeds" || { bad "run rc=$rc"; cat "$T/stdout"; }
seq="$(awk '{print $1}' "$LOG" | tr '\n' ' ')"
[ "$seq" = "ssh rsync ssh rsync ssh " ] && ok "order: clean, rsync out, build, rsync back, clean" || bad "order was: $seq"
grep -q -- '-p 2222' "$LOG" && grep -q 'admin@127.0.0.1' "$LOG" && ok "default target is the lease tunnel" || bad "target"
grep -q '/tmp/q3-lease' "$LOG" && ok "works under /tmp/q3-lease" || bad "remote dir"
[ -f "$T/out/BUILD-INFO" ] && ok "BUILD-INFO copied back" || bad "no BUILD-INFO"

: > "$LOG"; FAIL_BUILD=1 PATH="$T/bin:$PATH" "$T/scripts/lease-arm64.sh" run "$T/bundle" "$T/out2" >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && ok "a failed build fails the run" || bad "failed build returned 0"
tail -1 "$LOG" | grep -q 'rm -rf /tmp/q3-lease' && ok "failed build still wipes the VM dir" || bad "no cleanup after failure"

PATH="$T/bin:$PATH" "$T/scripts/lease-arm64.sh" run "$T/nobundle" >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && ok "no bundle: refuses" || bad "no bundle rc=$rc"

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
