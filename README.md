# tangLoader CoCo 2

The TRS-80 Color Computer 2 core for the tangLoader platform (Tang Nano 20K +
ESP32-S3), core id 0x04. The platform (shell, USB input, in-game menu, sound,
core options, the S3 firmware) lives in ../tangLoader; how a core joins it is
../tangLoader/docs/CORE_PROTOCOL.md. This repo holds only the machine and its
wrapper.

Status: **v1.0** (2026-12-01), the v1 scope below, verified on hardware:

- Extended Color BASIC boots with no cartridge; `.ccc` cartridges
  autostart (Dungeons of Daggorath, Downland); Reset.
- Picture: 8:7, 4:3 and Stretch, smooth or sharp; artifact colors Red,
  Blue or Off; the Colors option, Vivid (measured from XRoar) or MAME.
- Sound: `PLAY`, the 6-bit DAC and the 1-bit sound.
- Keyboard: Symbol and Position mappings. Joysticks: analog sticks
  (JOYSTK), D-pad and buttons, with per-core pad layouts on the platform.
- RAM: 64K, 32K or 16K (core option).
- The menu's ROM library: game names, details and box art for CoCo carts
  (MAME's cartridge list; ../tangLoader docs/ROMINFO.md).

Not in v1: disks (the first addition in round two), tapes, Dragon
machines, PAL.

- upstream/: the clearly licensed parts. The 6809 (Greg Miller's original),
  the PIA (Thomas Skibo's original), and the WD1793 and cassette save from
  CoCo2_MiSTer. upstream/PROVENANCE.md has each file's source commit and
  license, and the parts we write ourselves: video chip, SAM, machine
  wiring, disk-cartridge logic, cassette playback, DAC and character ROM.

- src/cpu/mc6809i_en.v: the 6809 run from enables on one clock, our
  change to Miller's original (upstream/PROVENANCE.md). sim/cpu_equiv
  checks it against the original, bus cycle by bus cycle
  (`zsh sim/cpu_equiv/run.sh [cycles] [seeds...]`).
- src/sam/coco_sam.v: the SAM's cycle timing, decode and RAM access
  schedule (docs/SAM_TIMING.md). sim/sam_sched tests it against a model
  of the SDRAM port (`zsh sim/sam_sched/run.sh [machine cycles] [seeds...]`),
  and with `REAL_SDRAM=1` against ../tangLoader's tl_sdram in its
  single-access mode and its SDRAM model.
- src/coco_cpu_sam.v: the 6809 on the SAM, with the reset sequence and
  the CPU's data input. sim/cpu_sam runs a test program on it (with
  tl_sdram) against the original 6809 on a plain memory model, bus cycle
  by bus cycle (`zsh sim/cpu_sam/run.sh [bus cycles] [seeds...]`).

Design for review (2026-11-29):

- docs/VIDEO.md: the fixed timing, the Atari's display mode, video
  that never stops, and the picture as a ring of lines (no frame buffers,
  about 2 ms latency).
- docs/MEMORY_BUDGET.md: RAM in SDRAM on a fixed access schedule, ROMs and
  cartridge in BSRAM, the estimated budget and the skeleton build that
  measures it.
- experiments/budget: the skeleton build behind MEMORY_BUDGET.md's
  measured figures (`zsh experiments/budget/run.sh`).
- src/video/coco_vtiming.v and src/sam/coco_vcounter.v: the video chip's
  timing (DA0, HS, FS) and the SAM's video address counter, wired into
  coco_cpu_sam. sim/vcounter checks them with coco_sam fetching through
  tl_sdram, with an independent timing checker counting master edges
  (`zsh sim/vcounter/run.sh [frames] [seeds...]`; docs/SAM_TIMING.md,
  "Video address counter and the video chip's timing").
- src/video/coco_vdg.v: the renderer (the video chip's picture side) into
  the ring, with tables from tools/video/gen_tables.py (palette and
  artifacts ported from MAME, BSD-3; our own font). sim/renderer checks
  every window dot against a model, and sim/ringphase the ring phase
  (docs/VIDEO.md, "The renderer").
- src/video/coco_scaler.v and src/video/coco_dviout.v: the ring onto the
  screen at 8:7, 4:3 or Stretch, and the menu window and DVI timing on one
  latency contract. sim/scaler and sim/dviout check every pixel
  (`zsh sim/scaler/run.sh`, `zsh sim/dviout/run.sh`; docs/VIDEO.md, "Built:
  the scaler and the output stage").
- src/coco_kbd.v: the keyboard matrix on PIA0, from the platform's raw USB
  keyboard report, with Symbol and Position mappings (core option).
  sim/keyboard checks every key code in both modes
  (`zsh sim/keyboard/run.sh`; docs/KEYBOARD.md). src/pia/pia6520_ddr.v is
  Skibo's PIA with its DDRs and CA2/CB2 output enables brought out.
- src/coco_joy.v and src/coco_sound.v: the joysticks (the pads' analog
  sticks, or the D-pad snapped to 0, 32 and 63; the comparator on PA7) and sound (the DAC through the selector,
  the 1-bit sound, a box filter and a DC blocker). sim/joystick and
  sim/sound check them (`zsh sim/joystick/run.sh`, `zsh sim/sound/run.sh`;
  docs/SOUND_JOYSTICK.md).
- src/coco_load.v: the core's side of a launch: the media length, system
  ROMs and cartridge from the stream, the release decision and its
  messages, the descriptor, and the start of the RAM clear (in coco_sam).
  sim/load and sim/ramclear check them (`zsh sim/load/run.sh`,
  `zsh sim/ramclear/run.sh`; docs/LOADING.md, "Built").
- **The core:** src/coco2_top.v, built by `zsh build.sh` into
  build/impl/pnr/coco2.fs, which fails on any timing violation. It
  replaced experiments/timing (2026-12-01), which ran the same build for
  timing analysis only.
- experiments/timing (history): the budget build with the real CPU, SAM, SDRAM port,
  ROMs and PIAs, and the machine's timing constraints
  (`zsh experiments/timing/run.sh`; docs/SAM_TIMING.md, "Timing").
- docs/SAM_TIMING.md: the SAM's cycle timing from the MC6883 datasheet,
  and the access schedule re-derived on it (three v1 assumptions where the datasheet is silent).
- docs/LOADING.md: system ROMs, the launch sequence (cartridge, BASIC,
  Reset game), what the core checks, and the platform changes.

Decided (2026-11-29): CoCo2_MiSTer is the design reference. Only
clearly licensed code is used; for everything else we write our own.

Scope for v1 (2026-11-29):

- CoCo 2 only, NTSC. No Dragon 32/64 (there are no ROMs to test them).
- Cartridges only (`.ccc`, `.rom`). Disks are the first addition in the
  second round. Tapes come later.
- Picking the core in the menu with no file boots into BASIC, as the real
  machine did. Opening a cartridge is a power-on with that cartridge
  inserted, so Program Paks autostart.
- System ROMs live in `roms/coco2/SYSTEM/`, with fixed names, so the
  browser never lists them as cartridges: `bas13.rom` (Color BASIC 1.3,
  8 KB) and `extbas11.rom` (Extended BASIC 1.1, 8 KB). If one is missing
  or the wrong size, the launch stops with a message naming the file. These
  filenames are required (2026-12-01).
- RAM: 64 KB by default, with an in-game option for 64K, 32K or 16K.

License: GPL-3.0.
