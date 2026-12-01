# scripts/ - the pipeline

Build, deploy, bench and release tooling for this port. Contracts and gotchas
are in [`CLAUDE.md`](CLAUDE.md); the decisions behind them are in
[`../docs/adr/`](../docs/adr/).

## Pipeline

```
build.sh <g3|g4|lion|i386>                 # one slice on a claimed Intel build host -> build/ioquake3-<t>
build-fat.sh                             # four slices + arm64 if present, lipo -> build/ioquake3-fat
lease-arm64.sh stage|run                # arm64 slices on a leased Apple Silicon VM (offline bundle, builds under /tmp)
build-gamedylibs.sh [arm64]              # the 6 native game dylibs (arm64: the 3 Apple Silicon ones, run locally) -> build/gamedylibs/
make-app.sh                              # -> build/ioquake3.app
make-dmg.sh [version]                    # -> dist/ioquake3-OldMac-<v>.dmg  (Tiger G4 only)
deploy.sh <host>                         # fat binary + app + cfg -> /Applications/Quake3/
deploy-dmg.sh <host> [version]           # install the DMG the way a user does
smoke-dmg.sh <host> [demo]                  # does the installed app actually run
distribute-data.sh <host>                # baseq3 pk3s from the data-source host (~482M)
safebench.sh <host> <WxH> [demo] [+set ...]   # THE timedemo runner
parallel-bench.sh [--quick|--reset|--no-<host>] <host>...   # safebench legs -> benchmarks/results.csv
sweep.sh <host> [sweep-file]             # which cvar costs fps on ONE host (sweeps/*.txt); not a bench
screenshot.sh <host>    [demo] [count]   # -> docs/screenshots/
lsregister-app.sh <host>                 # LaunchServices repair, see adr/0010
install-host-tools.sh [host ...]         # one-time reboot-recovery setup
build-server-linux.sh [--arch x86_64|aarch64]   # Linux dedicated server
make-icon.py <source.png>                # -> MacOSX/ioquake3.icns, see adr/0014
```

## Shims and helpers

`pick-build-host.sh`, `pick-bench-host.sh`, `deploy-dmg.sh`, `smoke-dmg.sh`,
`bench-evidence.sh`, `launch-game.sh`, `check-controls.sh`, `notary-precheck.sh` and `macho-archs.sh` (run as a command: prints the Mach-O slice names from header bytes, no `otool`; unknown slices print `cpuN/M`) are shims at a fixed path: each execs
the build-host script at this repo's pin (`shared-scripts.pin`) through
`shared.sh`, adding only the port files the pinned copy cannot find (`dmg-port.conf`,
`bench-adapter.sh`). Edit the canonical script in old-mac-build-host, never the
shim's target. `common.sh` (the one `SSH_OPTS`, `res_guard`, the `slice_flags` table), `claim-self.sh`
(host lock) and `rsync-extra.sh` are sourced, not run.

## Bench tools

`safebench.sh` is the one timedemo runner. `parallel-bench.sh` runs it on several
hosts and appends `benchmarks/results.csv`. `sweep.sh` is for tuning one host's
config: a file of cvar rows under `sweeps/`, measured against one baseline. A
host in `fleet-hosts.sh --gpu rv351` runs only at its `--native` resolution;
`res_guard` refuses anything else.

## Hosts

Scripts take a host alias as an argument; none name one. Which aliases exist,
their roles and OS: `scripts/shared.sh fleet-hosts.sh [--cap C] [--role R]`
and `docs/fleet-hosts.md` in old-mac-build-host. Specs and slice mapping:
[`../docs/HARDWARE.md`](../docs/HARDWARE.md).

## bundle/

`autoexec-<arch|cpu-gpu class>.cfg` - the per-arch baselines and per-class overlays
bundled into the app's `Resources/` (`../docs/adr/0007`). `Info.plist`, and
`set-bundle-bit` plus its source (`../docs/adr/0014`).

`docker/` holds the Linux server build image; `host-bin/` holds the reboot
recovery scripts installed onto the bench Macs.
