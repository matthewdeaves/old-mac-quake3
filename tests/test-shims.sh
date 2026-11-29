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
case "$("$T/scripts/smoke-dmg.sh" h)" in *"CONF=$T/scripts/dmg-port.conf "*) ok "smoke-dmg: passes this repo's dmg-port.conf" ;; *) bad "smoke-dmg: no DMG_PORT_CONF" ;; esac
case "$("$T/scripts/bench-evidence.sh" h)" in *"ADAPTER=$T/scripts/bench-adapter.sh") ok "bench-evidence: passes this repo's bench-adapter.sh" ;; *) bad "bench-evidence: no BENCH_ADAPTER" ;; esac

# deploy-dmg resolves the DMG itself (run under bash: dmg-port.conf is not POSIX sh, and macOS sh is bash): a bare version becomes dist/<prefix><v>.dmg.
cp "$ROOT/scripts/dmg-port.conf" "$T/scripts/"; mkdir -p "$T/dist"; : > "$T/dist/x.dmg"
out="$(bash "$T/scripts/deploy-dmg.sh" hostX "$T/dist/x.dmg" 2>&1)"
case "$out" in "ARGS deploy-dmg.sh hostX $T/dist/x.dmg CONF=$T/scripts/dmg-port.conf "*) ok "deploy-dmg: forwards host and DMG, passes dmg-port.conf" ;; *) bad "deploy-dmg: $out" ;; esac
bash "$T/scripts/deploy-dmg.sh" hostX "$T/dist/none.dmg" >/dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && ok "deploy-dmg: a missing DMG exits 2" || bad "deploy-dmg missing rc=$rc"

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
