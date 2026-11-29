#!/usr/bin/env bash
# Capture a bank of in-game ioquake3 screenshots from a deployed target.
#
# How it works:
#   1. Stage autoshot.cfg in baseq3/ that runs `wait`*N + screenshotJPEG, ×N,
#      then quit. Putting the chain in a cfg (not on the cmdline) avoids the
#      engine's +argv cap.
#   2. Launch with `+set timedemo 1 +demo four +exec autoshot.cfg`. Timedemo
#      removes the realtime gate, so the demo plays one frame per Com_Frame
#      iteration and each `wait` maps 1:1 to a demo frame.
#   3. scp the JPEGs back into docs/screenshots/q3-<machine>-NN.jpg.
#
# usage: SHOT_RES=<WxH> scripts/screenshot.sh <host> [demo] [count]
#   host: a fleet alias; a `fleet-hosts.sh --role vm` host takes the VM path. SHOT_RES is required: the host's NATIVE
#   resolution (a same-mode fullscreen set; non-native hangs R300-class GPUs)
#   VM output: ~/oldmac/evidence/quake3/screenshots-<UTC>/ (host framebuffer PNGs)
#   demo:    four (default)
#   count:   number of shots (default 8)
# output: docs/screenshots/q3-<machine>-NN.jpg
#
# The cfg ends with a clean `quit` (not a hard kill), which is what makes
# fullscreen capture safe on an R300 driver.

set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
HOST="${1:?usage: $0 <host> [demo] [count]}"

# Hold the host lock for the whole run (see claim-self.sh).
# shellcheck source=claim-self.sh
. "$(dirname "${BASH_SOURCE[0]}")/claim-self.sh"
claim_self "$HOST" "screenshot" "$0" "$@"
DEMO="${2:-four}"
COUNT="${3:-8}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REMOTE_DIR="/Applications/Quake3"

TMO=300             # wall-clock budget per capture (slow hosts and the VM need it)

# Capture resolution: the host's native WxH, never guessed (see usage).
SHOT_RES="${SHOT_RES:?set SHOT_RES=<native WxH>}"
case "$SHOT_RES" in [0-9]*x[0-9]*) ;; *) echo "screenshot: SHOT_RES must be WxH" >&2; exit 2 ;; esac
res_guard "$HOST" "$SHOT_RES"
SS_W="${SHOT_RES%x*}"; SS_H="${SHOT_RES#*x}"

INITIAL=120          # boot + precache settle before the first shot
BETWEEN=120          # demo frames between shots

BUSY="$(ssh "${SSH_OPTS[@]}" "$HOST" "ps ax 2>/dev/null | grep -iE 'ioquake3|quake3' | grep -v grep || true")"
if [ -n "$BUSY" ] && [ "${FORCE:-0}" != "1" ]; then
  echo "[shot $HOST] ABORT — a game is already running (FORCE=1 to override)" >&2; exit 2
fi

# Guest glReadPixels is broken on the emulated R300 (qemu#7/#8).
# Keep the GUI's SSH session alive and let the demo exit through the engine.
if "$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --role vm 2>/dev/null | grep -qx -- "$HOST"; then
  if ssh "${SSH_OPTS[@]}" "$HOST" 'ps -axc -o ucomm | grep -E "^(xash3d|xash3d.bin|quakespasm|ioquake3|quake2|Aleph One) *$"'; then
    echo "A game is already running; quit it before capturing." >&2; exit 2
  fi
  case "$DEMO" in ''|*[!a-zA-Z0-9_]*) echo "invalid demo name" >&2; exit 2;; esac
  case "$COUNT" in ''|*[!0-9]*|0) echo "count must be positive" >&2; exit 2;; esac
  OUT="${SCREENSHOT_DIR:-$HOME/oldmac/evidence/quake3/screenshots-$(date -u +%Y%m%dT%H%M%SZ)}"
  mkdir -p "$OUT"
  RUN_HOME="/tmp/q3shot-$(date -u +%Y%m%dT%H%M%SZ)-$$"
  ssh "${SSH_OPTS[@]}" "$HOST" "mkdir -p '$RUN_HOME/baseq3'; cp '$REMOTE_DIR/baseq3/q3config.cfg' '$RUN_HOME/baseq3/'; : > '$RUN_HOME/game.log'"
  # Launch through the shared one-game guard (build-host#147, quake3#78); the
  # guest watchdog TERMs the engine if this script dies before the demo ends.
  LG_OUT="$("$REPO_ROOT/scripts/launch-game.sh" "$HOST" ioquake3 --max-secs "$((TMO + 120))" -- \
    sh -c "cd '$REMOTE_DIR' && exec ./ioquake3.app/Contents/MacOS/ioquake3 \
    +set fs_basepath '$REMOTE_DIR' +set fs_homepath '$RUN_HOME' \
    +set r_mode -1 +set r_customwidth $SS_W +set r_customheight $SS_H +set r_fullscreen 1 \
    +set r_ext_compressed_textures 1 +set logfile 2 +set com_maxfps 60 +set timedemo 0 \
    +set nextdemo quit +demo '$DEMO' > '$RUN_HOME/game.log' 2>&1" 2>&1)" || { echo "[shot $HOST] $LG_OUT" >&2; exit 2; }
  GPID="$(printf '%s\n' "$LG_OUT" | sed -n 's/^PID //p' | tail -1)"
  trap '"$REPO_ROOT/scripts/launch-game.sh" --stop "$HOST" "$GPID" >/dev/null 2>&1' EXIT
  engine_up() { ssh "${SSH_OPTS[@]}" "$HOST" "kill -0 $GPID 2>/dev/null"; }
  ready=0
  for ((i=0; i<TMO; i++)); do
    engine_up || break
    if ssh "${SSH_OPTS[@]}" "$HOST" "grep -q 'CL_InitCGame' '$RUN_HOME/baseq3/qconsole.log' 2>/dev/null"; then ready=1; break; fi
    sleep 1
  done
  n=0
  if [ "$ready" = 1 ]; then
    sleep 2
    while [ "$n" -lt "$COUNT" ] && engine_up; do
      printf -v idx '%02d' "$n"
      "$REPO_ROOT/scripts/shared.sh" qemu-vm.sh screendump "$OUT/q3-$HOST-$idx.png"
      n=$((n+1))
      sleep 2
    done
  fi
  w=0; while engine_up && [ "$w" -lt "$TMO" ]; do sleep 1; w=$((w+1)); done
  scp -q "${SSH_OPTS[@]}" "$HOST:$RUN_HOME/baseq3/qconsole.log" "$OUT/qconsole.log"
  ssh "${SSH_OPTS[@]}" "$HOST" "rm -rf '$RUN_HOME'"
  [ "$n" -gt 0 ] || { echo "No gameplay frames captured" >&2; exit 1; }
  echo "[shot $HOST] saved $n host framebuffer images -> $OUT; engine exited cleanly"
  exit 0
fi

# Build autoshot.cfg: wait, screenshotJPEG, repeated COUNT times, then quit.
CFG=$(mktemp)
{
  echo "set timedemo 1"
  echo "wait $INITIAL"
  for ((i=0; i<COUNT; i++)); do
    echo "screenshotJPEG"
    echo "wait $BETWEEN"
  done
  echo "quit"
} > "$CFG"

echo "[shot $HOST] staging autoshot.cfg ($COUNT shots, demo=$DEMO)"
ssh "${SSH_OPTS[@]}" "$HOST" "mkdir -p $REMOTE_DIR/baseq3 && rm -rf $REMOTE_DIR/baseq3/screenshots && mkdir -p $REMOTE_DIR/baseq3/screenshots"
scp -q "${SSH_OPTS[@]}" "$CFG" "$HOST:$REMOTE_DIR/baseq3/autoshot.cfg"
rm -f "$CFG"

echo "[shot $HOST] capturing (1024x768 fullscreen, timedemo)"
ssh "${SSH_OPTS[@]}" "$HOST" "
  if killall -TERM ioquake3 2>/dev/null; then sleep 2; fi
  killall -KILL ioquake3 2>/dev/null || true
  sleep 1
  cd $REMOTE_DIR || exit 9"
# Launch through the shared one-game guard (build-host#147, quake3#78).
LG_OUT="$("$REPO_ROOT/scripts/launch-game.sh" "$HOST" ioquake3 --max-secs "$((TMO + 120))" -- \
  sh -c "cd $REMOTE_DIR && exec ./ioquake3.app/Contents/MacOS/ioquake3 \
  +set fs_basepath $REMOTE_DIR +set fs_homepath $REMOTE_DIR \
  +set r_mode -1 +set r_customwidth $SS_W +set r_customheight $SS_H +set r_fullscreen 1 \
  +set com_maxfps 0 +set timedemo 1 +demo $DEMO +exec autoshot.cfg" 2>&1)" || { echo "[shot $HOST] $LG_OUT" >&2; exit 2; }
GPID="$(printf '%s\n' "$LG_OUT" | sed -n 's/^PID //p' | tail -1)"
ssh "${SSH_OPTS[@]}" "$HOST" "
  cd $REMOTE_DIR || exit 9
  j=0
  while [ \$j -lt $TMO ]; do
    if ! kill -0 $GPID 2>/dev/null; then break; fi
    sleep 1; j=\$((j+1))
  done
  killall -TERM ioquake3 2>/dev/null; sleep 2; killall -KILL ioquake3 2>/dev/null || true
  rm -f baseq3/autoshot.cfg
  ls baseq3/screenshots/*.jpg 2>/dev/null | wc -l | tr -d ' '"

OUT="$REPO_ROOT/docs/screenshots"
mkdir -p "$OUT"
TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
scp -q "${SSH_OPTS[@]}" "$HOST:$REMOTE_DIR/baseq3/screenshots/*.jpg" "$TMPD/" 2>/dev/null || { echo "[shot $HOST] FAIL: no screenshots produced" >&2; exit 1; }

n=0
for f in $(ls "$TMPD"/*.jpg 2>/dev/null | sort); do
  printf -v idx '%02d' "$n"
  cp "$f" "$OUT/q3-$HOST-$idx.jpg"
  n=$((n+1))
done
echo "[shot $HOST] saved $n screenshots -> $OUT/q3-$HOST-NN.jpg"

# Same direct-exec of the bundle binary as the bench scripts, same LaunchServices
# damage on Lion — repair it before we leave. See scripts/lsregister-app.sh.
"$(dirname "$0")/lsregister-app.sh" "$HOST" --quiet || true
