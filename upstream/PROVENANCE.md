# Upstream files and where they come from

## Rule (2026-11-29)

We use only code whose license is clearly stated, either by its author or
by a copyleft license that binds every change. Where that isn't so, we
write our own. We don't ask authors for permission.

Edits to a GPL file are GPL, because the license requires it of anyone who
distributes them. Edits to a BSD file are only as clear as their author
made them. So for BSD files we take the author's own original and make our
changes here.

The design reference is CoCo2_MiSTer,
https://github.com/MiSTer-devel/CoCo2_MiSTer, commit
`976a83bb4ff5329a96a31a8d47a277bcd9851c4c` (2025-03-13). That repository
has no LICENSE file.

## Copied unchanged

| here | source | license |
|---|---|---|
| mc6809/mc6809i.v | Greg Miller, https://github.com/cavnex/mc6809 commit `17e94a6ef163be8b79a9b15b2e814847b6062f0f` (2020-11-26) | BSD: mc6809/LICENSE.md, from the same commit, offers a standard BSD license and a binary-only one. This repository takes the **standard BSD** license. The file's header has the copyright line only |
| pia6520/pia6520.v | Thomas Skibo, https://github.com/skibo/Pet2001_Arty commit `cc16183234317d3cefa41278e0acefa57314d3e8` (2023-10-11), `Pet2001_Arty.srcs/source_1/pet2001hw/pia6520.v` | BSD 3-clause, in the header |
| coco2mister/wd1793.sv | CoCo2_MiSTer `rtl/wd1793.sv`: Viacheslav Slavinsky and Sorgelig, with later edits by Alan Steremberg, theflynn49 and shodge12 | GPL-2.0-or-later, in the header |
| coco2mister/Cassette_Write.sv | CoCo2_MiSTer `rtl/Cassette_Write.sv`, added in one commit by shodge12 (2af231a) | BSD 3-clause style (source and synthesized forms), Gary Becker, in the header |

| mame/NOTICE.md (data, ported) | MAME commit `6a8836165eec6a16f29fcb7e78b88a91a881654d`, src/devices/video/mc6847.cpp and mc6847.h: the MC6847 palette, the NTSC artifact tables and the mixing formula, ported into tools/video/gen_tables.py (2026-11-30) | BSD-3-Clause, Nathan Woods, in the file headers; notice and license text in mame/NOTICE.md |

The repository is GPL-3.0 (../LICENSE), which all of these allow.

Distributing a bitstream means:
- Each BSD file's full notice and disclaimer go with it: mc6809, pia6520,
  Cassette_Write, and MAME's (mame/NOTICE.md) for the video tables. The last says "synthesized form" in so many words.
- GPL's corresponding source goes with it, including what is needed to
  build it.

## Not taken from CoCo2_MiSTer

| upstream file | why | here |
|---|---|---|
| rtl/mc6809i.v | Its edits to Greg Miller's file have no license: clocking on the system clock with E/Q edge detection, a reworked NMI latch, and the SEX instruction's flags (Alan Steremberg, 5430b2a and d37bf1a) | Miller's original. Our own changes as needed, listed below |
| rtl/pia6520.v | It derives from an older Skibo version, with unlicensed edits: a clock enable, a DDRB output, and different CA2/CB2 output modes (Skibo's current file: 110 = 0, otherwise 1; MiSTer: 111 = 1, otherwise 0) | Skibo's original. Our own changes, listed below. Check the CA2/CB2 modes against the MC6821 datasheet |
| rtl/fdc.sv | It has a BSD notice by Gary Becker and Stan Hodge, but most of the file's history is unlicensed edits by Alan Steremberg and theflynn49. Much of it is MiSTer's image plumbing | our own disk-cartridge logic around wd1793 |
| rtl/mc6847pace.vhd, rtl/mc6847.vhd | MC6847 video chip from PACE (Mark McDougall, https://github.com/wsoltys/pacedev, no license). hoglet67/AtomGodilVideo's Apache-2.0 `mc6847.vhd` is the same file family (same entity, generics and ports), so it is not a replacement | our own |
| rtl/mc6883.vhd, rtl/sam.v | MC6883 SAM, no license | our own |
| rtl/dragoncoco.sv | the machine wiring, no license | our own |
| rtl/cassette.v, rtl/square_gen.v | cassette playback, no license | our own |
| rtl/dac.sv | DAC, joystick comparator and sound mux; a copyright line, no terms | our own |
| roms/rom_chrrom.v, rtl/chrrom.v | character ROM data, no license | our own font, drawn for this core (tools/video/gen_tables.py, 2026-11-30); not the chip's or MAME's character table |
| rtl/keyboard.sv | license is non-commercial only. Its key-matrix table is not copied | the platform's USB keyboard |
| CoCo2.sv, sys/, the rest | MiSTer platform glue | the tangLoader platform |

## How our own parts are written

We have read the excluded files, so this is **not** a clean-room process
and makes no such claim. What we do instead:

- Write from datasheets and explicitly licensed references, recording
  each one's exact version below.
- Don't translate, port or restructure the excluded HDL.
- Behavior, register maps and timing come from the hardware's
  documentation.

This supports the provenance. It is not a legal guarantee.

References (record the revision when a part is written):
- Motorola MC6847, MC6883 (SAM), MC6809, MC6821 and WD1793 datasheets,
  and the Color Computer 2 NTSC service manual.
- MAME `src/devices/video/mc6847.cpp` and `src/devices/machine/6883sam.cpp`,
  Nathan Woods, BSD-3-Clause. Its palette, artifact tables and mixing formula
  are ported with attribution and the full license (mame/NOTICE.md). Its
  character table is not used: the font is our own (2026-11-30).

## Changes to the copied files

Each edit to a file above is listed here, file by file, with the reason.
The files in upstream/ stay as they came. An edited version lives under
src/ under a new module name.

### mc6809i.v → src/cpu/mc6809i_en.v (2026-11-30)

Our own changes; the file's header lists them too. The standard BSD
notice still applies.

1. **Module renamed** `mc6809i_en`, so both versions can be simulated side
   by side.
2. **Clocking.** The E and Q inputs are replaced by one clock (`clk`, the
   pixel clock in the core) and two one-clock enables:
   - `e_fall`: the CPU latches its state, where it used to latch on
     negedge E;
   - `q_fall`: interrupts, /HALT and /DMABREQ are sampled, where they used
     to be sampled on negedge Q.

   The CPU then runs from the SAM's master-edge enables with no clock of
   its own (docs/VIDEO.md, "Clocks"; docs/SAM_TIMING.md).
3. **The NMI latch** used to be clocked by its own signals, on negedge
   NMISample2 or posedge NMIClear. Both change only at E's fall, so it now
   runs on `clk` one clock after `e_fall`, acting on the same edges with
   the same values.
4. **Power-up values.** NMILatched and the interrupt and bus-request samples
   start inactive (1).
   - The original leaves them uninitialized. On the FPGA that means 0,
     which reads as an NMI pending before S is loaded, and the NMI mask
     doesn't gate it.
   - In simulation they start as x, which the original's comparisons treat
     as inactive. So the change doesn't alter simulated behavior.
5. **Reset clears the NMI latch** (2026-11-30). The original's latch acts
   only on its own edges, so an NMI latched just before a reset survived
   it. The CPU then took that NMI right after the reset vector, before S
   was loaded, though the 6809 must not recognize NMI until the first load
   of S. NMILatched is now set inactive while `rnRESET` is low, on the same
   one-clock-after-`e_fall` path. `rnRESET`'s declaration moved up so the
   latch can read it.
   - Found by sim/cpu_sam (seed 1, 64K) after the video counter changed
     the test's random stream: the machine left a reset with an NMI
     latched, and its golden didn't.
   - The original has the same flaw, so both goldens (sim/cpu_equiv's
     original CPU and sim/cpu_sam's) get the same rule from their
     testbenches. Without it, sim/cpu_equiv mismatches on seeds 1 and 3:
     its earlier passes covered this case only because both CPUs shared
     the flaw.
   - tb_nmi.v has a phase for it: NMI latched, then a reset at once, and
     no NMI vector fetch after the reset. It fails without the change.

**Checked** by sim/cpu_equiv:
- The original, on real E and Q edges, and the converted CPU run side by
  side on the same random 64 KB, compared at every bus cycle (address,
  R/W, BS, BA, AVMA, BUSY, LIC, and write data), with the registers
  compared at the end.
- Random code, random IRQ, FIRQ, NMI, /HALT, /DMABREQ and /RESET, and the
  SAM's cycle lengths (8, 15, 16, 17, 25).
- 5 seeds × 1,000,000 cycles with no difference (2026-11-30).
  - Every interrupt vector was taken. Each seed also had 7,000-10,000
    interrupt or reset acknowledge cycles (BS=1, BA=0), 4,000-16,000 SYNC
    acknowledge cycles (BS=0, BA=1) and 32,000-44,000 halt/DMA cycles.
  - The SYNC count was corrected after Codex's review. It had been
    counting the acknowledge cycles; the bus comparison was unaffected.
- The equivalence test skips the first 40 cycles, so start-up has its own
  regression, sim/cpu_equiv/tb_nmi.v (Codex 2026-11-30). With the stack
  loaded by LDS, it checks:
  - no NMI at power-up;
  - an NMI before S is loaded is ignored;
  - one NMI after LDS is serviced exactly once.
- Each check fails on a broken copy and exits non-zero (`$fatal`, and
  pipefail in run.sh):
  - the NMI latch acting on `e_fall` instead of a clock later;
  - interrupts sampled at `e_fall`;
  - the NMI mask ignored;
  - NMILatched powering up at 0.
  - (2026-11-30) the latch not cleared by reset (change 5 removed).
- Rerun after change 5: tb_nmi PASS and 5 seeds × 1,000,000 cycles PASS.
- **What this shows:** the converted CPU agrees with the original under
  the inputs exercised. It says nothing about SAM timing accuracy or FPGA
  timing closure.

Not yet done:
- **Timing.** The outputs (ADDR, RnW, DOut) are combinational from
  registers loaded at `e_fall`, about 20 ns deep at the skeleton's
  figures. Codex's rule (2026-11-30): **no blanket multicycle exceptions
  on the CPU.**
  - A path is made multicycle only where its receiving register really
    waits that many clocks, with matching setup and hold constraints.
  - The NMI latch samples one clock after `e_fall`, so its path keeps the
    one-clock requirement.
  - Making the SAM sample later doesn't close timing by itself.
  - **Done (2026-11-30)** in experiments/timing (docs/SAM_TIMING.md,
    "Timing"):
    - Synthesized with Gowin.
    - Two named exceptions: CPU → the SAM's transaction latch (3 clocks),
      and CPU → its own E-fall registers' D and CE pins (4 clocks; at
      least 8 are guaranteed).
    - The data input is registered at Q's fall (`d_q` in coco_cpu_sam).
    - The NMI helper, `rnRESET` and `e_fall` paths stay one clock.
    - Met with positive slack.
- Verilator's width, casex and combinational-loop warnings are in the
  unchanged original too, and aren't being cleaned up.

### pia6520.v → src/pia/pia6520_ddr.v (2026-12-01)

Our own changes; the file's header lists them too. The BSD notice still
applies.

1. **Module renamed** `pia6520_ddr`.
2. **The data direction registers are outputs** (`ddra_out`, `ddrb_out`).
   The keyboard matrix (src/coco_kbd.v) needs to know which port pins are
   driven low: a pin set as an input isn't driving, whatever its output
   register holds.
3. **CA2 and CB2's output enables are outputs** (`ca2_oe`, `cb2_oe`,
   control register bit 5; 2026-12-01). The original drives `ca2_out` and
   `cb2_out` high while the line is set as an input. The CoCo's sound
   enable (PIA1 CB2) and the selector lines (PIA0 CA2, CB2) must read low
   there (docs/SOUND_JOYSTICK.md), so the core needs to know.

Nothing else changes, so the PIA's behavior is the original's.
