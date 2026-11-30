#!/bin/sh
# Fix Launch Problems.command - clears the macOS "downloaded from the
# internet" flag that can make ioquake3.app launch cut off from its own
# data files (App Translocation, macOS 10.12 Sierra and later). Safe to run
# more than once; does nothing if there is nothing to fix. Same helper as
# the other old-Mac ports: no copy, no install, it fixes the
# folder it sits in, wherever that is.
#
# Self-contained on purpose: no sidecar helper folder to lose in a drag.
# Keep it in the same folder as ioquake3.app and baseq3/.
set -eu
cd "$(dirname "$0")"
echo "Fixing ioquake3's launch flags..."
echo

if [ ! -e "ioquake3.app" ]; then
	echo "Couldn't find ioquake3.app next to this script."
	echo "Keep this file inside the 'ioquake3' folder and try again."
	echo
	printf 'Press Return to close this window...'
	read -r _
	exit 1
fi

# The bug this script fixes (App Translocation silently running ioquake3.app
# from a randomized sandbox path, cut off from its own baseq3/) was introduced in
# macOS 10.12 Sierra. Below that -- every PowerPC OS, and Intel through Lion --
# it cannot happen, so running this would only ever be a no-op that looks like
# it did something. Say so instead and stop, matching the user's own report,
# 2026-09-03: silently no-op'ing through steps that don't apply is worse than
# an explicit "you don't need this."
os_version="$(sw_vers -productVersion 2>/dev/null || echo 0)"
os_major="$(echo "$os_version" | cut -d. -f1)"
os_minor="$(echo "$os_version" | cut -d. -f2)"
needs_fix=1
case "$os_major" in
	''|*[!0-9]*) needs_fix=1 ;;	# couldn't read a version -- don't skip on a guess
	*)
		if [ "$os_major" -lt 10 ]; then
			needs_fix=0
		elif [ "$os_major" -eq 10 ]; then
			case "$os_minor" in
				''|*[!0-9]*) : ;;	# 10 with no readable minor -- don't skip on a guess
				*) [ "$os_minor" -lt 12 ] && needs_fix=0 ;;
			esac
		fi
		;;
esac

if [ "$needs_fix" = 0 ]; then
	echo "This Mac is running macOS $os_version, which is older than macOS 10.12"
	echo "Sierra -- the version that introduced the \"downloaded from the internet\""
	echo "App Translocation behavior this script fixes. It can't happen on this Mac,"
	echo "so there is nothing for this script to do."
	echo
	echo "You don't need this. Just double-click ioquake3.app."
	echo
	printf 'Press Return to close this window...'
	read -r _
	exit 0
fi

TARGET="."

# Presence check trusted only via -l's printed output (see
# clear-launch-quarantine.sh): xattr's own exit codes lie about presence on
# more than one xattr build encountered on this fleet.
has_quarantine() { xattr -l "$1" 2>/dev/null | grep -q '^com\.apple\.quarantine:'; }

had_flag=0
find "$TARGET" 2>/dev/null | while IFS= read -r f; do
	has_quarantine "$f" && echo found
done | grep -q found && had_flag=1

# Fast recursive form first (modern xattr); fall back to a manual walk with
# non-recursive -d per file for older xattr builds (no -r flag at all on
# some OS versions still in the fleet) that would otherwise just print
# usage and do nothing.
xattr -dr com.apple.quarantine "$TARGET" >/dev/null 2>&1 || true
find "$TARGET" 2>/dev/null | while IFS= read -r f; do
	xattr -d com.apple.quarantine "$f" >/dev/null 2>&1 || true
done

if [ "$had_flag" = 1 ]; then
	echo "Cleared the download flag."
else
	echo "Nothing to fix -- no download flag was set."
fi

# Force LaunchServices to re-register: a stale registration can make Finder
# open the wrong copy, independent of the quarantine flag.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -x "$LSREGISTER" ]; then
	find "$TARGET" -maxdepth 4 -iname "*.app" -print 2>/dev/null | while IFS= read -r a; do
		[ -n "$a" ] || continue
		"$LSREGISTER" -f "$a" >/dev/null 2>&1 || true
	done
fi

# Quake III data is traditionally shipped with upper-case names (PAK0.PK3) and
# the volume may be case-sensitive, so look for the common spellings. Say it
# plainly, right here, the last thing before they try again.
HAVE_PAK0=0
for f in baseq3/pak0.pk3 baseq3/PAK0.PK3 baseq3/Pak0.pk3 baseq3/pak0.PK3 baseq3/PAK0.pk3; do
	[ -f "$f" ] && HAVE_PAK0=1 && break
done
if [ "$HAVE_PAK0" = 0 ]; then
	echo
	echo "*** No baseq3/pak0.pk3 yet -- ioquake3.app will not start a game until you add it. ***"
	echo "Put your Quake III Arena data here:"
	echo "  $(pwd)/baseq3/pak0.pk3                       (from your own copy of the game)"
	echo "  $(pwd)/baseq3/pak1.pk3 ... pak8.pk3        (pak1-pak8 come from the 1.32 point release)"
fi

echo
echo "Done. Close this window, then double-click ioquake3.app again."
echo
printf 'Press Return to close this window...'
read -r _
