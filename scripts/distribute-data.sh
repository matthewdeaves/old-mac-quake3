#!/usr/bin/env bash
#
# distribute-data.sh <host> — copy the baseq3 game data (9 pk3s, ~482M) from
# SRC_HOST (the machine with Quake III installed) to a bench machine's
# /Applications/Quake3/baseq3/. Relays through a local cache because the PPC/old
# Macs are NOT in SRC_HOST's ssh config — only this orchestration host can
# reach the whole fleet. Idempotent: rsync only ships missing/changed pk3s.
#
# NEVER touches SRC_HOST's read-only install.
# Source is SRC_HOST's own canonical install, /Applications/Quake3/baseq3/
# (old-mac-quake3#50: no loose ~/quake3-play). pak0 is PAK0.PK3 on some hosts,
# hence the *.PK3 include. SRC_HOST=<alias> is required: any fleet
# Mac whose install holds all 9 pk3s.
#
set -euo pipefail

MACHINE="${1:?usage: distribute-data.sh <host>}"

# Hold the host lock for the whole run (see claim-self.sh).
# shellcheck source=claim-self.sh
. "$(dirname "${BASH_SOURCE[0]}")/claim-self.sh"
claim_self "$MACHINE" "distribute-data" "$0" "$@"
SRC_HOST="${SRC_HOST:?set SRC_HOST=<alias of the host holding the 9 pk3s>}"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
SRC_DIR="/Applications/Quake3/baseq3"
PROJ_LOCAL="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$PROJ_LOCAL/build/baseq3-cache"        # gitignored (under build/)
REMOTE_DIR="/Applications/Quake3/baseq3"
ONLY_PK3=(--include='*.pk3' --include='*.PK3' --exclude='*')

[ "$MACHINE" = "$SRC_HOST" ] && { echo "$MACHINE is the data source — nothing to do."; exit 0; }

# shellcheck source=rsync-extra.sh
. "$(dirname "$0")/rsync-extra.sh"
RSYNC_EXTRA="$(rsync_extra "$MACHINE")"

mkdir -p "$CACHE"
echo "==> cache baseq3 pk3s from $SRC_HOST -> $CACHE (first time pulls ~482M)"
rsync -av -e "ssh ${SSH_OPTS[*]}" --partial "${ONLY_PK3[@]}" "$SRC_HOST:$SRC_DIR/" "$CACHE/"

# `workstation` is this machine itself (docs/adr/0019, pick-bench-host.sh's
# LOCAL_ALIASES) - no sshd, no hostkey, so ship via a local copy instead of
# ssh+rsync-over-network, into THIS host's own home, not a remote tilde.
if [ "$MACHINE" = workstation ]; then
	LOCAL_DIR="$REMOTE_DIR"
	echo "==> ship pk3s -> workstation:$LOCAL_DIR (local copy)"
	mkdir -p "$LOCAL_DIR"
	rsync -av --partial "${ONLY_PK3[@]}" "$CACHE/" "$LOCAL_DIR/"

	echo "==> verify on workstation"
	( cd "$LOCAL_DIR" && echo -n '  pk3 count: ' && ls ./*.[pP][kK]3 2>/dev/null | wc -l && du -ch ./*.[pP][kK]3 2>/dev/null | tail -1 | sed 's/^/  total: /' )
else
	echo "==> ship pk3s -> $MACHINE:$REMOTE_DIR"
	ssh "${SSH_OPTS[@]}" "$MACHINE" "mkdir -p $REMOTE_DIR"
	rsync -av -e "ssh ${SSH_OPTS[*]}" --partial $RSYNC_EXTRA "${ONLY_PK3[@]}" "$CACHE/" "$MACHINE:$REMOTE_DIR/"

	echo "==> verify on $MACHINE"
	ssh "${SSH_OPTS[@]}" "$MACHINE" "cd $REMOTE_DIR && echo -n '  pk3 count: ' && ls *.[pP][kK]3 2>/dev/null | wc -l && du -ch *.[pP][kK]3 2>/dev/null | tail -1 | sed 's/^/  total: /'"
fi
echo "==> [$MACHINE] data distributed."
