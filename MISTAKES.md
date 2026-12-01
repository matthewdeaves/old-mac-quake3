# Mistakes

Search by date or ticket; newest records first.
Archive: `docs/archive/MISTAKES.md` contains the verbatim detailed accounts.
Dates added to undated accounts identify their recorded evidence or first Git record, not a newly inferred incident date.

## 2026-12-01 A smoke ran the old v0.6.21 binary on a PowerPC Mac after the deploy failed
During the v0.6.22 fleet install, the per-host script ran `deploy-dmg.sh` and then `smoke-dmg.sh` without checking the deploy result. On the iMac G5 the deploy failed (another port's idle claim held the host), so the smoke launched whatever was installed: v0.6.21, which has no deferred quit and is never to run on PowerPC. It quit by itself, but the rule was broken. A related slip in the same round: a job was requeued without first matching its container by command line, so its log was overwritten. Fix: the host script exits on a failed deploy (`DEPLOY_FAILED_NO_SMOKE`), then verifies the installed binary md5 against the stage before any smoke, then checks `baseq3/pak0.pk3` is over 400 MB before any launch (`SKIPPED_NO_GAME_DATA`), and treats "CLAIM LOST" as fatal. Never smoke after an unchecked deploy.

## 2026-11-30 The 7a52a379 `_exit` guard was a partial fix for signal-time teardown
It added `if( com_quitting ) _exit( 1 )` to `Sys_SigHandler` after a G3 crash, but covered only a quit begun by `Com_Quit_f`, left TERM/INT/HUP tearing down inside the handler, and `_exit` with a fullscreen GL context held is the KILL-like exit `docs/adr/0009` warns wedges these drivers. The real fix is to never tear down in a signal handler (see BUGFIXES.md, same date).

## 2026-11-30 release A/B in the tools container: evidence vanished, and a killed container left a bench half done
`bench-evidence.sh` writes its bundle under `$HOME/oldmac/evidence/quake3/` inside the throwaway tools container; without that directory mounted from the host the bundle was gone before `verdict.txt` was written (every run rc=1, no fps). Mount a host directory at that path. Separately, the container running a four-pair A/B on a Lion mini was killed (exit 137, cause not found) between a deploy and a bench: the last candidate round was lost and reruns there failed while another session's build loaded the host, so that host has 4 baseline and 3 candidate rounds. Run a long interleave as one claim, and match containers by their command line, never by image, when stopping one.

## 2026-09-25 g5-imac went unresponsive after a clean timedemo at native resolution (2026-09-25)
**What happened.** `bench-evidence.sh g5-imac baseline-r1` at `BENCH_RES=1440x900` (g5-imac's confirmed native resolution, `docs/PROFILING.md`, no mode switch involved) ran a real timedemo to completion -- 1260 frames, 34.2 seconds, 36.8 fps printed by `CL_DemoCompleted()` -- and then the host went unresponsive.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## #71 follow-up: Gap 1 fixed (build-host#119/6b42c47, shared-v2), Gap 2 still open, plus a Jenkins caller found
Pin bumped to `shared-v2` tonight (2026-09-25), verified empirically: a real claim through `scripts/shared.sh pick-bench-host.sh --run intel-mini-snowleopard ...` now shows `OWNER` as `matt@arm64-laptop:old-mac-quake3`, not `retro-shared`.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-28 A correct `-mmacosx-version-min` stamp does not mean the binary runs there (2026-08-28)
**The smell:** "the compiler accepts `-mmacosx-version-min=10.6`, the linker stamps `LC_VERSION_MIN_MACOSX version 10.6` on the output, so it targets 10.6." Issue #39 asked whether `intel-imac-2019` (Sequoia 15.7.9, its own clang 17) could cross-...
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-23 A one-liner that reports on six machines is itself a thing that has to be right (2026-08-23)
Verifying that a stale config had been removed from six bench machines, the check was: a=$(ls ~/Desktop/quake3/baseq3/autoexec.cfg 2>/dev/null && echo PRESENT || echo none) On success `ls` prints THE PATH as well as the word, so `$a` holds two lines.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-23 A timeout is not a crash, and the harness says "crash" (2026-08-23)
`smoke-dmg.sh` reported "no fps line; the production launch did not render a demo (crash or hang)" for intel-mini-lion.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-22 The Makefile has two ARCH ladders that look alike, and only the second one is ours - 2026-08-22
Checking whether the `i386` slice JIT-compiles the QVM or interprets it, I read the ARCH cases at `Makefile:314-345`.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-22 A quoted heredoc protects the shell, not the GitHub gate (2026-08-22)
Three issues in this repo were closed without anyone deciding to close them.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-21 Modern ioquake3 (SDL2 / CMake) was ruled out for the PPC fleet - caught at planning
**The smell:** "just clone ioquake3 HEAD, it's the most maintained, newer is better." HEAD was pinned before anyone checked the runtime envelope.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.

## 2026-08-20 `-faltivec` silently un-stamps the cpusubtype - inherited: guarded here
**The smell:** `-arch ppc7400 -mcpu=7400` is on the command line, so the binary must be stamped `ppc7400`.
Full cause, fix and evidence: `docs/archive/MISTAKES.md`, search the distinctive heading text.
