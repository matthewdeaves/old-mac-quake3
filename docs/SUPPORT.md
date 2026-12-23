# Supported Macs in detail

One binary with five slices. The CPU alone selects the slice, so a Mac whose OS is older than its slice needs will not launch it.

| CPU | Slice | OS needed |
|---|---|---|
| G3 | `ppc750` | Mac OS X 10.3.9 or later |
| G4 and G5 | `ppc7400` (AltiVec) | Mac OS X 10.3.9 or later |
| Intel 32-bit only (Core Solo / Duo) | `i386` | Mac OS X 10.4 to 10.6.8 |
| Intel 64-bit | `x86_64` | Mac OS X 10.6 or later |
| Apple Silicon | `arm64` | macOS 11 or later |

The `i386` slice has run only under `arch -i386` on a 64-bit Intel Mac (Snow Leopard); no 32-bit-only Intel Mac is in the fleet. Since 0.6.23 every Intel slice is built against the Mac OS X 10.10 SDK with the same minimum OS (10.4 for `i386`, 10.6 for `x86_64`), so each records an honest SDK version for notarisation. A G4 on Panther has not been run on hardware. PowerPC and Intel slices use SDL 1.2 and the GL1 renderer. The `arm64` slice uses `sdl12-compat` over a bundled SDL 2.32.4 and runs rend2 (`docs/adr/0017`).

## Signing

The notarised 0.6.22 re-cut and later releases are signed with a Developer ID and notarised by Apple. Earlier builds are ad-hoc signed only.
