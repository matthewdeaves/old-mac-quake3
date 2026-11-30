#!/usr/bin/env bash
#
# lease-arm64.sh - build the arm64 slices on a leased Apple Silicon VM.
#
#   lease-arm64.sh stage [<bundle-dir>]    on the workstation, any time, needs network once
#   lease-arm64.sh run   [<bundle-dir>] [<out-dir>]    during a lease, no VM internet needed
#
# The VM is borrowed for a short lease and wiped afterwards, so nothing lives
# there: `stage` builds a self-contained bundle (the committed source, the pinned
# SDL2 and sdl12-compat tarballs, a cmake tarball for a VM without cmake, and
# source-stamp.sh), `run` rsyncs it to /tmp on the VM, builds under /tmp, copies
# the result back and deletes /tmp/q3-lease. Build only under /tmp, aim for under
# 15 minutes, and say "done" to the lease owner when `run` has returned.
#
# Outputs (<out-dir>, default <bundle-dir>/../arm64):
#   ioquake3-arm64, libSDL-1.2.0-arm64.dylib, libSDL2-2.0.0.dylib,
#   gamedylibs/{cgame,qagame,ui}arm64.dylib, .arm64-stamp/ (source stamp)
# Fuse with: copy them into build/ (gamedylibs into build/gamedylibs/) of a
# checkout at the commit named in <out-dir>/BUILD-INFO, then scripts/build-fat.sh.
# build-fat refuses a slice whose source stamp differs from that tree, so the
# checkout must be clean and at that commit.
#
# Connection: Q3_LEASE_SSH_HOST (default admin@127.0.0.1), Q3_LEASE_SSH_PORT
# (default 2222; empty for an ssh alias), Q3_LEASE_KEY (optional identity file).
# Host keys are ignored: the VM is rebuilt for every lease.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(cd "$HERE/.." && pwd)"
REMOTE_DIR=/tmp/q3-lease
CMD="${1:-}"
BUNDLE="${2:-${Q3_LEASE_BUNDLE:-$HOME/.cache/oldmac-q3-lease/bundle}}"

# The pinned dependencies: name, sha256, url. Bump deliberately, then re-bench.
SDL2_TGZ=SDL2-2.32.4.tar.gz
SDL2_SHA=f15b478253e1ff6dac62257ded225ff4e7d0c5230204ac3450f1144ee806f934
SDL2_URLS="https://www.libsdl.org/release/$SDL2_TGZ https://github.com/libsdl-org/SDL/releases/download/release-2.32.4/$SDL2_TGZ"
SDL12_TGZ=sdl12-compat-release-1.2.76.tar.gz
SDL12_SHA=e889ac9c7e8a6bdfc31972bf1f1254b84882cb52931608bada62e8febbf0270b
SDL12_URLS="https://github.com/libsdl-org/sdl12-compat/archive/refs/tags/release-1.2.76.tar.gz"
CMAKE_TGZ=cmake-3.31.6-macos-universal.tar.gz
CMAKE_SHA=330b9514f5112e5ed4fb08b8b05803b776fd9b539a6ae12927d14dcc0ee2ba8d
CMAKE_URLS="https://github.com/Kitware/CMake/releases/download/v3.31.6/$CMAKE_TGZ"

sha256_of() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# fetch_pinned <dir> <file> <sha256> <url...>: keep a verified file, else download and verify.
fetch_pinned() {
	local dir="$1" f="$2" sha="$3" u; shift 3
	if [ -f "$dir/$f" ] && [ "$(sha256_of "$dir/$f")" = "$sha" ]; then return 0; fi
	for u in "$@"; do
		curl -fsSL -o "$dir/$f.part" "$u" || continue
		if [ "$(sha256_of "$dir/$f.part")" = "$sha" ]; then mv "$dir/$f.part" "$dir/$f"; return 0; fi
		echo "lease-arm64: $u is not sha256 $sha" >&2
	done
	rm -f "$dir/$f.part"
	echo "lease-arm64: could not fetch $f" >&2
	return 1
}

stage() {
	local commit
	[ -z "$(git -C "$PROJ" status --porcelain)" ] || {
		echo "lease-arm64: the tree is dirty; commit first, the arm64 stamp must match a commit" >&2; exit 1; }
	commit="$(git -C "$PROJ" rev-parse HEAD)"
	mkdir -p "$BUNDLE/deps"
	# shellcheck disable=SC2086  # URL lists are deliberate word-split
	fetch_pinned "$BUNDLE/deps" "$SDL2_TGZ" "$SDL2_SHA" $SDL2_URLS
	# shellcheck disable=SC2086
	fetch_pinned "$BUNDLE/deps" "$SDL12_TGZ" "$SDL12_SHA" $SDL12_URLS
	# shellcheck disable=SC2086
	fetch_pinned "$BUNDLE/deps" "$CMAKE_TGZ" "$CMAKE_SHA" $CMAKE_URLS
	cp "$("$HERE/shared.sh" --resolve source-stamp.sh)" "$BUNDLE/deps/source-stamp.sh"
	# The tree as committed, minus what the source stamp excludes (see build-arm64.sh).
	rm -rf "$BUNDLE/src" && mkdir -p "$BUNDLE/src"
	git -C "$PROJ" archive HEAD | tar -x -C "$BUNDLE/src"
	rm -rf "$BUNDLE/src/benchmarks"
	cat > "$BUNDLE/run-on-vm.sh" <<'VM'
#!/bin/sh
# Runs ON the leased VM, from /tmp/q3-lease. Builds only under this directory.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
case "$HERE" in /tmp/*) ;; *) echo "run-on-vm: refusing to build outside /tmp ($HERE)" >&2; exit 1;; esac
[ "$(uname -m)" = arm64 ] || { echo "run-on-vm: not an arm64 Mac" >&2; exit 1; }
export Q3_ARM64_DEPS="$HERE/deps" Q3_ARM64_PREFIX="$HERE/prefix"
cd "$HERE/src"
scripts/build-arm64.sh
scripts/build-gamedylibs.sh arm64
O="$HERE/out"; rm -rf "$O"; mkdir -p "$O/gamedylibs"
cp build/ioquake3-arm64 build/libSDL-1.2.0-arm64.dylib build/libSDL2-2.0.0.dylib "$O/"
cp build/gamedylibs/*arm64.dylib "$O/gamedylibs/"
cp -R build/.arm64-stamp "$O/.arm64-stamp"
echo "run-on-vm: done"
VM
	chmod +x "$BUNDLE/run-on-vm.sh"
	printf 'commit %s\nstaged %s\n' "$commit" "$(date -u +%FT%TZ)" > "$BUNDLE/BUILD-INFO"
	echo "lease-arm64: bundle for ${commit:0:10} at $BUNDLE ($(du -sh "$BUNDLE" | cut -f1))"
}

run() {
	# host and ssh_cmd are globals: the EXIT trap reads them after this function returns.
	local out="${3:-$BUNDLE/../arm64}" port="${Q3_LEASE_SSH_PORT-2222}" s
	host="${Q3_LEASE_SSH_HOST:-admin@127.0.0.1}"
	ssh_cmd=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
	[ -z "$port" ] || ssh_cmd+=(-p "$port")
	[ -z "${Q3_LEASE_KEY:-}" ] || ssh_cmd+=(-i "$Q3_LEASE_KEY")
	[ -x "$BUNDLE/run-on-vm.sh" ] || { echo "lease-arm64: no bundle at $BUNDLE; run '$0 stage' first" >&2; exit 1; }
	s=$(date +%s)
	trap '"${ssh_cmd[@]}" "$host" "rm -rf $REMOTE_DIR" >/dev/null 2>&1 || true' EXIT
	"${ssh_cmd[@]}" "$host" "rm -rf $REMOTE_DIR && mkdir -p $REMOTE_DIR"
	rsync -a --delete -e "${ssh_cmd[*]}" "$BUNDLE/" "$host:$REMOTE_DIR/"
	"${ssh_cmd[@]}" "$host" "$REMOTE_DIR/run-on-vm.sh"
	mkdir -p "$out"
	rsync -a --delete -e "${ssh_cmd[*]}" "$host:$REMOTE_DIR/out/" "$out/"
	cp "$BUNDLE/BUILD-INFO" "$out/BUILD-INFO"
	[ "$("$HERE/macho-archs.sh" "$out/ioquake3-arm64")" = arm64 ] || { echo "lease-arm64: slice is not arm64" >&2; exit 1; }
	echo "lease-arm64: arm64 slices in $out after $(( ($(date +%s) - s) / 60 )) min; tell the lease owner: done"
}

case "$CMD" in
	stage) stage ;;
	run) run "$@" ;;
	*) echo "usage: lease-arm64.sh stage|run [<bundle-dir>] [<out-dir>]" >&2; exit 2 ;;
esac
