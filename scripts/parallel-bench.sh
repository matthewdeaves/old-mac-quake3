#!/usr/bin/env bash
#
# parallel-bench.sh [--quick] [--reset] [--no-<host> ...] <host>... — run the
# Q3 timedemo matrix on the named hosts concurrently through safebench.sh (the
# one timedemo runner) and append a row per leg to benchmarks/results.csv.
#
# Hosts are arguments, never a built-in list: a host whose GPU hangs on a
# non-native fullscreen mode (the Radeon 9600 family) needs RESES set to its
# native WxH, so a human picks hosts and resolutions together. Aliases of one
# machine (two boot partitions) are safe to name together; the bench lock
# refuses the alias that is not booted.
#
# env: DEMOS (default "four"), RESES (default "1024x768 640x480"), RUNS (3),
#      DEMO_QUICK (demos for --quick), EXTRA_CVARS (passed to safebench).
# COMMIT is resolved ONCE here so side commits during a run can't drift the tags.
#
set -uo pipefail

PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
CSV="$PROJ_LOCAL/benchmarks/results.csv"
RAWDIR="$PROJ_LOCAL/benchmarks/raw"
COMMIT="$(git -C "$PROJ_LOCAL" rev-parse --short HEAD)"
export COMMIT

# DEMOS/RESES/DEMO_QUICK are space-separated lists meant to split into elements.
read -r -a DEMOS <<< "${DEMOS:-four}"
read -r -a RESES <<< "${RESES:-1024x768 640x480}"
RUNS="${RUNS:-3}"
QUICK=0; RESET=0
declare -A SKIP
ALL=()
for a in "$@"; do
  case "$a" in
    --quick) QUICK=1 ;;
    --reset) RESET=1 ;;
    --no-*)  SKIP["${a#--no-}"]=1 ;;
    -*) echo "parallel-bench: unknown arg '$a'"; exit 2 ;;
    *)  ALL+=("$a") ;;
  esac
done
[ "${#ALL[@]}" -gt 0 ] || { echo "usage: parallel-bench.sh [--quick] [--reset] [--no-<host>] <host>..." >&2; exit 2; }
[ "$QUICK" = 1 ] && { read -r -a DEMOS <<< "${DEMO_QUICK:-four}"; RESES=(1024x768); }

# shellcheck source=common.sh
. "$HERE/common.sh"
for m in "${ALL[@]}"; do for res in "${RESES[@]}"; do res_guard "$m" "$res"; done; done

if [ "$RESET" = 1 ] && [ -f "$CSV" ]; then
  cp "$CSV" "$CSV.bak.$(date -u +%Y%m%dT%H%M%SZ)"
  rm -f "$CSV" "${RAWDIR:?}"/* 2>/dev/null || true
  echo "reset: backed up + wiped results.csv"
fi
mkdir -p "$RAWDIR"

# Header init is noclobber so concurrent legs don't double-write; rows are short
# enough (<PIPE_BUF) that appends are atomic.
( set -C; echo "timestamp,commit,machine,demo,res,run1_fps,run2_fps,run3_fps,median_fps,extra_cvars" > "$CSV" ) 2>/dev/null || true

# One leg: RUNS safebench runs of one host/demo/res, then one CSV row.
# Median drops the cold run 1 when there are >=3 runs (mean of 2 and 3).
bench_leg() {
  local m="$1" d="$2" res="$3" r out f med tag fps=()
  tag="$(printf '%s' "${EXTRA_CVARS:-}" | tr -cs 'A-Za-z0-9' '_' | cut -c1-60)"
  for ((r=1; r<=RUNS; r++)); do
    echo "==> [$m] $d $res run $r/$RUNS"
    out="$("$HERE/safebench.sh" "$m" "$res" "$d" "${EXTRA_CVARS:-}" 2>&1)"
    printf '%s\n' "$out" > "$RAWDIR/${COMMIT}_${m}_${d}_${res}${tag}_run${r}.log"
    f="$(printf '%s\n' "$out" | grep -oE '[0-9]+(\.[0-9]+)? fps' | grep -oE '[0-9]+(\.[0-9]+)?' | head -1)"
    fps[r]="${f:-NA}"
    echo "    run $r: ${fps[r]} fps"
  done
  med="$(awk -v a="${fps[2]:-NA}" -v b="${fps[3]:-NA}" -v c="${fps[1]:-NA}" -v n="$RUNS" 'BEGIN{
    if (n>=3 && a!="NA" && b!="NA") printf "%.2f",(a+b)/2;
    else if (n==2 && c!="NA" && a!="NA") printf "%.2f",(c+a)/2;
    else if (c!="NA") printf "%.2f",c; else printf "NA";
  }')"
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ),$COMMIT,$m,$d,$res,${fps[1]:-NA},${fps[2]:-NA},${fps[3]:-NA},$med,\"$(printf '%s' "${EXTRA_CVARS:-}" | tr -d '"')\"" >> "$CSV"
  echo "==> [$m] median ${med} fps -> results.csv"
  [ "$med" != NA ]
}

mkdir -p /tmp/q3-parallel-bench
echo "==> launching legs (commit $COMMIT, demos: ${DEMOS[*]}, res: ${RESES[*]}, runs: $RUNS)"
pids=()
for m in "${ALL[@]}"; do
  [ -n "${SKIP[$m]:-}" ] && continue
  (
    rc=0
    for res in "${RESES[@]}"; do for d in "${DEMOS[@]}"; do
      bench_leg "$m" "$d" "$res" || rc=1
    done; done
    exit $rc
  ) >"/tmp/q3-parallel-bench/$m.log" 2>&1 &
  pids+=($!)
done

fail=0
for p in "${pids[@]}"; do wait "$p" || fail=1; done

echo "=== results for $COMMIT ==="
grep ",$COMMIT," "$CSV" 2>/dev/null | sort || true
[ "$fail" = 0 ] || echo "a leg reported NA: inspect /tmp/q3-parallel-bench/<host>.log"
exit $fail
