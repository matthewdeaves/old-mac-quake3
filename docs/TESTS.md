# Test entry points

## Local checks
Repository and binary-format contracts: `tests/test-repo.sh`, `tests/test-macho-archs.sh`.
Benchmark and renderer regressions: `tests/test-bench-data.py`, `tests/test-ssao-fallback.py`, `tests/test-stream-buffers.py`. Join-log regression: `tests/test-join-log.sh`.
Host-script helpers (parallel-bench, claim-self, `res_guard`, `gcc14_home`, `claim_build_host`): `tests/test-host-scripts.sh`. Shim forwarding: `tests/test-shims.sh`. `deploy.sh`, `make-dmg.sh` (checksum retry and failure paths) and `release-check.sh` against fake ssh: `tests/test-release-scripts.sh`; the real hdiutil run and the Tiger md5 still need a live `make-dmg.sh`.

## Installed artifact
`scripts/release-check.sh` checks the release inputs described in `docs/RELEASE.md`. Use `docs/BUILD-COMMANDS.md` for installed smoke and `docs/BENCH-COMMANDS.md` for safebench.
