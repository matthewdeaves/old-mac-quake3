#!/usr/bin/env bash
#
# deploy.sh <host> — ship the fat binary + per-machine config to a bench
# Mac. Quake III runs from /Applications/Quake3/ with baseq3/ alongside the
# binary (no .app needed for benching). Adapted from ~/quakespasm/scripts.
#
# Game data (baseq3/*.pk3) is NOT shipped by this script — it originates on
# the data-source host (the one with Q3 installed) and is copied by
# scripts/distribute-data.sh. This script checks how many pk3s are present and
# warns if there are none (see the presence check below), rather than deploying
# them itself. The .app bundle (icon, Info.plist, fat binary) is built by
# make-app.sh and IS deployed here alongside the loose ioquake3-bench binary.
#
set -euo pipefail
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

MACHINE="${1:?usage: deploy.sh <host>}"

# Hold the host lock for the whole run (see claim-self.sh).
# shellcheck source=claim-self.sh
. "$(dirname "${BASH_SOURCE[0]}")/claim-self.sh"
claim_self "$MACHINE" "deploy" "$0" "$@"
PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
FAT="$PROJ_LOCAL/build/ioquake3-fat"
SDL_DYLIB="$PROJ_LOCAL/code/libs/macosx/libSDL-1.2.0.dylib"
SDL2_DYLIB="$PROJ_LOCAL/code/libs/macosx/libSDL2-2.0.0.dylib"   # arm64 slice only
BUNDLE="$PROJ_LOCAL/scripts/bundle"
APP="$PROJ_LOCAL/build/ioquake3.app"
SBB="$BUNDLE/set-bundle-bit"     # fat (ppc+x86_64) Finder bundle-bit setter
REMOTE_DIR="/Applications/Quake3"

test -f "$FAT" || { echo "deploy.sh: build/ioquake3-fat missing — run build-fat.sh first"; exit 1; }
test -f "$SDL_DYLIB" || { echo "deploy.sh: $SDL_DYLIB missing"; exit 1; }

# shellcheck source=rsync-extra.sh
. "$HERE/rsync-extra.sh"
RSYNC_EXTRA="$(rsync_extra "$MACHINE")"

echo "==> [$MACHINE] ensure remote dir + check for game data"
ssh "${SSH_OPTS[@]}" "$MACHINE" "mkdir -p $REMOTE_DIR/baseq3
  n=\$(ls $REMOTE_DIR/baseq3/*.[pP][kK]3 2>/dev/null | wc -l | tr -d ' ')
  echo \"    baseq3 pk3s present: \$n\"
  [ \"\$n\" -ge 1 ] || echo '    ⚠️  no game data here yet — copy baseq3 pk3s before benching'"

# NOT "ioquake3". Finder hides the .app extension, so a loose Mach-O called
# ioquake3 sitting beside ioquake3.app shows up as a SECOND thing called
# "ioquake3", with a generic Unix-executable icon. Only the bundle can be
# opened; double-clicking the loose one cannot work, and on 2026-07-26 that
# duplicate cost real time to rule out while chasing an unrelated launch bug.
# The loose Mach-O stays shippable for exec over ssh, so the file still ships,
# under a name nobody will mistake for the game. Issue #10.
echo "==> [$MACHINE] ship fat binary -> $REMOTE_DIR/ioquake3-bench"
# --checksum: size+mtime can miss a stale binary on these machines.
rsync -av -e "ssh ${SSH_OPTS[*]}" --partial --checksum $RSYNC_EXTRA "$FAT" "$MACHINE:$REMOTE_DIR/ioquake3-bench"
ssh "${SSH_OPTS[@]}" "$MACHINE" "chmod +x $REMOTE_DIR/ioquake3-bench"
# Clear the old name if this machine was deployed to before the rename.
ssh "${SSH_OPTS[@]}" "$MACHINE" "rm -f $REMOTE_DIR/ioquake3"

echo "==> [$MACHINE] ship SDL 1.2 dylib -> $REMOTE_DIR/libSDL-1.2.0.dylib"
# The binary links @executable_path/libSDL-1.2.0.dylib; the fat dylib (ppc +
# i386 + x86_64 + arm64) must sit next to it. dyld picks the matching slice at
# runtime. The first three members are genuine SDL 1.2; the arm64 one is
# sdl12-compat, because SDL 1.2 has no arm64 build. docs/adr/0017.
rsync -av -e "ssh ${SSH_OPTS[*]}" --partial --checksum $RSYNC_EXTRA "$SDL_DYLIB" "$MACHINE:$REMOTE_DIR/libSDL-1.2.0.dylib"

# The shim dlopen()s a real SDL2 at runtime, "@loader_path/libSDL2-2.0.0.dylib"
# first, so ship ours beside the binary rather than leave it to find whatever is
# installed. Inert on PowerPC and Intel, which never open it.
if [ -f "$SDL2_DYLIB" ]; then
  echo "==> [$MACHINE] ship SDL2 dylib (for the arm64 slice) -> $REMOTE_DIR/libSDL2-2.0.0.dylib"
  rsync -av -e "ssh ${SSH_OPTS[*]}" --partial --checksum $RSYNC_EXTRA "$SDL2_DYLIB" "$MACHINE:$REMOTE_DIR/libSDL2-2.0.0.dylib"
fi

# No per-machine autoexec.cfg is written into baseq3/ any more (#63, 2026-09-23).
# The .app applies its bundled per-arch/GPU/machine/OS cfgs itself (ADR 0007),
# and baseq3/autoexec.cfg is the PLAYER's file, executed after that auto-config,
# so a copy left here froze the machine on whatever profile was current at the
# last dev deploy: mini-intel kept a 23 Aug vsync-on profile through two
# releases that changed it.

# --- ioquake3.app bundle (icon + double-click play) ---------------------------
# One fat-binary .app per machine. Sits at /Applications/Quake3/ioquake3.app;
# ioquake3 strips the bundle path (Sys_StripAppBundle) so fs_basepath = /Applications/Quake3,
# finding the baseq3/ alongside. The raw ./ioquake3-bench above is kept for loose-binary runs.
"$HERE/make-app.sh" >/dev/null
echo "==> [$MACHINE] ship ioquake3.app -> $REMOTE_DIR/ioquake3.app"
rsync -a -e "ssh ${SSH_OPTS[*]}" --delete --partial --checksum $RSYNC_EXTRA "$APP/" "$MACHINE:$REMOTE_DIR/ioquake3.app/"
ssh "${SSH_OPTS[@]}" "$MACHINE" "chmod +x $REMOTE_DIR/ioquake3.app/Contents/MacOS/ioquake3"

if [ -f "$SBB" ]; then
  echo "==> [$MACHINE] set Finder bundle bit (so the .app shows the icon, not a folder)"
  rsync -a -e "ssh ${SSH_OPTS[*]}" --partial $RSYNC_EXTRA "$SBB" "$MACHINE:$REMOTE_DIR/.set-bundle-bit"
  ssh "${SSH_OPTS[@]}" "$MACHINE" "chmod +x $REMOTE_DIR/.set-bundle-bit && $REMOTE_DIR/.set-bundle-bit $REMOTE_DIR/ioquake3.app 2>&1 | sed 's/^/    /' || echo '    (bundle-bit set failed — non-fatal)'"
fi

# --- re-register the bundle with LaunchServices -------------------------------
# Repair the target's LS record so the app still opens by DOUBLE-CLICK. Deploying
# is not what breaks it — direct-exec benching is (see lsregister-app.sh) — but a
# fresh bundle should still leave the machine in a launchable state, and this is
# the last point before someone might go and click it.
"$HERE/lsregister-app.sh" "$MACHINE" || true

echo "==> [$MACHINE] verify"
# baseq3/autoexec.cfg is the PLAYER's file and is correctly absent on a clean
# deploy (#63) -- `|| true` so its absence (the common case) doesn't fail this
# whole verify step under set -e and mask a real deploy as failed (found
# 2026-09-25, old-mac-quake3#70: this line alone turned a fully successful
# deploy into an exit-1, skipping the "deployed." line below).
ssh "${SSH_OPTS[@]}" "$MACHINE" "cd $REMOTE_DIR && file ioquake3-bench | sed 's/^/    /' && echo '    app binary:' && file ioquake3.app/Contents/MacOS/ioquake3 | sed 's/^/    /'; ls -la baseq3/autoexec.cfg 2>/dev/null || true"
echo "==> [$MACHINE] deployed."
