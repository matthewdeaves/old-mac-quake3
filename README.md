# Quake III Arena for old Macs

![Quake III Arena on an iMac G5](docs/images/readme/quake3-3.jpg)

Quake III Arena for PowerPC, Intel and Apple Silicon Macs, from Mac OS X 10.3.9 Panther to today's macOS. It is one app built on [ioquake3](https://ioquake3.org/), and it picks settings to suit the Mac it is running on.

## Download

**[Get the latest release](https://github.com/matthewdeaves/old-mac-quake3/releases/latest)** and pick `ioquake3-<version>-Classic-Mac.dmg`.

The one disk image works on every Mac listed below. It is signed and notarised by Apple, so it opens normally on new Macs too.

## Which Macs

| Mac | System |
|---|---|
| PowerPC G3, G4 and G5 | Mac OS X 10.3.9 or later |
| 32-bit Intel (Core Solo, Core Duo) | Mac OS X 10.4 to 10.6.8 |
| 64-bit Intel | Mac OS X 10.6 or later |
| Apple Silicon (M1 and later) | macOS 11 or later |

What has been tested on real Macs is in [docs/SUPPORT.md](docs/SUPPORT.md).

## Install

1. Open the disk image and drag the `ioquake3` folder to Applications.
2. Copy your Quake III data into the `baseq3` folder inside it. File names must be lower case.
   - `pak0.pk3` from your CD, GOG or Steam copy
   - `pak1.pk3` to `pak8.pk3` from the 1.32 update
3. Open `ioquake3.app`.

The game data is not included.

## Screenshots

<table>
<tr>
<td width="50%"><img src="docs/images/readme/quake3-1.jpg" alt="Power Mac G4"><br>Power Mac G4</td>
<td width="50%"><img src="docs/images/readme/quake3-2.jpg" alt="Blue and white Power Mac G3, Panther"><br>Blue and white Power Mac G3, Panther</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/readme/quake3-5.jpg" alt="G4 Mac mini, Tiger"><br>G4 Mac mini, Tiger</td>
<td width="50%"><img src="docs/images/readme/quake3-4.jpg" alt="iMac G5"><br>iMac G5</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/readme/quake3-6.jpg" alt="G4 Mac mini, Tiger"><br>G4 Mac mini, Tiger</td>
<td width="50%"><img src="docs/images/readme/quake3-7.jpg" alt="G4 Mac mini, Tiger"><br>G4 Mac mini, Tiger</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/readme/quake3-8.jpg" alt="Intel Mac mini, Lion"><br>Intel Mac mini, Lion</td>
<td width="50%"><img src="docs/images/readme/quake3-g5.jpg" alt="Power Mac G5"><br>Power Mac G5</td>
</tr>
</table>

## Controls

| Action | Keys |
|---|---|
| Move and strafe | W A S D |
| Look | Mouse |
| Fire | Left mouse button, Ctrl |
| Zoom | Middle mouse button |
| Jump, crouch | Space, C |
| Weapons | 1 to 0, mouse wheel |
| Scores, chat | Tab, T |
| Full screen or window | Alt-Enter |
| Menu, console | Esc, `` ` `` |

You can change these in Setup > Controls. The full list is in [docs/CONTROLS.md](docs/CONTROLS.md).

The game starts full screen at your desktop's resolution, or 800x600 on a G3.

## Running a server

There is a Linux server too. Read [server/README.md](server/README.md) before you put one on the internet.

## Building it yourself

See [docs/BUILD-COMMANDS.md](docs/BUILD-COMMANDS.md), [docs/BUILD-FACTS.md](docs/BUILD-FACTS.md) and [docs/RELEASE.md](docs/RELEASE.md).

## Licence and credits

GPL-2.0: see [COPYING.txt](COPYING.txt). Thanks to id Software and the [ioquake3](https://github.com/ioquake/ioq3) project, whose own readme is kept in [README](README).

## More games for old Macs

[Quake](https://github.com/matthewdeaves/old-mac-quakespasm), [Quake II](https://github.com/matthewdeaves/old-mac-quake2), [Half-Life](https://github.com/matthewdeaves/old-mac-half-life-1), [Marathon](https://github.com/matthewdeaves/alephone)
