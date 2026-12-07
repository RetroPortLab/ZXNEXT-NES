# NEXTNES Lite: the NES / Famicom for the ZX Spectrum Next KS2

NEXTNES Lite turns a ZX Spectrum Next KS2 (board Issue 4) into an NES /
Famicom. It is the KS2 version of NEXTNES, made to fit the KS2's smaller
FPGA. It runs as a core of its own, started from the Next's "Select Core"
screen, with its own on-screen menu for choosing games and settings.

![NEXTNES](assets/core_nes.png)

## What's new

**0.6:** **HDMI video** on the Video page: 480p 60 Hz, or 576p 50 Hz for
screens that show 60 Hz badly (60 Hz games then leave out 1 frame in 6). The
paused game now stays on the screen behind the menu.

**0.5:** PAL and Dendy games go out as 720 x 576 at 50 Hz, the Next's own
HDMI mode, for screens that show 480p at 60 Hz badly (grey or wrong colours).

**0.4:** 15 kHz RGB on the VGA port, for an RGB monitor or a SCART TV.

**0.3:** the first version for the KS2 (0.1 and 0.2 did not fit its FPGA).

## What it does

- `.nes` cartridges (iNES and NES 2.0) with the common mappers: NROM, MMC1,
  UxROM, CNROM, AxROM, MMC2, MMC3, MMC4, MMC5, the Konami VRC chips, Namco 163,
  Sunsoft FME-7, Tengen RAMBO-1, Camerica and more (80 mapper numbers).
  Games up to 1 MB of program and 512 KB of graphics, which covers nearly
  every game.
- The extra sound chips of VRC6, Namco 163 and Sunsoft 5B games.
- Battery saves, kept as `\nes\saves\<game>.sav` and written by themselves a
  few seconds after the game saves.
- NTSC, PAL or Dendy timing.
- HDMI at 720 x 480, 60 Hz for NTSC games, or 720 x 576, 50 Hz for PAL and
  Dendy, or 720 x 576, 50 Hz for everything (picture only; the sound comes
  from the Next's audio jack), and VGA at the same time, or 15 kHz RGB on the VGA port for an RGB
  monitor or a SCART TV.
- 15 palettes or your own `.pal` file, scanlines, aspect ratio 4:3, 8:7 or
  1:1, and the overscan cropped as you like.
- Two joystick ports: Atari-style sticks or Mega Drive 3- and 6-button pads.
  The Next's keyboard, or a PS/2 keyboard, as pad 1. Every NES button can be
  remapped, with turbo A and B.
- Game Genie codes, and the last game starting by itself at power-on.

Not in the KS2 version (they don't fit its FPGA): Famicom Disk System games,
NSF music, the VRC7 and MMC5 sound chips (those games play, without their
extra music channels), the unlicensed and multicart mappers and a few
Japan-only ones (Bandai FCG, Jaleco SS88006, Irem G-101 and H3001,
Sunsoft-3 and -4), more than 4 Game Genie codes, 720p, HDMI
sound and soft pixel edges. The KS3 version, NEXTNES, has them all.

## What you need

- A ZX Spectrum Next KS2 (board Issue 4).
- An SD card with the Next's system on it, as you already use.
- An HDMI or VGA screen.
- A Mega Drive pad or a joystick; the keyboard also works.
- Your own game files. None are included.

## Installing

1. Unzip the release zip.
2. Copy the zip's `machines\nes` folder to `\machines\nes` on the Next's SD
   card. It holds `core2.bit`, `core.cfg` and `core.nxi`.
3. Copy the zip's `nes` folder to the root of the card, as `\nes`.
4. Put your `.nes` games in `\nes`. Subfolders are fine.
5. Put the card back in the Next, open its **Select Core** screen and choose
   **NES / Famicom Lite**. The first time, the Next writes the core to its
   flash, which takes a little while.

| Path | What it is |
| --- | --- |
| `\machines\nes\core2.bit`, `core.cfg`, `core.nxi` | The core, its name and its picture for the cores screen |
| `\nes\` | Your games (`.nes`), in subfolders if you like |
| `\nes\nesnext.cfg` | Settings, written by the core |
| `\nes\palette.pal` | A custom palette, if you want one |
| `\nes\cheats\<game>.txt` | Game Genie codes for a game |
| `\nes\saves\<game>.sav` | Battery saves, written by the core |

**Updating:** copy the new `core2.bit`, `core.cfg` and `core.nxi` over the old
ones and start the core again from the Select Core screen. Your settings,
games and saves are untouched.

## Using it

1. Start **NES / Famicom Lite** from the Select Core screen. The first time
   the menu opens; after that your last game starts by itself.
2. Choose **Game**, move to a game and press Enter or fire. It starts
   straight away.
3. To get back to the menu at any time, press the Next's **Drive** button,
   **Extend + Enter**, **F12** on a PS/2 keyboard, or **Start + Z** on a
   6-button Mega Drive pad. The same again closes it.
4. To play another game, open the menu and choose **Game** again. To restart
   the current one, choose **Reset** (or press the Next's **NMI** button).
5. To go back to the Spectrum, switch the Next off and on or reset it.

In the game list: up and down move a line, left and right move a page, and a
letter key jumps to the first game starting with that letter. Long names
scroll on the selected line. A game that needs something the KS2 version
hasn't got says so at the bottom of the menu ("Mapper 15: not on the KS2",
"Too big for the KS2").

## The menu

Move with the cursor keys or a joystick; Enter or fire 1 chooses, fire 2 goes
back.

| Item | What it does |
| --- | --- |
| Game | Opens the game list |
| Save game now | Writes the battery save to the card now |
| Reset | Restarts the current game |
| Cold reset (reload) | Loads the game again from the card, as if switched off and on |
| Invert mirroring | For the odd badly made `.nes` file whose scrolling is wrong; reloads the game |
| Game Genie | The game's codes on or off |
| Pause in menu | Holds the game still while the menu is open; the game stays on the screen behind it |
| Controls, Video, Sound | Open those pages (below) |
| Exit menu | Back to the game |

The **Controls** page:

| Item | What it does |
| --- | --- |
| Mega Drive pads | On to read 3- and 6-button pads (the default); off for plain joysticks |
| Player 1 | Which joystick port is player 1 |
| NES A, NES B, NES Select, NES Start | The pad button each NES button uses: Enter, then press the pad button |
| Turbo A, Turbo B | A pad button that presses A or B 15 times a second while held, or off (default Y and Z) |
| Default buttons | Puts the usual layout back |
| Keyboard | The keys for A, B, Select and Start |

The **Video** page:

| Item | What it does |
| --- | --- |
| System | NTSC (720 x 480, 60 Hz), or PAL or Dendy (720 x 576, 50 Hz) |
| Palette | 15 built in, or Custom: your own `\nes\palette.pal` |
| Scanlines | Off, 25 %, 50 % or 75 % |
| Overscan | Shown, or black at the top and bottom, the left edge, both, all four edges, or more |
| HDMI video | 480p 60 Hz (NTSC games at 720 x 480, 60 Hz), or 576p 50 Hz: every game at 720 x 576, 50 Hz, for screens that show 60 Hz badly; 60 Hz games then leave out 1 frame in 6, so fast scrolling can judder a little. PAL and Dendy games are at 576p either way |
| Aspect ratio | 4:3, 8:7 pixels (the NES's own shape) or 1:1 square pixels |
| VGA output | 480p, or 15 kHz RGB (see below) |
| 15 kHz sync | Composite on the HSYNC pin, or separate H and V syncs |

The **Sound** page:

| Item | What it does |
| --- | --- |
| Square 1, Square 2, Triangle, Noise, DMC | Each of the NES's sound channels on or off |
| Cartridge sound | The VRC6, Namco 163 and Sunsoft 5B sound: off, 50, 75, 100, 125 or 150 % |
| Stereo spread | Off (mono), light or wide |
| Filter | Off, NES or Famicom output filtering |
| Jack volume | 0 to 100 % in 8 steps |
| Jack output | The Next's audio jack on or off |

## 15 kHz RGB

**Video → VGA output: 15 kHz RGB.** The VGA port then gives the NES's own
picture: 256 x 240, 15.7 kHz lines, 60 Hz (50 Hz for PAL and Dendy), with no
line doubling, as an RGB monitor or a SCART TV wants it. The menu appears on
that picture; HDMI keeps showing the game at 480p without it.

- Sync is composite (negative) on the VGA **HSYNC** pin (13); VSYNC (14) is
  held high. **15 kHz sync** can make them separate instead.
- For SCART: red, green, blue to pins 15, 11, 7 (with their grounds); sync from
  HSYNC to pin 20 (composite video in) through about 470 Ω; pin 16 (RGB
  switching) needs 1-3 V (for example +5 V through about 100 Ω, as most SCART
  RGB cables do); and pin 8 for the TV's AV mode if it needs it.
- The KS2's VGA port has 3 bits per colour, so the NES's colours come out a
  little banded on it.

If the picture won't show after switching, switch back from the menu on the
HDMI picture, or delete `rgb15=1` from `\nes\nesnext.cfg`.

## Game Genie

Put the codes for a game in `\nes\cheats\<game>.txt`, named like the game
(`Super Mario Bros.nes` -> `\nes\cheats\Super Mario Bros.txt`): one 6- or
8-letter code a line, `#` for a comment line. Up to 4 are used.

## Controls

| NES | Mega Drive pad | 2-button joystick | Keyboard |
| --- | --- | --- | --- |
| D-pad | D-pad | stick | Cursor keys |
| A | B | fire 1 | X or K |
| B | C | fire 2 | Z or J |
| Select | A | (keyboard) | Space, Shift or Tab |
| Start | Start | (keyboard) | Enter |

## Credits

- Ported to the ZX Spectrum Next by Tyke (Retro Port Lab).
- The NES core: fpganes by Ludvig Strigeus, with the MiST NES core and
  NES_MiSTer teams' work. T65 CPU by Daniel Wallner.
- Palettes from the MiST NES core.
- The cores-screen picture: a photo of an NES supplied by Tyke, the same as NEXTNES's.

Licence: GPL v3.
