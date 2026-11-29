#!/usr/bin/env bash
#
# safebench.sh <machine> <WxH> [demo] [extra +set cvars] — SAFE timedemo.
#
# Runs one fullscreen timedemo on a bench machine over ssh and prints its fps,
# launching AND cleanly shutting the engine down before it returns — you should
# never have to quit the game by hand.
#
# The hard-won shape of this (see docs/adr/0009 and MISTAKES.md):
#
#   * ONE ssh session does everything. The engine is BACKGROUNDED (&) but the
#     same session then stays alive polling the log — this is load-bearing. An
#     app whose launching ssh RETURNS immediately loses its Mach bootstrap /
#     WindowServer session and dies with "CFMessagePortCreateLocal failed"
#     before it can even open the display. Keeping the session open (the poll
#     loop) is what lets it render. (This is exactly how the QuakeSpasm port
#     benches.)
#   * NATIVE res only. Pass the machine's native desktop res so fullscreen is a
#     same-mode set (no real mode switch) — the only safe fullscreen on the old
#     Rage 128 / GeForce2 GPUs, which corrupt their LUT on a hard-killed switch.
#   * Clean shutdown via the ENGINE quitting ITSELF: `+set nextdemo quit`. When a
#     timedemo finishes, CL_DemoCompleted() prints the fps line then runs the
#     `nextdemo` cvar as a command (cl_main.c) — so the engine executes `quit` and
#     exits the NORMAL way: SDL restores the display, the pid file is removed, no
#     signal is ever sent. This is the whole game — KILLing a fullscreen ioquake3
#     wedges it in uninterruptible GPU-driver exit (hangs the display until a hard
#     reset). We therefore only TERM/KILL as a LAST-RESORT backstop if self-quit
#     never happens, and NEVER `wait` on the pid.
#   * killall -0 (not `ps | grep`) for existence checks — killall matches the
#     process NAME (ioquake3), so it never false-matches our own shell's argv.
#   * Stale pid file cleanup. Any un-clean prior exit (SIGKILL/SIGPIPE/wedge)
#     leaves ~/Library/Application Support/Quake3/ioq3.pid; the next launch then
#     pops a modal "Abnormal Exit — safe video settings?" dialog (common.c) that
#     BLOCKS forever headless. We rm it before every launch.
#   * The remote block is SELF-BOUNDING (its own poll counter) so a stuck run
#     can't orphan a remote shell even if the host-side `timeout` backstop fires.
#
# Prints: "[machine WxH] <N> frames <S> seconds <F> fps ...".
#
# AUTOCONFIG=1 benches the SHIPPED DEFAULT PROFILE instead of a pinned one: the
# bundled per-arch/per-machine/per-OS cfgs stay ON (no com_archAutoexec 0, and
# no res/vsync overrides: the cfg picks them), with the player's q3config.cfg
# and autoexec.cfg set aside for the run so it sees a fresh install's defaults.
# Both are restored in the same ssh session once the engine has exited. Pass
# the host's native WxH as usual; the printed MODE line is what actually ran.
# hw.model, the GL renderer, the mode and the effective r_/cg_ cvars are
# printed as "CFG:" lines (the "Applying bundled config" lines print before the
# logfile opens, so they are not in qconsole.log). timedemo ignores com_maxfps,
# but NOT vsync: a cfg that sets r_swapInterval 1 (autoexec-mini-intel does)
# benches vsync-quantised, which is what its players get. Check the printed
# r_swapInterval before comparing classes.
set -uo pipefail
M="${1:?usage: safebench.sh <machine> <WxH> [demo] [extra +set...]}"

# Claim this machine for the whole run, exactly as bench.sh:42-46 does.
#
# This was missing, and safebench is the script CLAUDE.md points at as THE safe
# timedemo, so it was the most-used way to drive a bench machine without
# claiming it. Caught on 2026-08-22 when the picker showed yosemite busy with
# two processes, no lock and no owner, during a run of this script.
#
# Re-exec under the picker rather than acquire-here-and-trap: this script sets
# its own EXIT-adjacent handling, and bash traps REPLACE rather than compose, so
# a release trap installed here could be silently discarded and leave the
# machine claimed until the stale reclaim. `--run` makes the lock a property of
# the INVOCATION, so it is released however this exits.
#
# RETRO_BENCH_LOCK guards against the re-exec recursing. BENCH_NO_LOCK=1 skips
# the lock, for debugging the picker itself. It is not a way to get past a
# machine someone else is using.
_PICK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pick-bench-host.sh"
# Compare RETRO_BENCH_LOCK to THIS script's target rather than merely testing
# that it is set. pick-bench-host.sh --run now exports it naming the claimed
# host, so a bare -z test would make this script skip its own claim whenever it
# runs inside any other claim, including one on a DIFFERENT machine. Same-host
# still skips, which is the reentrancy this guard is for.
if [ "${RETRO_BENCH_LOCK:-}" != "$M" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ -x "$_PICK" ]; then
	export RETRO_BENCH_LOCK="$M"
	exec "$_PICK" --run "$M" "safebench" -- "$0" "$@"
fi

RES="${2:?need WxH}"; W=${RES%x*}; H=${RES#*x}
DEMO="${3:-four}"
EXTRA="${4:-}"
AUTOCFG="${AUTOCONFIG:-0}"; [ "$AUTOCFG" = 1 ] || AUTOCFG=0
# shellcheck disable=SC2088
# tilde stays unexpanded on purpose: it must
# resolve on the REMOTE host's home, not this workstation's. See ci.yml.
RDIR='/Applications/Quake3'
PIDF='$HOME/Library/Application Support/Quake3/ioq3.pid'
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
DEADLINE=${SAFEBENCH_TIMEOUT:-260}          # per-run wall-clock budget (seconds)

# REFUSE A COMMAND LINE THE ENGINE WILL SILENTLY TRUNCATE.
#
# Com_ParseCommandLine (code/qcommon/common.c:405,428) splits the command line
# on '+' into at most MAX_CONSOLE_LINES = 32 entries, and when it reaches 32 it
# `return`s. Everything after the 32nd is DISCARDED with no message of any kind.
#
# Entry 0 is the text before the first '+' (the binary path), so 31 '+' groups
# survive. The launch line below contributes 12 of them, which leaves 19 for
# $EXTRA.
#
# Why this needs a check and not a comment. The groups that get dropped are the
# ones at the END, and the end of this line is `+set nextdemo quit +set timedemo
# 1 +demo <demo>` — the three that actually run the benchmark and make the engine
# quit. So an over-long EXTRA does not fail. The engine launches, initialises,
# renders the main menu, and sits there fullscreen until the deadline kills it.
# safebench then reports NO-FPS-LINE, which is indistinguishable from a crash.
#
# Measured 2026-08-23 on yosemite: a 26-group EXTRA pinning the G3 profile for
# issue #15 produced exactly that. The log stopped after "--- Common
# Initialization Complete ---", the engine held the machine for six minutes
# doing nothing, and the run had to be TERMed by hand. Nothing in the output
# said the command line had been truncated.
#
# The count is of literal '+' characters, so a cvar VALUE containing '+' counts
# against the budget. That errs toward refusing, which is the safe direction.
_EXTRA_PLUS=$(printf '%s' "$EXTRA" | tr -cd '+' | wc -c | tr -d ' ')
_FIXED_PLUS=12
_TOTAL_PLUS=$(( _FIXED_PLUS + _EXTRA_PLUS ))
if [ "$_TOTAL_PLUS" -gt 31 ]; then
  echo "[$M] REFUSING: command line has $_TOTAL_PLUS '+' groups ($_FIXED_PLUS fixed + $_EXTRA_PLUS in EXTRA)." >&2
  echo "     The engine keeps 31 (MAX_CONSOLE_LINES 32, code/qcommon/common.c:405)." >&2
  echo "     Past that it drops the REST OF THE LINE silently, including +demo," >&2
  echo "     so the engine would launch and never run the timedemo." >&2
  echo "     Pass at most 19 '+' groups in EXTRA, or set the rest in the machine's" >&2
  echo "     baseq3/q3config.cfg before the run." >&2
  exit 4
fi

reachable() { ssh "${SSH_OPTS[@]}" "$M" 'true' 2>/dev/null; }
boottime()  { ssh "${SSH_OPTS[@]}" "$M" 'sysctl -n kern.boottime' 2>/dev/null; }
# Reboot and VERIFY it actually cycles — qsreboot.sh's Finder fallback can report
# a false success without the machine ever going down, so we confirm it drops off
# the network and returns rather than trusting the exit code. Reachability alone
# is not enough either: reboot_m is only ever called once the host is ALREADY
# unreachable, so the "wait for it to go down" loop below exits on its very
# first check (t stays 0) whether or not qsreboot.sh's ssh command was even
# delivered — a host that was merely stalled (sshd/network hiccup) and
# self-recovers within the 240s window prints the same "back up" a real
# power-cycle would. quake3#69, 2026-09-27: this genuinely happened —
# safebench printed REBOOTING/"back up" for imac-g5, but kern.boottime
# (captured before the run, compared after) was byte-identical, proving no
# reboot occurred. $BOOT_BEFORE is set by the caller right after the initial
# `reachable` check.
reboot_m()  {
  echo "[$M] REBOOTING via qsreboot.sh (verifying it cycles)"
  # shellcheck disable=SC2088
  # tilde stays unexpanded on purpose: it must
  # resolve on the REMOTE host's home, not this workstation's. See ci.yml.
  ssh "${SSH_OPTS[@]}" "$M" '~/bin/qsreboot.sh' 2>/dev/null || true
  local t=0
  while [ $t -lt 60 ]; do ssh "${SSH_OPTS[@]}" "$M" true 2>/dev/null || break; sleep 5; t=$((t+5)); done
  if [ $t -ge 60 ]; then echo "[$M] did NOT go down — reboot FAILED (run 'sudo ~/bin/qsreboot-setup.sh')"; return 1; fi
  t=0
  while [ $t -lt 240 ]; do
    if ssh "${SSH_OPTS[@]}" "$M" true 2>/dev/null; then
      local boot_after
      boot_after="$(boottime)"
      if [ -n "$BOOT_BEFORE" ] && [ -n "$boot_after" ] && [ "$boot_after" = "$BOOT_BEFORE" ]; then
        echo "[$M] back up — but kern.boottime is UNCHANGED ($boot_after): this was NOT a reboot, the host self-recovered from a stall (sshd/network hiccup, not a driver wedge)"
      else
        echo "[$M] back up — kern.boottime changed ($BOOT_BEFORE -> $boot_after): confirmed real reboot"
      fi
      return 0
    fi
    sleep 5; t=$((t+5))
  done
  echo "[$M] did not come back within 240s"; return 1
}

reachable || { echo "[$M] unreachable"; exit 3; }
BOOT_BEFORE="$(boottime)"

# One ssh session does it all: pre-clean, launch backgrounded (the session stays
# alive via the poll loop, so the app keeps its WindowServer session and renders),
# let the engine SELF-QUIT via nextdemo=quit, then read the fps off the on-disk log
# (logfile 2 is line-flushed). Self-bounding: the poll is an integer counter
# (Panther's /bin/sleep is integer-only). Host-side deadline is a last backstop.
#
# NOT `timeout`. GNU coreutils' timeout is not on stock macOS, and this
# workstation has neither it nor gtimeout (measured 2026-08-22). This script
# runs `set -uo pipefail` with no `-e`, so a missing binary failed SILENTLY:
# $out came back empty, every run printed NO-FPS-LINE, and the bench machine was
# never contacted at all. A green-looking failure that never reached the
# hardware is the worst shape this script can have, so the deadline is portable
# now and only falls back when a real timeout exists.
#
# Killing the LOCAL ssh client is safe. The remote block is self-bounding on its
# own poll counter, so the engine still self-quits via nextdemo and restores the
# display even if we stop listening. Nothing is ever signalled to the fullscreen
# app, which is the rule that matters (docs/adr/0009).
TIMEOUT_BIN="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
run_deadline() {
  _secs="$1"; shift
  if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$_secs" "$@"; return $?; fi
  "$@" &
  _p=$!; _t=0
  while [ "$_t" -lt "$_secs" ]; do
    kill -0 "$_p" 2>/dev/null || break
    sleep 1; _t=$((_t+1))
  done
  if kill -0 "$_p" 2>/dev/null; then
    kill -TERM "$_p" 2>/dev/null; sleep 2; kill -KILL "$_p" 2>/dev/null
  fi
  wait "$_p" 2>/dev/null
}
# Launch through the shared guard (build-host#147, quake3#78): scripts/launch-game.sh
# refuses while ANY known game runs on the host, backgrounds the engine on the
# guest with its own watchdog, and --stop is TERM only. It replaces the
# in-session `&` launch this script used to do. Proven not to lose the WindowServer
# session on Lion even though the launching ssh returns (mini-intel, 2026-09-28).
SB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GPID=""
stop_game() {
  [ -n "$GPID" ] || return 0
  "$SB_DIR/launch-game.sh" --stop "$M" "$GPID" >/dev/null 2>&1
  GPID=""
}
trap stop_game EXIT
trap 'stop_game; exit 130' INT TERM

# 1. pak0 check and gentle pre-clean. No KILL here — a wedged fullscreen app
#    won't die cleanly to KILL, and the health check reboots if anything is stuck.
out="$(ssh "${SSH_OPTS[@]}" "$M" "
  cd $RDIR || exit 9
  # Refuse before opening a display or a missing-data dialog. File names on
  # the fleet include both pak0.pk3 and PAK0.PK3.
  have_pak0=0
  for datafile in baseq3/[pP][aA][kK]0.[pP][kK]3; do
    [ -r \"\$datafile\" ] && have_pak0=1
  done
  if [ \"\$have_pak0\" != 1 ]; then
    echo 'Missing readable baseq3/pak0.pk3; restore game data before benching.'
    exit 9
  fi
  killall -TERM ioquake3 2>/dev/null; sleep 2
  rm -f \"$PIDF\"; mv -f baseq3/qconsole.log baseq3/qconsole.log.prev 2>/dev/null
  exit 0   # mv fails when there is no old log; that must not read as a pre-clean failure
" 2>&1)"
pre_rc=$?

# 2. the one-game guard, then the launch. A stray ioquake3 was TERMed above; any
#    OTHER game still running (whoever started it) refuses the run.
if [ "$pre_rc" = 0 ]; then
  busy="$("$SB_DIR/launch-game.sh" --check "$M" 2>&1)"
  if [ -n "$busy" ]; then
    echo "[$M] REFUSING: a game is already running on the host: $busy" >&2
    exit 3
  fi
  # nextdemo=quit → when the timedemo finishes, CL_DemoCompleted prints the fps
  # line and runs 'quit', so the engine exits the NORMAL way (SDL restores the
  # display, pid removed). No signal is ever sent to a rendering fullscreen app.
  if [ "$AUTOCFG" = 1 ]; then
    ENGINE_ARGS="+set fs_basepath $RDIR +set fs_homepath $RDIR +set logfile 2 $EXTRA +set nextdemo quit +set timedemo 1 +cvarlist +demo $DEMO"
    ssh "${SSH_OPTS[@]}" "$M" "cd $RDIR && for c in q3config autoexec; do
      if [ -f baseq3/\$c.cfg ]; then mv -f baseq3/\$c.cfg baseq3/\$c.cfg.safebench-aside; else touch baseq3/.safebench-no-\$c; fi
    done" 2>&1
  else
    ENGINE_ARGS="+set com_archAutoexec 0 +set fs_basepath $RDIR +set fs_homepath $RDIR +set logfile 2 +set r_swapInterval 0 +set r_mode -1 +set r_customwidth $W +set r_customheight $H +set r_fullscreen 1 $EXTRA +set nextdemo quit +set timedemo 1 +demo $DEMO"
  fi
  launched="$("$SB_DIR/launch-game.sh" "$M" ioquake3 --max-secs "$DEADLINE" -- \
    sh -c "cd $RDIR && exec ./ioquake3.app/Contents/MacOS/ioquake3 $ENGINE_ARGS" 2>&1)"
  GPID="$(printf '%s\n' "$launched" | sed -n 's/^PID //p' | tail -1)"
  [ -n "$GPID" ] || echo "[$M] launch-game.sh did not start the engine: $launched" >&2

  # 3. wait for the engine to self-quit (process gone) or error out; self-bounded
  #    on an integer counter, host-side deadline is a last backstop.
  poll="$(run_deadline "$DEADLINE" ssh "${SSH_OPTS[@]}" "$M" "
    cd $RDIR || exit 9
    budget=\$(( $DEADLINE - 25 )); j=0
    while [ \$j -lt \$budget ]; do
      killall -0 ioquake3 2>/dev/null || break            # self-quit = clean exit
      if grep -qE 'ERROR:|Error:' baseq3/qconsole.log 2>/dev/null; then break; fi
      sleep 1; j=\$((j+1))
    done
    killall -0 ioquake3 2>/dev/null && echo 'STILL-RUNNING' || true
  " 2>&1)"
  # backstop ONLY if it didn't self-quit: a gentle TERM via launch-game.sh --stop
  # (handler restores the display). NEVER KILL a fullscreen ioquake3 — that wedges
  # the GPU driver.
  case "$poll" in *STILL-RUNNING*) stop_game ;; esac
  out="$poll"
fi

# 4. read the result and restore the player's cfgs once the engine is gone.
[ "$pre_rc" = 0 ] && out="$out
$(ssh "${SSH_OPTS[@]}" "$M" "
  cd $RDIR || exit 9
  g=0; while [ \$g -lt 12 ]; do killall -0 ioquake3 2>/dev/null || break; sleep 1; g=\$((g+1)); done
  rm -f \"$PIDF\"

  if [ $AUTOCFG = 1 ]; then
    echo \"CFG:hw.model \$(sysctl -n hw.model 2>/dev/null)\"
    # Fixed-string (-F), not -E: Lion's BSD grep refuses a long ERE alternation
    # with \"Regular expression too big\", and since stderr was thrown away
    # below this failed SILENTLY -- every CFG: line but hw.model came back
    # empty on mini-intel/mini-intel2, even though the data was in the log
    # (old-mac-quake3#67). -F has no such compiled-pattern size limit.
    grep -F -e 'GL_RENDERER' -e 'MODE: ' -e ' com_gpu ' -e ' r_custom' -e ' cg_custom' \
      -e ' r_mode \"' -e ' cg_mode \"' -e ' r_fullscreen \"' -e ' cg_fullscreen \"' \
      -e ' r_picmip \"' -e ' cg_picmip \"' -e ' r_texturebits \"' -e ' cg_texturebits \"' \
      -e ' r_colorbits \"' -e ' cg_colorbits \"' -e ' r_depthbits \"' -e ' cg_depthbits \"' \
      -e ' r_ext_multisample \"' -e ' cg_ext_multisample \"' \
      -e ' r_ext_texture_filter_anisotropic \"' -e ' cg_ext_texture_filter_anisotropic \"' \
      -e ' r_textureMode \"' -e ' cg_textureMode \"' -e ' r_dynamiclight \"' -e ' cg_dynamiclight \"' \
      -e ' r_flares \"' -e ' cg_flares \"' -e ' r_fastsky \"' -e ' cg_fastsky \"' \
      -e ' r_subdivisions \"' -e ' cg_subdivisions \"' -e ' r_lodbias \"' -e ' cg_lodbias \"' \
      -e ' r_vertexLight \"' -e ' cg_vertexLight \"' -e ' r_swapInterval \"' -e ' cg_swapInterval \"' \
      -e ' r_detailtextures \"' -e ' cg_detailtextures \"' -e ' r_drawSun \"' -e ' cg_drawSun \"' \
      -e ' r_marks \"' -e ' cg_marks \"' -e ' r_shadows \"' -e ' cg_shadows \"' \
      -e ' r_simpleItems \"' -e ' cg_simpleItems \"' -e ' r_gibs \"' -e ' cg_gibs \"' \
      -e ' r_brass \"' -e ' cg_brass \"' \
      baseq3/qconsole.log 2>/dev/null | sed 's/^/CFG:/'
    # Restore only once the engine is gone: it writes q3config.cfg as it quits,
    # which would otherwise land on top of the player's restored file.
    if killall -0 ioquake3 2>/dev/null; then
      echo 'CFG:WARNING engine still running; player cfgs left in baseq3/*.safebench-aside'
    else
      for c in q3config autoexec; do
        if [ -f baseq3/\$c.cfg.safebench-aside ]; then mv -f baseq3/\$c.cfg.safebench-aside baseq3/\$c.cfg; fi
        if [ -f baseq3/.safebench-no-\$c ]; then rm -f baseq3/\$c.cfg baseq3/.safebench-no-\$c; fi
      done
    fi
  fi
  echo \"FPSLINE:\$(grep -E 'seconds .*fps' baseq3/qconsole.log 2>/dev/null | tail -1)\"
  killall -0 ioquake3 2>/dev/null && echo 'STUCK:1' || echo 'STUCK:0'
" 2>&1)"

fps=$(printf '%s\n' "$out" | sed -n 's/^FPSLINE://p' | tail -1)
[ "$AUTOCFG" = 1 ] && printf '%s\n' "$out" | sed -n 's/^CFG:/  cfg: /p'
stuck=$(printf '%s\n' "$out" | sed -n 's/^STUCK://p' | tail -1)
if [ -z "$fps" ]; then
  printf '[%s] benchmark launch output:\n%s\n' "$M" "$out" >&2
fi
sleep 1

# health check; a machine that went unresponsive or left a stuck (driver-wedged)
# engine gets rebooted so we never leave the fleet in a bad state.
#
# A single failed reachable() right after a fullscreen timedemo can be a
# transient sshd/network stall under the sustained CPU/GPU load, not a real
# wedge: quake3#69 (2026-09-27 and 2026-09-28, imac-g5) both showed
# kern.boottime UNCHANGED across a "host UNRESPONSIVE" call — no reboot ever
# happened, the host just answered ssh again on its own within reboot_m's
# recovery poll. Give it a short grace window to self-recover BEFORE running
# a real qsreboot.sh cycle: a genuine GPU-driver wedge won't clear here and
# still falls through to reboot_m below.
if ! reachable; then
  echo "[$M $RES] ${fps:-NO-FPS} — host unresponsive after run; polling up to ${STALL_GRACE:-90}s for a self-recovery before rebooting (quake3#69)"
  recovered=0; st=0
  while [ $st -lt "${STALL_GRACE:-90}" ]; do
    sleep 5; st=$((st+5))
    if reachable; then recovered=1; break; fi
  done
  if [ $recovered = 1 ]; then
    echo "[$M] host answered again after ${st}s — self-recovered stall, no reboot needed"
  else
    echo "[$M $RES] ${fps:-NO-FPS} — still UNRESPONSIVE after ${st}s"; reboot_m; exit 1
  fi
fi
if [ "${stuck:-0}" = 1 ]; then
  echo "[$M $RES] ${fps:-NO-FPS} — engine STUCK in exit (GPU-driver wedge); rebooting"; reboot_m; exit 1
fi
# We launched the bundle's binary directly (line ~81), which on Lion blanks the
# LaunchServices `executable:` path and makes Finder call the app "damaged".
# Repair it — but only here, past the unresponsive/stuck checks above, so we
# never poke a machine that is mid-reboot. See scripts/lsregister-app.sh.
"$(dirname "$0")/lsregister-app.sh" "$M" --quiet || true

ncrash=$(ssh "${SSH_OPTS[@]}" "$M" "ls ~/Library/Logs/CrashReporter/ioquake3* 2>/dev/null | wc -l | tr -d ' '" 2>/dev/null)
echo "[$M $RES] ${fps:-NO-FPS-LINE}${ncrash:+  (crashlogs=$ncrash)}"
[ -n "$fps" ] && exit 0 || exit 1
