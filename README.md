# Boogie Wings for Game Bub (rev 4)

FPGA arcade core for **Boogie Wings / The Great Ragtime Show** (Data East, 1992), ported from the MiSTer FPGA core by **rmonic79** to the **Game Bub rev 4** handheld (AMD/Xilinx Artix-7 XC7A100T).

## Features

- Full Data East DECO16IC dual-playfield video pipeline (BG1 5bpp, FG0/FG1, dual sprite engines, and text layer)
- Full audio subsystem: HuC6280 sound CPU + YM2151 FM synthesis + dual OKI M6295 ADPCM channels
- On-the-fly DE102 / DECO56 ROM decryption during load
- Display & OSD options: Aspect / Fullscreen scaling, CRT scanlines (Off / 25% / 50% / 75%), and in-menu Soft Reset

## Architecture Notes (XC7A100T Adaptation)

Fitting a dual-DECO16IC arcade board into the XC7A100T required several memory and bus adaptations:

- **External SRAM Offload (`rtl/sram_rom_ctrl.sv`)**: Moved the 128 KB `tiles1` text ROM and 64 KB HuC6280 audio ROM out of BRAM into onboard external SRAM, with `WAIT_N` handshaking to keep HuC6280 high-speed fetches synchronized.
- **DDRAM-to-SDRAM Bridge (`rtl/ddr_to_sdram_bridge.sv`)**: Remapped MiSTer DDR3 sprite and OKI ADPCM traffic onto Game Bub's SDRAM banks alongside a race-free 3-state per-bank arbiter (`rtl/boogiewings_gamebub_top.sv`) to eliminate bank contention artifacts.

## Installation

1. Download the latest `yank.BoogieWings_rev4.zip` from the **Releases** page.
2. Extract the `yank.BoogieWings` folder into the cores directory on your Game Bub SD card.
3. Prepare the game ROM (`boogwing.rom`) using the converter tool below and copy it to your SD card.

> **Note:** No copyrighted ROM files are included in this repository or in releases.

## ROM Preparation

This core requires the MAME **Euro v1.5** ROM set: **`boogwing.zip`** (*Boogie Wings (Euro v1.5, 92.12.07)*).

### Windows (Zero Dependencies)

Use [`tools/convert_boogwing_rom.bat`](tools/convert_boogwing_rom.bat) (uses built-in Windows PowerShell/.NET, no Python required):

- Place `boogwing.zip` in the same folder as `convert_boogwing_rom.bat` and double-click the `.bat` file, **or**
- Drag and drop `boogwing.zip` directly onto `convert_boogwing_rom.bat`.

The tool outputs and verifies **`boogwing.rom`**:
- **Exact Size**: `19,070,976` bytes (`0x1230000`)
- **MD5**: `91f719af7a1c990ff250abf25da3e12d`

### Linux / WSL (Python)

```bash
python3 tools/pack_bw_rom.py /path/to/boogwing.zip
```

## Controls

| Game Bub Button | Arcade Function |
| :--- | :--- |
| **D-Pad** | 8-Way Movement |
| **A** | Shot |
| **B** | Bomb / Hook |
| **Start** | 1P Start |
| **Select** | Insert Coin |

## OSD Settings

- **Screen**: `Aspect (Default)` / `Fullscreen`
- **CRT Scanlines**: `Off` / `25%` / `50%` / `75%`
- **Reset**: Triggers a clean soft reset back to boot

## Repository Structure

```text
.
├── chisel/                 # Game Bub Chisel core wrapper (BoogieWingsCore.scala)
├── rtl/                    # Game Bub top-level, SRAM controller, DDRAM-to-SDRAM bridge
│   └── boogwings_src/      # Adapted upstream MiSTer Boogie Wings RTL
├── metadata/               # Game Bub manifests (core.json, files.json, settings.json)
├── tools/                  # ROM converters (convert_boogwing_rom.bat, pack_bw_rom.py)
├── releases/               # Reference MRA layout file
├── framework/              # Game Bub hardware framework
└── build_bitstream.sh      # Mill + Vivado build script
```

## Building from Source

Requires Mill, Scala/Chisel toolchain, and Xilinx Vivado (tested on Ubuntu / WSL2 targeting `XC7A100T`):

```bash
./build_bitstream.sh
```

The compiled bitstream is written to `build/BoogieWingsCore-gamebub_rev4/BoogieWingsCore-gamebub_rev4.bit`.

## Credits & Acknowledgements

- **rmonic79 (Umberto Parisi)** — Original MiSTer FPGA Boogie Wings core
- **JOTEGO** — `jt51` (YM2151), `jt6295` (OKI M6295), and `jtframe_sdram64` modules
- **MiSTer FPGA Community** — HuC6280 CPU and supporting arcade framework components
- **Game Bub** — Hardware platform and core framework
- **yank** — Game Bub rev 4 port, memory architecture adaptation, and ROM tooling
