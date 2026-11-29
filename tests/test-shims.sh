#!/usr/bin/env bash
# The path-stable shims forward their arguments to the pinned shared script, and
# the two that must name a port file pass it. A fake shared.sh records the call.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

mkdir -p "$T/scripts"
for s in deploy-dmg smoke-dmg bench-evidence launch-game pick-bench-host pick-build-host; do
  cp "$ROOT/scripts/$s.sh" "$T/scripts/"
done
cat > "$T/scripts/shared.sh" <<'EOS'
#!/bin/sh
echo "ARGS $* CONF=${DMG_PORT_CONF:-} ADAPTER=${BENCH_ADAPTER:-}"
EOS
chmod +x "$T/scripts/shared.sh"

for s in smoke-dmg bench-evidence launch-game pick-bench-host pick-build-host; do
  out="$("$T/scripts/$s.sh" hostX "two words" 2>&1)"
  case "$out" in "ARGS $s.sh hostX two words "*) ok "$s: forwards its arguments" ;; *) bad "$s: $out" ;; esac
done
case "$("$T/scripts/bench-evidence.sh" h)" in *"ADAPTER=$T/scripts/bench-adapter.sh") ok "bench-evidence: passes this repo's bench-adapter.sh" ;; *) bad "bench-evidence: no BENCH_ADAPTER" ;; esac

# deploy-dmg is a pure exec shim now: the canonical script (shared-v33+) finds dmg-port.conf and dist/ itself.
out="$("$T/scripts/deploy-dmg.sh" hostX "two words" 2>&1)"
case "$out" in "ARGS deploy-dmg.sh hostX two words "*) ok "deploy-dmg: forwards its arguments unchanged" ;; *) bad "deploy-dmg: $out" ;; esac

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
