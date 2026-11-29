#!/usr/bin/env bash
# Fixture test for the host-facing script helpers: parallel-bench.sh (fake
# safebench.sh, so it runs on u26 with no Mac), claim-self.sh (fake picker) and
# rsync-extra.sh (fake shared.sh). Nothing here touches ssh.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

# Sandbox repo layout: scripts/ with the real helpers and fake collaborators.
mkdir -p "$T/scripts" "$T/benchmarks"
cp "$ROOT/scripts/parallel-bench.sh" "$ROOT/scripts/claim-self.sh" "$ROOT/scripts/rsync-extra.sh" "$T/scripts/"
git -C "$T" init -q . && git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# safebench fake: fps = 100 for run 1 (cold), 200 for later runs; host "dead" prints no fps.
cat > "$T/scripts/safebench.sh" <<'EOS'
#!/bin/sh
n="$(cat "$0.$1.n" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" > "$0.$1.n"
[ "$1" = dead ] && { echo "[$1 $2] NO-FPS-LINE"; exit 1; }
f=200; [ "$n" = 1 ] && f=100
echo "[$1 $2] 10 frames 1.0 seconds $f.0 fps 1/2/3/4 ms"
EOS
chmod +x "$T/scripts/safebench.sh"

# parallel-bench: median drops the cold run; NA leg fails the script.
( cd "$T" && RESES=800x600 RUNS=3 scripts/parallel-bench.sh hostA >/dev/null 2>&1 ); rc=$?
row="$(grep ',hostA,' "$T/benchmarks/results.csv" | tail -1)"
[ "$rc" = 0 ] && ok "parallel-bench: good leg exits 0" || bad "parallel-bench: good leg rc=$rc"
case "$row" in *,four,800x600,100.0,200.0,200.0,200.00,*) ok "parallel-bench: CSV row has runs and median" ;; *) bad "parallel-bench: CSV row: $row" ;; esac
( cd "$T" && RESES=800x600 RUNS=1 scripts/parallel-bench.sh dead >/dev/null 2>&1 ); rc=$?
[ "$rc" = 1 ] && ok "parallel-bench: NA leg exits 1" || bad "parallel-bench: NA leg rc=$rc"
( cd "$T" && scripts/parallel-bench.sh >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "parallel-bench: no hosts is a usage error" || bad "parallel-bench: no hosts rc=$rc"
( cd "$T" && scripts/parallel-bench.sh --bogus x >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "parallel-bench: unknown flag exits 2" || bad "parallel-bench: unknown flag rc=$rc"

# claim_self: re-execs under the picker unless the same host is already claimed.
cat > "$T/scripts/pick-bench-host.sh" <<'EOS'
#!/bin/sh
echo "PICK $*"
EOS
chmod +x "$T/scripts/pick-bench-host.sh"
cat > "$T/scripts/t.sh" <<'EOS'
#!/bin/bash
. "$(dirname "${BASH_SOURCE[0]}")/claim-self.sh"
claim_self "$1" lbl "$0" "$@"
echo BODY
EOS
chmod +x "$T/scripts/t.sh"
out="$(env -u RETRO_BENCH_LOCK "$T/scripts/t.sh" h1 2>&1)"
case "$out" in "PICK --run h1 lbl -- $T/scripts/t.sh h1") ok "claim_self: re-execs under the picker" ;; *) bad "claim_self: $out" ;; esac
out="$(RETRO_BENCH_LOCK=h1 "$T/scripts/t.sh" h1 2>&1)"
[ "$out" = BODY ] && ok "claim_self: same-host claim is reentrant" || bad "claim_self reentrant: $out"
out="$(RETRO_BENCH_LOCK=other "$T/scripts/t.sh" h1 2>&1)"
case "$out" in PICK*) ok "claim_self: a claim on another host does not skip" ;; *) bad "claim_self other: $out" ;; esac
out="$(BENCH_NO_LOCK=1 env -u RETRO_BENCH_LOCK "$T/scripts/t.sh" h1 2>&1)"
[ "$out" = BODY ] && ok "claim_self: BENCH_NO_LOCK skips" || bad "claim_self BENCH_NO_LOCK: $out"

# rsync_extra: protocol 29 only for a 10.3 host.
cat > "$T/scripts/shared.sh" <<'EOS'
#!/bin/sh
[ "$1" = fleet-hosts.sh ] && [ "$2" = --os ] || exit 3
case "$3" in old) echo 10.3 ;; new) echo 10.4 ;; *) exit 1 ;; esac
EOS
chmod +x "$T/scripts/shared.sh"
# shellcheck source=../scripts/rsync-extra.sh
. "$T/scripts/rsync-extra.sh"
[ "$(rsync_extra old)" = "--protocol=29" ] && ok "rsync_extra: 10.3 gets protocol 29" || bad "rsync_extra old"
[ -z "$(rsync_extra new)" ] && ok "rsync_extra: 10.4 gets nothing" || bad "rsync_extra new"
[ -z "$(rsync_extra unknown)" ] && ok "rsync_extra: unknown host gets nothing" || bad "rsync_extra unknown"

[ "$fails" = 0 ] && echo "PASS" || { echo "$fails failure(s)"; exit 1; }
