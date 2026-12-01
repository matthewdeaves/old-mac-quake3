# ioquake3: old-Mac port

[ioquake3](https://ioquake3.org/) (Quake III Arena) as one `ioquake3.app` for PowerPC, Intel and Apple Silicon Macs, from Mac OS X 10.3.9 Panther to current macOS. It is built on ioquake3's last SDL 1.2 commit. At launch it applies a per-machine `autoexec` chosen by CPU slice, GPU, Mac model and OS.

## Latest release

[Latest release](https://github.com/matthewdeaves/old-mac-quake3/releases/latest), disk image `ioquake3-<version>-Classic-Mac.dmg`. One DMG covers every supported Mac.

The notarised 0.6.22 re-cut and later releases are signed with a Developer ID and notarised by Apple. Earlier builds are ad-hoc signed only.

## Supported Macs

One binary with five slices. The CPU alone selects the slice, so a Mac whose OS is older than its slice needs will not launch it.

| CPU | Slice | OS needed |
|---|---|---|
| G3 | `ppc750` | Mac OS X 10.3.9 or later |
| G4 and G5 | `ppc7400` (AltiVec) | Mac OS X 10.3.9 or later |
| Intel 32-bit only (Core Solo / Duo) | `i386` | Mac OS X 10.4 to 10.6.8 |
| Intel 64-bit | `x86_64` | Mac OS X 10.6 or later |
| Apple Silicon | `arm64` | macOS 11 or later |

The `i386` slice has not been run on hardware. A G4 on Panther has not been run on hardware. PowerPC and Intel slices use SDL 1.2 and the GL1 renderer. The `arm64` slice uses `sdl12-compat` over a bundled SDL 2.32.4 and runs rend2 (`docs/adr/0017`).

## Game data

Your own Quake III Arena data goes in the `baseq3` folder next to `ioquake3.app`, with lower case names:

- `pak0.pk3` from a retail CD, GOG or Steam copy
- `pak1.pk3` to `pak8.pk3` from the 1.32 point release

No game data is in the DMG.

## Install

1. Open the DMG and drag the `ioquake3` folder to `/Applications` (or any folder you own). It holds `ioquake3.app`, `baseq3/` (with `autoexec.cfg`, the default binds), `Fix Launch Problems.command` and `CONTROLS.md`.
2. Put the game data in its `baseq3/` folder.
3. On macOS 10.12 or later, right-click `Fix Launch Problems.command` and choose Open, once. It clears the download quarantine flag on the whole folder; without that, App Translocation hides `baseq3/` from the app. Manual equivalent: `xattr -dr com.apple.quarantine <folder>`. If macOS still blocks the app: System Settings > Privacy & Security > Open Anyway.
4. Double-click `ioquake3.app`.

Keep the folder out of the Desktop, Documents and Downloads: macOS asks about access to those at every launch of an app it cannot identify consistently. The helper is not needed on 10.3.9 to 10.7.

## Controls and fullscreen

| Action | Keys |
|---|---|
| Move | W / S, UP / DOWN |
| Strafe | A / D |
| Turn | LEFT / RIGHT, mouse |
| Jump / crouch | SPACE / C |
| Fire | MOUSE1, CTRL |
| Strafe modifier | MOUSE2, ALT |
| Zoom | MOUSE3 |
| Run / walk | SHIFT |
| Weapons | 1-9, 0, mouse wheel, `[` `]` |
| Scores / chat | TAB / T |
| Vote yes / no | F1 / F2 |
| Menu / console | ESC / `` ` `` or `~` |

Mouse look is on and not inverted. Rebind in Setup > Controls. The full list is in [`docs/CONTROLS.md`](docs/CONTROLS.md).

The game starts fullscreen at the desktop's current resolution, without a video mode switch. The exception is the G3, which starts at a fixed 800x600. Alt-Enter toggles windowed.

## Dedicated server

A headless Linux server (x86_64 and aarch64, glibc 2.31 or newer) builds from the same tree and is released separately as `server-v*`. It ships no game data. Read [`server/README.md`](server/README.md) before exposing it: an open server answers unauthenticated status queries with a larger reply and can be used to reflect traffic.

## Build

See [`docs/BUILD-COMMANDS.md`](docs/BUILD-COMMANDS.md), [`docs/BUILD-FACTS.md`](docs/BUILD-FACTS.md) and [`docs/RELEASE.md`](docs/RELEASE.md).

## License

GPL-2.0, see [`COPYING.txt`](COPYING.txt). Credit: [ioquake3](https://github.com/ioquake/ioq3) and id Software's Quake III Arena engine. The upstream readme is preserved in [`README`](README).

Sister ports: [Quake](https://github.com/matthewdeaves/old-mac-quakespasm), [Quake II](https://github.com/matthewdeaves/old-mac-quake2).
