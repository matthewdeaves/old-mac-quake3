# Bugfixes

Search by date or ticket; newest records first.
Archive: `docs/archive/BUGFIXES.md` contains the verbatim detailed accounts.
Dates added to undated accounts identify their recorded evidence or first Git record, not a newly inferred incident date.

## 2026-12-01 DMG window: one folder to drag (0.6.23)
`make-dmg.sh` put `ioquake3.app`, `baseq3/` and `CONTROLS.md` loose in the image window, while the published 0.6.22 image (repacked by hand for notarisation) and the fleet release standard show ONE folder plus a README. `make-dmg.sh` now builds that layout itself: the window holds `README.txt` and `ioquake3/` (the app, `baseq3/` with the default binds and a "PUT YOUR GAME FILES HERE.txt" note, README.txt, CONTROLS.md). The README says the app is Developer ID signed and notarised and has no Fix Launch Problems step. `set-bundle-bit` and the end-to-end md5 list follow the new path; `scripts/dmg-port.conf` has `IMAGE_ROOT=ioquake3`.

## 2026-12-01 Notarisation: Intel slices against the 10.10 SDK (0.6.23)
The 0.6.22 Intel slices (the ioquake3 i386 and x86_64 slices, both Intel slices of `libSDL-1.2.0.dylib`, and the three `*x86_64.dylib` game modules) had no `LC_VERSION_MIN_MACOSX` at all: Lion's clang 1.7 and ld64-97 linked them with no `-isysroot`. The notary accepted that, but it is a loophole, and `notary-precheck.sh` fails it ("no version load command"). Fix: `slice_flags` builds both Intel slices with Xcode 4.6.3's clang 4.2 and ld64-136 against the real `~/local/sdks/MacOSX10.10.sdk` on the build mini. The floors stay where they were (i386 10.4, x86_64 10.6), so each slice now records minos 10.4 or 10.6 and sdk 10.10, and links libSystem 1213. Nothing edits a load command afterwards. clang 4.2 cannot parse the 10.10 Foundation headers (`NS_RETURNS_INNER_POINTER` on `@property`), so the build writes a private copy of `NSObjCRuntime.h` with only that ARC-only macro blanked, outside the SDK, and finds it first with `-I`. This code is not ARC.
The Intel slices of `code/libs/macosx/libSDL-1.2.0.dylib` are rebuilt from matthewdeaves/SDL-1.2 `retro/intel-sdk1010` (SDL 1.2.15, the 32-bpp fix, and upstream's two 10.9 SDK palette fixes) by its `retro/build-intel-sdk1010.sh`. That build has no iconv: the 10.10 SDK's libiconv stub records compatibility 7.0.0 and Tiger ships 5.0.0. The ppc and arm64 slices are the signed bytes that shipped in 0.6.22 (the 0.6.22 file in the repo had them unsigned, and a DMG made on a host without codesign would carry an unsigned arm64 slice, which the notary refuses).
A floor check of every undefined symbol against the 10.4u SDK (i386) and a real 10.6.8 system (x86_64) found one call Tiger lacks: `cl_watchlink.c` chose `DNSServiceGetAddrInfo` (10.5+) by SDK version, so the i386 slice bound it at a 10.4 floor. The 0.6.22 i386 slice had the same bug, built against Lion's SDK. The call now follows the deployment target (`MAC_OS_X_VERSION_MIN_REQUIRED`); the txtRecord type still follows the SDK. The PowerPC and arm64 compiles are unaffected.
0.6.23 ships the 0.6.22 PowerPC and arm64 slices byte for byte, including the stub-fused `*ppc.dylib` modules, and new i386 and x86_64 slices only.

## 2026-12-01 `Fix Launch Problems.command` removed from the DMG
Matt tested notarised builds on Apple Silicon: the app finds its data without the helper, so it no longer ships. The DMG, its README.txt and the repo README install steps are now: drag the folder out, add the data, double-click the app. `fix-support/` (it held only `set-bundle-bit` for the helper) is no longer shipped either; `make-dmg.sh` still sets the Finder bundle bit on the app, sending the tool beside the image instead of inside it. `scripts/dmg-port.conf` keeps both names as optional OWNED entries so deploys remove them from existing installs.

## 2026-12-01 Notarisation findings: HFS+/APM disk image, and PowerPC-only game dylibs need stub slices
Notarising the 0.6.22 DMG surfaced two things. (1) The disk image has to be a classic single-partition HFS+ image (`Apple_HFS`, no APFS, no GPT) so it mounts on every supported macOS from 10.3.9 and passes the notary service; check with `7z l` before any fleet work. (2) `baseq3/cgameppc.dylib`, `qagameppc.dylib` and `uippc.dylib` are PowerPC-only Mach-O files, which breaks Gatekeeper and the notary ticket. PlayBook added x86_64 and arm64 stub slices to those three (never loaded by the game); their PowerPC slices stay code-identical to the signed build and only the signature blob changes, so compare content before the code signature, not whole-slice hashes. Also: the arm64 slice of the main executable is signed without allow-unsigned-executable-memory (Intel and PowerPC keep it). Source unchanged at 0ff04ad3.

## 2026-11-30 SIGTERM/SIGINT/SIGHUP tore the engine down inside the signal handler and hard-hung a G5
A test script sent a fullscreen v0.6.21 a TERM, then 3 s later a HUP, then another TERM; the G5 Dual (Radeon 9600, Leopard) locked up and needed a power cycle. `Sys_SigHandler` ran CL_Shutdown/SV_Shutdown/Sys_Exit (renderer, SDL video, display release) inside the handler, interrupting the main thread mid-GL; the first teardown stalled, the HUP hit the DOUBLE SIGNAL FAULT branch and ran SDL_Quit again on top of it. Fixed forward: TERM, INT and HUP now only set a `volatile sig_atomic_t` (`code/sys/sys_quitreq.h`), and the main loop in `sys_main.c` runs `Com_Quit_f` between frames (the console `quit` path); repeats do nothing. Crash signals keep `Sys_SigHandler` and its `com_quitting` guard. Test: `tests/test-deferred-quit.sh`. Needs a real-hardware check and a new release.

## 2026-11-30 build-fat.sh file(1) summary guarded
The `file` line after the fat fuse aborted under `set -euo pipefail` where file(1) is absent; it is informational and now runs only when `command -v file` finds it (the slice check is macho-archs.sh).

## 2026-11-29 Slice flags held twice; why the GCC 14 PowerPC flags are what they are
`build.sh` and `build-gamedylibs.sh` each carried the g3/g4/lion flag table; both now call `slice_flags` in `scripts/common.sh`. GCC 14 flags (#39, recipe from old-mac-quakespasm#37): `-nostdinc` plus explicit `-isystem` order, because GCC 14's fixincludes pulls a mismatched `machine/ansi.h` whatever the SDK; `-fnext-runtime`, because it defaults to the GNU ObjC runtime, which cannot talk to Cocoa; `-Wno-error=incompatible-pointer-types`, because rend2 passes a `uint32_t *` where `SDL_opengl.h` wants a `GLuint *` (same size on 32-bit; Apple gcc-4.0 only warned); `-maltivec -mabi=altivec`, not `-faltivec` (FSF spelling); `gcc14-ppc-objc`, not `gcc14-ppc`, which has no cc1obj. Both ppc slices build against the 10.3.9 SDK at min 10.3, not 10.4: dyld grades by CPU subtype alone, so a G4 on Panther gets no fallback. i386 is min 10.4 and untested on hardware (no 32-bit-only Intel Mac in the fleet). The game-module scripts' design: `docs/adr/0008`, `0003`, `0017`; `build-gamedylibs.sh arm64` replaced `build-gamedylibs-arm64.sh`.

## 2026-09-29 `safebench.sh` never launched the game when `baseq3/qconsole.log` was absent
`safebench.sh` never launched the game when `baseq3/qconsole.log` was absent: the pre-clean ssh ended on `mv -f qconsole.log qconsole.log.prev`, which returns 1 with no old log, so `pre_rc=1` skipped the launch and the run read NO-FPS-LINE with empty output.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-28 `safebench.sh` ran a full `qsreboot.sh` cycle the instant a single post-run `reachable()` check failed, even though (per the 2026-09-27 fix below) we already knew…
`safebench.sh` ran a full `qsreboot.sh` cycle the instant a single post-run `reachable()` check failed, even though (per the 2026-09-27 fix below) we already knew this box can go briefly unreachable and self-recover with no reboot at all.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-27 `safebench.sh`'s reboot backstop (`reboot_m()`) reported "REBOOTING via qsreboot.sh..
`safebench.sh`'s reboot backstop (`reboot_m()`) reported "REBOOTING via qsreboot.sh...
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-23 `deploy-dmg.sh` never detached the DMG on Panther
`deploy-dmg.sh` never detached the DMG on Panther: it detached by mountpoint, and Panther's `hdiutil detach` takes only a device name, so it failed silently (`-force` too).
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-23 `smoke-dmg.sh`'s bare-`open` pre-check could hang forever on Tiger's first-launch consent dialog (`open` blocked in `LSConsentToLaunch`), holding the bench claim
`smoke-dmg.sh`'s bare-`open` pre-check could hang forever on Tiger's first-launch consent dialog (`open` blocked in `LSConsentToLaunch`), holding the bench claim.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-02 `Fix Launch Problems.command`'s local-disk-copy fix (below) was not actually sufficient for `set-bundle-bit`
`Fix Launch Problems.command`'s local-disk-copy fix (below) was not actually sufficient for `set-bundle-bit`.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-02 `Fix and Install.command` copied `ioquake3.app` to `~/Applications/quake3` instead of fixing it wherever the user actually put it -- inconsistent with quakespasm and…
`Fix and Install.command` copied `ioquake3.app` to `~/Applications/quake3` instead of fixing it wherever the user actually put it -- inconsistent with quakespasm and alephone, both reworked the same day to fix-in-place (user drags the game where they want; the command just clears quarantine/bundle-bit and re-registers there), and not what the user asked for: "the command…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-02 `Fix and Install.command` (shipped in v0.6.12, same day) silently never cleared quarantine on a real browser-downloaded DMG
`Fix and Install.command` (shipped in v0.6.12, same day) silently never cleared quarantine on a real browser-downloaded DMG.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-09-02 DMG install could App-Translocate on modern macOS
DMG install could App-Translocate on modern macOS.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-30 `code/rend2/tr_image_jpg.c`'s `R_JPGErrorExit` called `ri.Error(ERR_FATAL, ...)` unconditionally on any libjpeg decode error (#41) - no `setjmp`/`longjmp` recovery at…
`code/rend2/tr_image_jpg.c`'s `R_JPGErrorExit` called `ri.Error(ERR_FATAL, ...)` unconditionally on any libjpeg decode error (#41) - no `setjmp`/`longjmp` recovery at all, unlike `code/renderer/tr_image_jpg.c` (fixed for the classic renderer back in `40e10ce3`, #17).
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-29 Seven files' AltiVec include guards (`snd_mix.c`, `renderer/tr_shade.c`, `renderer/tr_shade_calc.c`, `renderer/tr_surface.c`, `rend2/` copies of the same three)…
Seven files' AltiVec include guards (`snd_mix.c`, `renderer/tr_shade.c`, `renderer/tr_shade_calc.c`, `renderer/tr_surface.c`, `rend2/` copies of the same three) skipped `<altivec.h>` on any `MACOS_X` build (#39), which only works because Apple's gcc-4.0.1 exposes `vec_*` as bare compiler built-ins under `-faltivec`.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-29 the 2019 iMac and the G5 iMac shipped `com_maxfps "0"` (uncapped) like every other machine tier, but unlike `arm64` and the quad G5 never got the fix those two tiers…
the 2019 iMac and the G5 iMac shipped `com_maxfps "0"` (uncapped) like every other machine tier, but unlike `arm64` and the quad G5 never got the fix those two tiers already carry for the same bug: at high enough fps the client's `CMD_BACKUP` (64-slot) usercmd ring wraps faster than a real internet round trip, so `CG_DrawDisconnect` (`cg_draw.c`) declares a healthy connection…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-28 `smoke-dmg.sh`/`bench.sh`/`safebench.sh` deleted `baseq3/qconsole.log` as pre-launch "clean slate" setup, destroying the previous run's evidence right when a…
`smoke-dmg.sh`/`bench.sh`/`safebench.sh` deleted `baseq3/qconsole.log` as pre-launch "clean slate" setup, destroying the previous run's evidence right when a crash/hang needs it (cross-port finding from old-mac-half-life-1 ADR 0018, same bug there).
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-28 Filesystem crash cluster, six upstream fixes (#17, `750a15c8`)
Filesystem crash cluster, six upstream fixes (#17, `750a15c8`): `FS_FOpenFileReadDir` left a stale non-zero handle on not-found; `FS_Seek` double-seeked a streamed file and discarded the correct result; `FS_CreatePath` incremented a NULL pointer on any path with no separator; `FS_CheckPak0` dereferenced `path->pack` one line before its own NULL guard;…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-28 ppc750 build broken by `CFErrorRef` (#37, `b9f002a1`)
ppc750 build broken by `CFErrorRef` (#37, `b9f002a1`): `b7a99846`'s App Translocation fix used a Leopard-only CoreFoundation type in a file that builds once from shared source across every slice.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-25 Net message, patch collision, and infostring security and bounds fixes (#17, `cc0b3e68`)
Net message, patch collision, and infostring security and bounds fixes (#17, `cc0b3e68`): MSG_ReadBits/MSG_WriteBits buffer overflow checks and exact limits (upstream d2b1d124/1e309787/3a702ded); Huffman compressor/decompressor maxoffset bounds; q3msgboom crash in MSG_ReadString (9f294ce5); MSG_ReadDeltaKey mask indexing fix (b4ad5a84); CM_AddFacetBevels bounds and…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-25 Float-precision loss in shader and wave time math (#17, `33e83a11`, upstream 30fdd88c/59b1262b/6f0736ce)
Float-precision loss in shader and wave time math (#17, `33e83a11`, upstream 30fdd88c/59b1262b/6f0736ce): shaderTime, floatTime, clampTime, and timeOffset widened to double; wave-value, turbulent, and rotate calculations use int64_t; animated-image index modulus replaced with wrap loop.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Seventeen renderer fixes from upstream (#17, `40e10ce3`)
Seventeen renderer fixes from upstream (#17, `40e10ce3`): one corrupt .jpg in a pk3 killed the whole engine (now non-fatal per texture), light-grid OOB reads, drawSurfs overflow clamped on the wrong variable with portals/mirrors, skybox cull-state order dependency, shift-by-32 UB at exactly 32 dlights, stencil shadows dying past 500-vertex batches, font cache leak per…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Any ERR_DROP during Com_Init segfaulted instead of exiting with "Error during initialization" (#36, `c2fa4e50`)
Any ERR_DROP during Com_Init segfaulted instead of exiting with "Error during initialization" (#36, `c2fa4e50`): CL_ClearMemory dereferenced com_sv_running before that cvar is registered.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Nine client/net fixes from upstream (#17, `4c29d38e`)
Nine client/net fixes from upstream (#17, `4c29d38e`): snapshot delta against an overwritten parseEntities slot, VOIP sender index read before range check, connect-string and serverinfo buffer overflows, connectionless print/echo accepted from any address, console history OOB, bind case-sensitivity, Alt+Enter repeat.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Ten filesystem/cvar security holes from upstream (#17, `4f1e8cb5`)
Ten filesystem/cvar security holes from upstream (#17, `4f1e8cb5`): VM/server could rewrite protected cvars, fs_game accepted `..` traversal from a malicious server, VM could write files with dylib/qvm/pk3 extensions, autoexec/q3config could load out of pk3s.
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Sound mixer OOB writes (#17, `eca6aa54`)
Sound mixer OOB writes (#17, `eca6aa54`): resampler `samplefrac` accumulator overflowed on long sounds (upstream 2ef641b9), paint-buffer index went negative after ~4.5 h uptime (84daa282), NULL soundData mixed (a167110f), background-track restart called Q_strncpyz with src==dst (57eae5da).
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Shader parser accepted `name {garbage` and a missing closing brace silently ate the next shader file's first shader (#17, `9d94ce5b`, upstream eb73dcb7/3ec2b02d);…
Shader parser accepted `name {garbage` and a missing closing brace silently ate the next shader file's first shader (#17, `9d94ce5b`, upstream eb73dcb7/3ec2b02d); tcMod args overflowed a 1024 buffer via raw strcat (eeeaf3f1); rgbGen const read uninitialized stack (e5f54c58); flares died after vid_restart (d526eacd) and fogged with fogNum 0 (00c1831e); rail/lightning…
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.

## 2026-08-23 Map entity lump parsing stopped at the first empty key/value, silently dropping every later entity (#17, `d35fb252`, upstream c8c7bb1d); skin Hunk_Alloc took…
Map entity lump parsing stopped at the first empty key/value, silently dropping every later entity (#17, `d35fb252`, upstream c8c7bb1d); skin Hunk_Alloc took sizeof(pointer) not sizeof(struct) at two sites (a5fbc1bf); PNG tRNS length check could never fire, `(!x) == 2` (fda03ee4).
Full cause, fix and evidence: `docs/archive/BUGFIXES.md`, search the distinctive heading text.
