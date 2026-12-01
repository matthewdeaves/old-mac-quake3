# Test entry points

## Local checks
Repository and binary-format contracts: `tests/test-repo.sh`, `tests/test-macho-archs.sh` (the `scripts/macho-archs.sh` shim against printf-built Mach-O headers; fixture mode runs the vendored canonical copy `tests/fixtures/macho-archs.sh` via a stub `shared.sh`, with `OLDMAC_BUILDHOST_REPO` set it runs the pinned one and checks the vendored copy is identical).
Benchmark and renderer regressions: `tests/test-bench-data.py`, `tests/test-ssao-fallback.py`, `tests/test-stream-buffers.py`. Join-log regression: `tests/test-join-log.sh`. Deferred TERM/INT/HUP quit (host-compiled handler plus wiring checks): `tests/test-deferred-quit.sh`.
Host-script helpers (parallel-bench, claim-self, `res_guard`, `gcc14_home`, `claim_build_host`): `tests/test-host-scripts.sh`. Shim forwarding: `tests/test-shims.sh`. `deploy.sh`, `make-dmg.sh` (checksum retry and failure paths) and `release-check.sh` against fake ssh: `tests/test-release-scripts.sh`; the real hdiutil run and the Tiger md5 still need a live `make-dmg.sh`.

## Installed artifact
`scripts/release-check.sh` checks the release inputs described in `docs/RELEASE.md`. Use `docs/BUILD-COMMANDS.md` for installed smoke and `docs/BENCH-COMMANDS.md` for safebench.

`tests/gate.sh` runs the hermetic suite plus `tests/test-standard.sh` (pin, shared.sh identical to the pin, controls.tsv, shims, no `--handoff`, release DMGs HFS+/SPUD) and shellcheck via docker; `scripts/push.sh` runs it before every push. A file outside the release path may carry `# std-dmg-exempt: <reason>`.
