# scripts/ - contracts and gotchas

Build locks, remote process lifetime and Q3 timedemo contracts.
The rsync destination and fullscreen shutdown rules follow specific incidents.
Sections cover hard rules, machine/process traps and bench details.

The full reasoning is in `docs/adr/`; the hazards are repeated here because
they bite inside these scripts.

## Hard rules

- **rsync target directory is ALWAYS `oldmac/quake3/src/`** on whichever build host -
  never `oldmac/` itself (Half-Life's tree and the SDL trees live there), a
  sister port's directory or `<host>:~/`. The scripts hardcode the DIRECTORY
  (`PROJ_REMOTE=oldmac/quake3/src`, guarded); they do not hardcode the HOST. #50.
- **The build host is chosen at runtime.** `build.sh`, `build-fat.sh` and
  `build-gamedylibs.sh` call `pick-build-host.sh --acquire` and release on exit.
  `BUILD_HOST=<alias>` pins one; `--status` shows both. `build-fat.sh` and
  `build-gamedylibs.sh` hold ONE host for their whole run, because the slices
  must be lipo'd together on the same box. `docs/adr/0004`
- **`build.sh` flocks `build/.build.lock`.** Don't run g3 and g4 by hand in
  parallel: both are `ARCH=ppc`, share the remote tree, and race `.o` files into
  a wrong-subtype binary. Use `build-fat.sh`, which sequences them. The flock is
  per-checkout and cannot see a build another repo started on the same mini -
  that is what the picker's on-host lock is for.
- After a build, sanity-check `scripts/macho-archs.sh build/ioquake3-g3` -> `ppc750`, `-g4` ->
  `ppc7400`, `-lion` -> `x86_64`. The build's own `lipo` assertion is the real
  guard. `docs/adr/0003`
- **Never modify** the read-only Q3 install at
  the Lion mini's `~/Games/ioquake3/`, or the shared `/Developer/SDKs`.

## Machine and process gotchas

- **Make the engine QUIT ITSELF; never KILL a fullscreen app.** `+set nextdemo
  quit`. `killall -KILL` on a rendering fullscreen ioquake3 wedges it in
  uninterruptible GPU-driver exit and hangs the WindowServer until a reboot.
  `killall -TERM` is a backstop only; **never `pkill`** (absent on Tiger and
  Panther). Native resolution only - a mode switch hard-hangs the G5's R300
  driver. `safebench.sh` encodes the whole pattern. `docs/adr/0009`
- Recover a wedged Mac with `ssh <m> '~/bin/qsreboot.sh'`, but only after the
  one-time NOPASSWD setup (`install-host-tools.sh` then `sudo
  qsreboot-setup.sh`), and confirm it actually cycles.
- **A released bench lock is not proof the work stopped.** `--run`'s contract
  is that the lock lives as long as the COMMAND — if that command is an ssh
  session that backgrounds the engine (`... &`) and returns while the engine
  is still alive, the lock releases with the ssh, not with the engine. Any
  ad-hoc script or one-off command that backgrounds a process on a fleet
  machine must either wait for that process to actually exit, or reboot the
  host and verify it cycled (never trust a TERM's exit code). `safebench.sh`
  encodes the reboot backstop; that is why it never orphans an engine.
  Issue #29 — reproduced once, no fix in `scripts/` needed because nothing
  shipped here has the bug; this note is the fix, for the next ad-hoc command
  typed at a prompt.
- **Tiger's `ps` lies**: `comm` is not a valid keyword on 10.4, and `ps ax`
  truncates at 79 columns. Use `killall -0 <name>` or `ps -axc -o pid,ucomm`.
- **Panther `/bin/sleep` is integer-only** - `sleep 0.2` returns instantly. Poll
  loops use `sleep 1`.
- **the G3 needs rsync `--protocol=29`** (Panther ships rsync 2.5.x).
- **the Lion mini sleeps** - "No route to host" means asleep; wake and retry.
- Any script that direct-execs the engine must call `lsregister-app.sh` on the
  way out. `docs/adr/0010`

## Bench specifics (Q3 is not Quake)

- Quake III `timedemo` prints `<N> frames <S> seconds <F> fps ...`. Run with
  `+set logfile 2` (line-flushed) and poll `baseq3/qconsole.log` for that line;
  don't rely on Q3 auto-quitting after a demo.
- The `<demo>` argument is a real Q3 demo name (e.g. `four`), not `demo1/2/3`.
  Point-release `.dm_68` demos live in `pak8.pk3`.
- `qconsole.log` lands under `fs_homepath`; `safebench.sh` sets `fs_homepath` to the install dir
  so it writes into `/Applications/Quake3/baseq3/` (moved off `~/Desktop/`
  2026-09-04, old-mac-quake3#49 -- TCC silently denies a headless launch read
  access there on modern macOS, with nothing written to qconsole.log; then off
  `~/quake3-play/` onto the canonical `/Applications/Quake3` install, #51).
- `benchmarks/results.csv` is **rolling history** - never wipe it mid-round.
  `--reset` is the only wipe and backs up first.
- `safebench.sh` takes `<host> <WxH> [demo]`; `parallel-bench.sh` fixes the order.

## Claims

Every script that drives a fleet Mac re-execs under `scripts/pick-bench-host.sh --run`, so the host is claimed for the run. Check `scripts/pick-bench-host.sh --status` before assuming a box is idle. `BENCH_NO_LOCK=1` is for debugging the picker only.
