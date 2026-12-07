# NEXTNES: the NES / Famicom for the ZX Spectrum Next KS3

NEXTNES turns a ZX Spectrum Next KS3 (board Issue 5) into an NES / Famicom,
with the Famicom Disk System and NSF music. It runs as a core of its own,
started from the Next's "Select Core" screen, with its own on-screen menu for
choosing games and settings. It is a port of the
[MiST NES core](https://github.com/mist-devel/nes) (Ludvig Strigeus's fpganes
with the changes from [NES_MiSTer](https://github.com/MiSTer-devel/NES_MiSTer))
to the Next, by Mike Cottrell (Retro Port Lab).

![NEXTNES](assets/core_nes.png)

## Contents

- [What it does](#what-it-does)
- [What you need](#what-you-need)
- [Installing](#installing)
- [Using it](#using-it)
- [The menu](#the-menu)
- [Game Genie](#game-genie)
- [Controls](#controls)
- [15 kHz RGB](#15-khz-rgb)
- [Troubleshooting](#troubleshooting)
- [Building from source](#building-from-source)
- [How it works](#how-it-works)
- [Licence](#licence)

## What it does

**Games**

- `.nes` cartridges (iNES and NES 2.0) with the mappers MiSTer's NES core has,
  up to 3 MB.
- `.fds` Famicom Disk System images (with the FDS BIOS, see
  [Installing](#installing)); the core asks for the disk side the game wants,
  or you can pick it in the menu.
- `.nsf` music, played by Loopy's NSF player.
- Battery saves, kept as `\nes\saves\<game>.sav` and written by themselves a
  few seconds after the game saves (at most 30 seconds later for games that
  write all the time), and when you load another game.
- NTSC, PAL or Dendy timing.

**Sound**

- The 2A03's own channels and the cartridges' extra sound chips: VRC6, VRC7,
  MMC5, Namco 163, Sunsoft 5B and the Disk System's.
- Over HDMI (48 kHz) and from the Next's audio jack, smoothed between
  samples, with their own volumes.
- Each channel on or off, the cartridge chips' level, a stereo spread of the
  two square channels, and NES or Famicom output filtering.

**Picture**

- HDMI at 720 x 480 (the default) or 1280 x 720, at 60 Hz for NTSC and 50 Hz
  for PAL and Dendy. Every NES frame is shown exactly once, so scrolling is
  smooth in every region.
- VGA at 31 kHz, or 15 kHz RGB for a CRT or a SCART television (480p mode
  only).
- Aspect ratio 4:3, 8:7 or 1:1, or at 720p a sharper, wider picture where
  every NES dot is exactly 4 pixels; sharp or soft pixel edges.
- The NES's colour emphasis (the tints some games put on the screen).
- 15 palettes or your own `.pal` file, scanlines at 25, 50 or 75 %, and the
  overscan cropped as you like.

**Controls**

- Two joystick ports: Atari-style sticks or Mega Drive 3- and 6-button pads,
  including wireless receivers such as the 8BitDo M30 2.4G.
- The Next's keyboard, or a PS/2 keyboard, as pad 1.
- Every NES button can be remapped to any pad button from the menu, with
  turbo A and B, and the keyboard's keys can be changed too.

**Menu**

- A game list for both SD cards that shows every game in a folder, however
  many, in alphabetical order with folders first.
- Settings are remembered, and the last game starts by itself at power-on.
- Game Genie codes, a cold reset, and the game paused while the menu is open.

**Speed**

- The console logic is MiST's NES core. It runs within 0.07 % of a real NES's
  speed, locked to the picture.

Not on the Next: the Zapper, the Power Pad and the other unusual controllers.

## What you need

- A ZX Spectrum Next KS3, board Issue 5, with 4 MB of RAM.
- An SD card with the Next's system on it, as you already use.
- An HDMI or VGA screen (or a 15 kHz RGB one, see [15 kHz RGB](#15-khz-rgb)).
- A Mega Drive pad or a joystick; the keyboard also works.
- Your own game files. None are included.

## Installing

1. Download the latest zip from the
   [Releases page](https://github.com/RetroPortLab/ZXNEXT-NES/releases) and
   unzip it.
2. Copy the zip's `machines\nes` folder to `\machines\nes` on the Next's SD
   card. It holds three files: `core3.bit`, `core.cfg` and `core.nxi`.
3. Copy the zip's `nes` folder to the root of the card, as `\nes`.
4. Put your games in `\nes`. Subfolders are fine.
5. For Disk System games, put the FDS BIOS in `\nes\disksys.rom` (8 KB; not
   included).
6. Put the card back in the Next, open its **Select Core** screen and choose
   **NES / Famicom**. The first time, the Next writes the core to its flash,
   which takes a little while.

The card should end up like this:

| Path | What it is |
| --- | --- |
| `\machines\nes\core3.bit`, `core.cfg`, `core.nxi` | The core, its name and its picture for the cores screen |
| `\nes\` | Your games (`.nes`, `.fds`, `.nsf`), in subfolders if you like |
| `\nes\disksys.rom` | The FDS BIOS, for Disk System games |
| `\nes\nesnext.cfg` | Settings, written by the core |
| `\nes\palette.pal` | A custom palette, if you want one |
| `\nes\cheats\<game>.txt` | Game Genie codes for a game |
| `\nes\saves\<game>.sav` | Battery saves, written by the core |

`\nes` can be on either of the Next's SD cards.

**Updating:** copy the new `core3.bit`, `core.cfg` and `core.nxi` over the old ones and
start the core again from the Select Core screen. Your settings, games and
saves are untouched.

## Using it

1. Start **NES / Famicom** from the Select Core screen. The first time the
   menu opens; after that your last game starts by itself.
2. Choose **Game**, move to a game and press Enter or fire. It starts
   straight away.
3. To get back to the menu at any time, press the Next's **Drive** button,
   **Extend + Enter**, **F12** on a PS/2 keyboard, or **Start + Z** on a
   6-button Mega Drive pad. The same again closes it.
4. To play another game, open the menu and choose **Game** again. To restart
   the current one, choose **Reset** (or press the Next's **NMI** button).
5. To go back to the Spectrum, switch the Next off and on or reset it.

In the game list: up and down move a line, left and right move a page, and a
letter key jumps to the first game starting with that letter. The list opens
at the game you last played. Long names scroll on the selected line.

## The menu

Move with the cursor keys or a joystick; Enter or fire 1 chooses, fire 2 goes
back. Greyed lines don't apply at the moment and are skipped.

| Item | What it does |
| --- | --- |
| Game | Opens the game list |
| FDS disk side | Disk System games: auto (as the game asks), or 1A, 1B, 2A, 2B |
| FDS eject / next side | Disk System games: ejects the disk, then puts the next side in |
| Save game now | Writes the battery save to the card now |
| Reset | Restarts the current game |
| Cold reset (reload) | Loads the game again from the card, as if switched off and on |
| Invert mirroring | For the odd badly made `.nes` file whose scrolling is wrong; reloads the game |
| Game Genie | The game's codes on or off (see [Game Genie](#game-genie)) |
| Pause in menu | Holds the game still while the menu is open (the picture behind the menu goes black) |
| Controls, Video, Sound | Open those pages (below) |
| Exit menu | Back to the game |

The **Controls** page:

| Item | What it does |
| --- | --- |
| Mega Drive pads | On to read 3- and 6-button pads (the default); off for plain joysticks |
| Player 1 | Which joystick port is player 1 |
| NES A, NES B, NES Select, NES Start | The pad button each NES button uses |
| Turbo A, Turbo B | A pad button that presses A or B 15 times a second while held, or off (default Y and Z) |
| Default buttons | Puts the usual layout back |
| Keyboard | The keys for A, B, Select and Start: Enter on a line, then press the key (Esc keeps the old one). The cursor keys are always the d-pad |

To remap a pad button, move to its line and press Enter or fire, then press the
pad button you want for it (on either port; any key cancels). Left and right
on the line step through the choices instead.

The **Video** page:

| Item | What it does |
| --- | --- |
| System | NTSC, PAL or Dendy (PAL and Dendy run at 50 Hz) |
| Palette | 15 built in, or Custom: your own `\nes\palette.pal` (64 colours of 3 bytes, the usual `.pal` file; a 512-colour one works too) |
| Scanlines | Off, 25 %, 50 % or 75 % |
| Overscan | Shown, or black at the top and bottom, the left edge, both, all four edges, or more (16 lines top and bottom) |
| HDMI video | 480p, or 720p (the VGA connector is off at 720p) |
| Aspect ratio | 4:3, 8:7 pixels (the NES's own shape), 1:1 square pixels, or at 720p "4 pixels a dot" (sharpest, wider) |
| Pixel edges | Sharp, or soft: where the dots come out a pixel wider or narrower than each other, their edges are blended so the unevenness doesn't show |
| VGA output | 480p, or 15 kHz RGB (480p mode only) |
| 15 kHz sync | Composite on the HSYNC pin, or separate H and V syncs |

The **Sound** page:

| Item | What it does |
| --- | --- |
| Square 1, Square 2, Triangle, Noise, DMC | Each of the NES's sound channels on or off |
| Cartridge sound | The cartridges' extra sound chips: off, 50, 75, 100, 125 or 150 % |
| Stereo spread | Off (mono), light or wide: square 1 to the left, square 2 to the right |
| Filter | Off, NES (as a front-loading NES's output: 90 Hz and 440 Hz high-pass, 14 kHz low-pass) or Famicom (37 Hz high-pass, 14 kHz low-pass) |
| HDMI audio | On, or off to send plain DVI for screens that need it |
| HDMI volume, Jack volume | 0 to 100 % in 8 steps |
| Jack output | The Next's audio jack on or off |

A first start with no settings file uses 720p HDMI (the VGA connector is
off: choose 480p in the menu for a VGA monitor), 4:3, NTSC, and sound as the
chips make it.

## Game Genie

Put the codes for a game in `\nes\cheats\<game>.txt`, named like the game
(`Super Mario Bros.nes` -> `\nes\cheats\Super Mario Bros.txt`): one 6- or
8-letter Game Genie code a line, anything after the code ignored, `#` for a
comment line. Up to 8 are used. They're read when the game loads; **Game
Genie** in the menu turns them on and off.

## Controls

Default pad layout:

| NES | Mega Drive pad | 2-button joystick |
| --- | --- | --- |
| A | B | fire 1 |
| B | C | fire 2 |
| Select | A | (keyboard) |
| Start | Start | (keyboard) |

Keyboard (pad 1, together with the joystick; the keys for A, B, Select and Start
can be changed on the Controls page's Keyboard line):

| NES | Key |
| --- | --- |
| D-pad | Cursor keys, or the number pad |
| A | X or K |
| B | Z or J |
| Select | Space, Shift or Tab |
| Start | Enter |

## 15 kHz RGB

**Video and sound → VGA output: 15 kHz RGB.** The VGA port then gives the
NES's own picture: 256 x 240, 15.7 kHz lines, 60 Hz (50 Hz for PAL and Dendy),
with no line doubling, as an RGB monitor or a SCART TV wants it. The menu
appears on that picture; HDMI keeps showing the game at 480p without it.

- Sync is composite (negative) on the VGA **HSYNC** pin (13); VSYNC (14) is
  held high.
- For SCART: red, green, blue to pins 15, 11, 7 (with their grounds); sync from
  HSYNC to pin 20 (composite video in) through about 470 Ω; pin 16 (RGB
  switching) needs 1-3 V (for example +5 V through about 100 Ω, as most SCART
  RGB cables do); and pin 8 for the TV's AV mode if it needs it.

If the picture won't show after switching, switch back from the menu on the
HDMI picture, or delete `rgb15=1` from `\nes\nesnext.cfg`.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| No picture at 720p, or a black screen after choosing 720p | Some screens do not take the change well: set 720p, then restart the core. If it never works, stay on 480p |
| A screen shows nothing with HDMI audio on | Turn **HDMI audio** off (plain DVI) |
| A Disk System game won't load | Put the FDS BIOS in `\nes\disksys.rom` |
| The pad's buttons do nothing | Check **Mega Drive pads** is on, and **Player 1** is the port you are using |
| "Not a game I can run" | The file isn't an iNES / NES 2.0, FDS or NSF file, or its mapper isn't in the core |
| Settings are forgotten | The card must be FAT32 with room on it; the core keeps them in `\nes\nesnext.cfg` |

When reporting a problem, please give your screen's make, the video mode
(480p or 720p), and the game.

## Building from source

You only need this to change the core. It needs a Windows PC with AMD Vivado
(the free edition covers the Next's XC7A35T).

Double-click `build_all_<version>.bat`. It finds Vivado, builds the core,
copies it to any Next SD card it sees, and makes a `release` folder with the
files laid out as they go on the card, plus a zip. Or, in the Vivado Tcl
Shell:

```
cd C:/nesnext/vivado
source build.tcl
```

The menu firmware comes ready-built (`fw/fw.hex`); `make` in `fw/`
(clang/LLVM) rebuilds it, and the build uses `fw/build/fw.hex` when it is
newer. `sim/build.sh` runs a Verilator simulation of the whole core (SD card,
SRAM, VGA and HDMI decoded and checked) with a small test game from
`sim/make_testrom.py`; `CFG="hdmi720=1" sim/build.sh 400` tries a setting.

## How it works

**Specifications**

| | |
| --- | --- |
| FPGA | Xilinx Artix-7 XC7A35T |
| Console logic | MiST's NES core: 2A03 (T65 CPU and APU), 2C02 PPU, the mappers and expansion sound |
| Memory | Game ROM and RAM, the Disk System's RAM and battery RAM in the Next's 4 MB SRAM |
| Master clock | 21.4615 MHz (a real NTSC NES: 21.4773 MHz) |
| Video out | 720 x 480 at 27.000 MHz or 1280 x 720 at 74.25 MHz, HDMI with 48 kHz audio; 15 kHz RGB on VGA |
| Menu processor | PicoRV32 (RISC-V) with FatFs, 64 KB of RAM |

**Source layout**

- `rtl/`: the MiST NES core, with small changes for Vivado and Verilator, each
  marked `NEXTNES`.
- `next/nesnext_core.v`: the console, the menu processor, the game loader,
  the SRAM controller, the pads and the sound.
- `next/clocks_nes.v`: the clocks. A NES line (1364 master clocks) is exactly
  two 858-clock 480p lines or three 1573-clock 720p lines, so the output stays
  in step with the console without adjustment.
- `next/video_nes.v`: the line buffer and scaler (each line shown twice at
  480p, three times at 720p, or once at 15 kHz), the palettes, the menu
  overlay and the HDMI output.
- `next/host_soc.v`: the menu processor's hardware: SD card, keyboards,
  joysticks.
- `fw/`: the menu firmware.

## Licence

GPL v3 (see `LICENSE`), as fpganes. T65 (Daniel Wallner) and VM2413 (Mitsutaka
Okazaki) keep their own licences in their files. The Next side (`next/`,
`fw/`) is GPL v2 or later.
