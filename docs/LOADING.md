# Launching: system ROMs, cartridges, BASIC

Design for review (2026-11-29). It extends the platform's load contract
(../tangLoader docs/CORE_PROTOCOL.md, "Loading a file") with system ROMs,
which no core has needed before. Everything marked **Platform** is a change
made in ../tangLoader after review, not here.

Scope (2026-11-29, README): CoCo 2 only, cartridges only.

## Files

- **Cartridges:** `.ccc` and `.rom`, the Program Pak's ROM as raw bytes with
  no header. Stored with the core: `fs2core.py --types ccc,rom --db
  "Tandy - TRS-80 Color Computer"`.
  - ROM info: libretro has no CoCo databases, so for that name the web
    page uses MAME's CC0 cartridge list and a community box-art set
    (tangLoader docs/ROMINFO.md). Set on the board's core 3, 2026-12-01.
- **System ROMs**, in `ROMS/COCO2/SYSTEM/`. The folder is hidden from game
  browsing on the TV and on the web page (**Platform**, below), so its
  files never show as cartridges.

| file | size | what | CPU address | stream address |
|---|---|---|---|---|
| BAS13.ROM | 8192 | Color BASIC 1.3 | $A000-$BFFF | 0x200000 |
| EXTBAS11.ROM | 8192 | Extended BASIC 1.1 | $8000-$9FFF | 0x210000 |

- Required filenames (2026-12-01: BAS13.ROM, Color BASIC 1.3, and
  EXTBAS11.ROM). Only the size
  is checked, so a different version (BASIC 1.3) works under these names.
- Disk BASIC (DISK11.ROM, 8192, $C000) joins the list in the second round.
  It is required only when a disk is used.

## The system-ROM descriptor (**Platform**)

The core says which ROMs it needs, the way it lists its options. Nothing
about the CoCo is coded in the S3.

- **Registers 0xF00-0xFBF:** read-only text, at most 192 bytes (the CoCo 2 list is 87, 128 with Disk BASIC). (Not
  0xB40: the Atari core uses 0xB40-0xB53 for debug. 0xF00-0xFFF is unused
  by the platform and by every core.)
  - It starts with `SR1`, then one line per ROM:
    `path=size@address`, with the size in decimal and the stream address in
    hex.
  - CoCo 2: `SR1\nROMS/COCO2/SYSTEM/BAS13.ROM=8192@200000\nROMS/COCO2/SYSTEM/EXTBAS11.ROM=8192@210000\n`
  - The path is from the root of a card volume. The S3 uses the volume the
    cartridge is on, and with no cartridge the first volume that has the
    folder. That is a fixed path, not a search for ROMs.
  - A line that breaks the format stops the launch. Unlike options, a
    system ROM can't be left out.
  - Text that doesn't start with `SR1` counts as no descriptor. If a
    core's descriptor is broken that way, the core still refuses to run
    without its ROMs (`System ROMs not loaded`, below), so this never
    leads to a machine running without them.
- **Stream region 0x200000-0x3FFFFF is reserved for system ROMs** in every
  core. That is below the save-restore region (0x400000).
  - Recorded in CORE_PROTOCOL.md's stream table.
- **No answer at 0xF00:** the core has no system ROMs (NES, Atari), and the
  launch is unchanged.
- **Cached, like option descriptors:** the S3 keeps a copy per stored core
  (`/cores/NN.sys`, with the core image's CRC), read at every launch.
  - With a copy, the files are checked **before** the FPGA is configured,
    so a missing ROM costs no core load.
  - Without one (first launch of a new core), they are checked after
    configuring, from the core's own descriptor.
  - The core's own descriptor is the authority. If the cached copy differs,
    the S3 replaces it and uses the core's.

## The launch sequence

One sequence for every way into the core.

1. **Check the files (S3).** Each system ROM exists and has exactly its
   size. If not, the launch stops with the reason, naming the file:
   `Missing ROMS/COCO2/SYSTEM/BAS13.ROM` or `BAS13.ROM: 4096 bytes, needs
   8192`. It is shown on the failed-launch screen.
2. **Configure** the FPGA with the core (as today).
3. **Hold:** CORE_CTRL bit 0 = 1.
4. **System ROMs (S3).** Each file is streamed whole to its stream
   address.
5. **Media length** at 0xB04-0xB07 (existing contract). It is always
   written, **0 for no cartridge**.
6. **Cartridge (S3),** when there is one: streamed from 0x000000 (existing
   contract).
7. **Settings** (existing): master volume, core options (Memory size,
   Artifacts, ...), per-game options.
8. **Release:** CORE_CTRL = 0, only if every step worked.
9. **Status** 20 ms later (existing). Bit 1 shows the core's message.

How each way in uses it:

| way in | steps | **Platform** change |
|---|---|---|
| open a cartridge in the browser | 1-9 | the ROM steps (1, 4) in `card_launch` |
| pick the core in the root list ("boot into BASIC") | 1-9 with no cartridge | today this only loads the core (`ops_load`, main/menu.c K_CORE). For a core with a system-ROM descriptor it becomes a launch with no file |
| web page / API core load (`/api/cores/N/load`) | the same as the root list | the same rule |
| Reset game (in-game menu) | 3-9 with the same cartridge or none (the core stays loaded) | ROM steps included: SDRAM and BSRAM keep their contents, but the core's checks start over at hold |

## What the core does

- **Hold rises:**
  - The CPU, PIAs and SAM registers are held in reset with their clock
    running (docs/VIDEO.md). The video timing is not touched.
  - The media length's "written" flag is cleared, as are the per-ROM
    "loaded" flags and the status bits.
  - **All 64 KB of RAM is cleared to zero** through the SDRAM. A launch is
    a power-on, so BASIC must see a cold start. On the real machine the
    RAM came up random and BASIC's check of its reset flag ($0071)
    decided. Leaving the last session's RAM would make BASIC warm-start.
    - Using the C slot of every window (docs/MEMORY_BUDGET.md), 16,384 word writes take 9.2 ms, well
      inside the launch.
    - **Release is held off inside the core until the clear is done.**
      **Verify** in simulation, including a release that comes before the
      clear ends.
- **Stream bytes:**
  - 0x200000 + n and 0x210000 + n go to the BASIC ROMs. A ROM counts as
    loaded once all its bytes have arrived (byte size - 1 written).
  - 0x000000 + n, below the media length, goes to the cartridge. Beyond
    the length is padding.
  - Bit 23 is the in-game menu's text (platform).
- **Release:** decided once, from what arrived:

| condition | status | message (0xB20) |
|---|---|---|
| a system ROM not (fully) loaded, e.g. an older S3 firmware that does not stream them | bit 1 | `System ROMs not loaded` |
| no media length written (a lost write; length 0 is a valid "none") | bit 1 | `No file length given` |
| cartridge over 16 KB | bit 1 | `Cartridge over 16 KB` |
| otherwise | bit 0 | |

- **Cartridges,** with every byte defined (no unloaded memory):
  - Accepted lengths are 1 to 16384 bytes. Let P be the smallest of 2, 4,
    8 or 16 KB that is at least the length.
  - A read at window offset o (from $C000) returns the image byte at
    o mod P if (o mod P) < length, and **$FF** otherwise, the value of an
    empty EPROM location.
    - The $FF comes from comparing against the length. It is never read
      from cartridge BSRAM beyond the image, so nothing depends on what the
      BSRAM held before.
  - So a 2, 4 or 8 KB image repeats through the 16 KB window, as on a
    Program Pak whose upper address lines aren't decoded. An odd size (a
    3 KB image) reads its 3 KB and then $FF up to 4 KB, repeating.
  - The window ends at $FEFF; $FF00-$FFFF is I/O and vectors.
  - **Verify** in simulation over every offset for lengths 1, 2048, 3072,
    8192, 12288 and 16384. Check the mirroring against MAME's cartridge
    slot (BSD-3).
  - The cartridge drives the CART line the way an autostart Program Pak
    does (tied to the Q clock), so BASIC starts it at power-on.
  - With no cartridge, CART is idle, $C000-$FEFF read as an empty slot,
    and the machine starts BASIC.
- **Memory size** (core option `Memory=64K,32K,16K`, default 64K,
  2026-11-29): applied at release.
  - How a CoCo 2 with less RAM looks to the program (RAM aliasing, what
    BASIC reads to size memory) is taken from the service manual and
    MAME's 6883sam.
  - **Verify** that BASIC reports the matching free memory for each size.

## Platform changes, in one list (../tangLoader, after review)

1. **CORE_PROTOCOL.md:** the system-ROM descriptor (0xF00-0xFBF), the
   reserved stream region 0x200000-0x3FFFFF, "length 0 = no media", and
   the launch steps above.
2. **main/cardfs.c `card_launch`:** steps 1 and 4, and a launch with no
   file.
3. **Main/menu.c root list and the web API core load:** a core with a
   descriptor is launched, not just loaded. The in-game menu then has Reset
   game and Exit as usual.
4. **Descriptor cache** `/cores/NN.sys`, next to the options cache.
5. **The system-ROM folders named in a core's descriptor are hidden**
   from game browsing, on the TV and on the web page's ROM library
   (decided, 2026-11-29).
6. **Failed-launch screen:** shows the named-file reasons from step 1.

## Not in this design

- **Keyboard (needed in v1).** BASIC is useless without one. That is the
  platform's raw keyboard report (CORE_PROTOCOL.md section 2), with its own
  design, plus the keyboard and joystick design decisions.
- **Disks** (second round): a sector service from the S3 and one WD1793.
- **Tapes, save states:** later.

## Built: the core's side (2026-12-01)

This is everything the core does. The platform side is in ../tangLoader
(main/sysrom.c, card_launch, the menu and web paths; CORE_PROTOCOL.md
"System ROMs"), built but not yet tried on the board.

- **src/coco_load.v:**
  - the media length, the system-ROM descriptor and the three messages;
  - the ROM-loaded flags and the BSRAM for the ROMs and the cartridge;
  - the cartridge read rule;
  - the release decision;
  - the RAM clear's start at hold's rise.

  It was inline in experiments/timing before, with one message.
  - **Messages:** a failed release now names its reason with the table's
    message. When more than one applies, the first row wins.
  - **Vectors:** $FFE0-$FFFF read Color BASIC's last 32 bytes
    ($BFE0-$BFFF), as the SAM's S = 2 with A0-A12 gives. The inline
    version folded them onto $BFF0-$BFFF. The 6809 only fetches vectors
    from $FFF2-$FFFF, so no software change shows. The fix keeps the
    address map exact.
- **The RAM clear:**
  - **Where:** in coco_sam, through the CA and CB slots, one 32-bit word
    each, all four bytes zero.
  - **How long:** 16,384 words, the whole 64 KB, whatever the Memory
    option. That's 8,192 machine cycles, measured at 9.16 ms.
  - **Holding the CPU:** coco_cpu_sam keeps the CPU in reset from
    `clr_start` until the clear ends, then RESET_E E cycles more. So an
    early release waits.
  - **The last write:** the clear stays active for 16 clocks after the
    last write is queued. That covers the request's clock and the
    controller's 8 busy clocks, so the write is finished before the CPU can
    start (Codex review, 2026-12-01: dropping it at the queueing lost the
    word if the SDRAM reset in that gap).
  - **SDRAM reset:** if the SDRAM goes unready at any point while clearing,
    those 16 clocks included, the clear starts over.
  - **Unchanged:** video and refresh keep their slots.
- **sim/load** (`zsh sim/load/run.sh`), 17 launches:
  - every offset of $C000-$FEFF for lengths 16384, 12288, 8192, 4096,
    3072, 2048 and 1. They run longest first, so the BSRAM still holds an
    older image past each new length, and padding is streamed after each
    image;
  - no cartridge;
  - both ROMs and the vectors;
  - each message alone, and their priority;
  - a length written outside hold is ignored;
  - one clear per hold;
  - the descriptor text.

  Mutants: 9 of 10 caught. The survivor is padding written into the
  BSRAM. It's harmless: the $FF past the length comes from the length
  compare, so padding is never read.
- **sim/ramclear** (`zsh sim/ramclear/run.sh`): the real CPU and SAM,
  tl_sdram and the SDRAM model. The model starts with random contents, and
  a program keeps writing $5A to RAM. Five clears:
  1. released after the clear ends;
  2. Memory 16K, released 2,000 clocks in;
  3. an SDRAM reset halfway;
  4. an SDRAM reset just before the controller accepts the last word's
     write;
  5. an SDRAM reset after it accepts the write, before the write is done.

  In 4 and 5 the last word is set nonzero in the model, as if lost. The
  clear must still be active, start over and finish.

  After each, all 16,384 words must be zero and each written by the clear,
  before the CPU runs. During each, the CPU must stay in reset, with no CPU
  RAM access and no device strobe. Across the run:
  - the largest refresh gap is 258 clocks;
  - video keeps fetching;
  - there are no missed accesses and no SDRAM model errors.

  Mutants: 8 of 9 caught. Among those caught:
  - the old drop at queueing;
  - a 2-clock tail;
  - no restart during the tail.

  The survivor is the extra CPU-slot gate during the clear, a safety
  margin: the clear takes the slots first and the CPU is in reset.

Still to verify, on the board or with BASIC in simulation:
- BASIC cold-starts after every launch;
- the free memory shown at each Memory size.
