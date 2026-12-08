# Memory and access budget

Design for review (2026-11-29). The block and logic figures are measured
on a skeleton build ("Measured" below); the access schedule is a proposal
until the SAM's cycle timing and its simulation are done. The chip has 46
BSRAM blocks of 18 Kbit, 2 KB each as bytes.

## Where things go

| what | size | where | why |
|---|---|---|---|
| RAM | 64 KB | **SDRAM** | 32 blocks would leave nothing for the rest (below) |
| Color BASIC 1.2 + Extended BASIC 1.1 | 16 KB | BSRAM | read every CPU cycle while BASIC runs; keeps SDRAM for RAM only |
| cartridge | up to 16 KB (v1) | BSRAM | the same |
| character ROM (64 characters x 12 rows) | 768 B | LUTs, or 1 block | |
| picture ring, 48 lines x 320 dots (docs/VIDEO.md) | 15 KB at 8 bits | BSRAM | written and read every line |
| scaler line buffers (two rows, read twice per clock) | | BSRAM | as the Atari's |

### BSRAM, estimated

| user | blocks |
|---|---|
| platform: shell 1, USB 2, in-game menu 4 | 7 |
| BASIC + Extended BASIC, 16 KB | 8 |
| cartridge, 16 KB | 8 |
| character ROM | 0-1 |
| picture ring (8-bit dots; 4 blocks at 4 bits) | 8 |
| scaler line buffers and side buffer | 2-3 |
| **v1 total** | **33-35 of 46** |
| reserved for disks (second round): Disk BASIC 8 KB = 4, one WD1793 sector buffer = 1 | 5 |
| **with disks** | **38-40 of 46** |

- There is room left at every step.
- If the measurement comes in tighter, ROMs and cartridge can move to SDRAM
  (16 blocks back). They then take memory slots like the RAM (below).
- The disk reserve is for one drive, a plain `.dsk` and no EDSK tables
  (upstream/PROVENANCE.md, Codex 2026-11-29). Whether four drives or EDSK
  ever come back is a later scope decision.
- Logic: the Atari used 50% of the LUTs. Here the machine is a 6809, two
  PIAs, a SAM and a video chip, against the Atari's 6502, RIOT and TIA, plus
  a simpler picture path. No figure until it is measured.

## SDRAM access: a fixed schedule, not first come first served

The machine RAM is the CPU's and the video chip's memory, so every access
has a deadline set by the machine's cycle.

**Today's controller does not fit this use.** `fabric/sdram/tl_sdram.v`
reads whole rows from column 0 (built for picture rows). It refreshes on its
own timer, ahead of any request, so a CPU access can be delayed by a
refresh it cannot predict. Two platform changes are needed, made in
../tangLoader with the Atari's use kept as it is (defaults unchanged):

1. **Single-word reads at any address:** a column on the read request, or
   a one-word read port, with a fixed latency from command to data.
2. **External refresh:** a parameter under which the controller refreshes
   only when asked. The core's schedule asks often enough (below).

### The schedule (superseded 2026-11-30)

**Superseded by docs/SAM_TIMING.md.** The MC6883 datasheet shows slow and
fast CPU cycles don't share an 8-master-clock grid: slow cycles end at τF,
fast ones at τ6 and τE, and rate changes give 15, 17 or 25 master-clock
cycles. The slots now hang off the SAM's 16-master-clock machine cycle
(CA, V, R, CB); SAM_TIMING.md has the table. The proposal below is kept
for the record.

**What has to be settled first, from the MC6883 datasheet.** MAME can't
serve here: its SAM calls its rate behavior approximate. For each speed
mode and for the switches between them, we need where these fall, in
master clocks:
- E's and Q's edges;
- when the 6809's address and write data are valid;
- when its read data is sampled.

The modes are slow, address-dependent (fast for ROM and cartridge, slow
for RAM) and full fast.

What we know already:
- The 6809 we keep (upstream/mc6809) latches its registers on E's falling
  edge. A bus cycle runs from one E fall to the next: its address and write
  data come from registers set at the cycle's start, and its read data is
  taken at the cycle's end.
- Slow cycles are 16 master clocks and fast cycles 8.

The proposal below **assumes every CPU cycle starts on an 8-master-clock
boundary**, so fast and slow cycles share one grid. If the datasheet shows
the SAM stretching or shifting cycles when the speed changes (address-
dependent mode switches every time the CPU moves between RAM and ROM), the
schedule is re-derived from that. The numbers here are a proposal, not
proof of fixed latency.

**Slots.** Each 8-master-clock window (32 or 33 pixel clocks, a fast
cycle's length) is divided into fixed slots, counted in pixel clocks from
its start:

| slot | clocks | access | when |
|---|---|---|---|
| V | 0-9 | video chip fetch (one byte) | even windows, when the SAM's video counter asks (picture lines) |
| C | 12-21 | CPU access (read or write) | a window in which a CPU cycle that addresses RAM starts |
| R | 22-27 | refresh | odd windows: every 1.117 us, against the 7.8 us required |

- A slow CPU cycle covers two windows and uses C in the first.
- A fast one covers one window.
- Either way, the cycle's address is valid at the window's start, its
  access happens in C, and the data is ready at clock 19. A fast cycle
  needs it by 32, a slow one by 64.
- Order inside a window is V, then C, as on the real board, where the SAM
  gives the video chip the first half of each slow cycle. A byte the CPU
  writes is seen by the video chip from the next fetch on.

Times, from tl_sdram's figures at 57.6 MHz:
- a read is ACTIVATE, 2 clocks, READ, CL 2 plus 1 capture clock plus 1
  output register: data 7 clocks after the slot starts, 10 including
  precharge;
- a write is about 8 clocks;
- a refresh is 5.

If those hold, every access finishes in its own slot whatever else
happened in the window, so the worst-case latency is the typical latency.

**Full fast mode and the picture:** V and R keep their slots in every mode,
so the picture stays correct and refresh never stops. That is the decided
difference from the hardware (docs/VIDEO.md, "CPU speed modes").

**Busy fraction:** at most 10 + 10 + 6 = 26 of 32 clocks in a window. Idle
time is left for save states and the disk sector buffer in the second
round.

**Verify,** in simulation against tl_sdram (with the two changes above)
and the SDRAM model:
- every slot's command goes out on its clock and its data is ready by the
  CPU's sampling edge, in all three speed modes and across each kind of
  switch between them;
- V, C and R in the same window;
- at least one refresh every 7.8 us over whole frames, including hold and
  pause.

### RAM layout in SDRAM

- Byte a of the 64 KB is in 32-bit word a >> 2, lane a[1:0].
- Writes use the byte enables, and reads take one lane.
- That is 64 rows of 1 KB, from SDRAM address 0. Everything above stays
  free (future states, a disk image cache if ever wanted).

## Measured: the skeleton (2026-11-29)

`zsh experiments/budget/run.sh` runs Gowin synthesis and place-and-route
for the GW2AR-18C on a skeleton of the whole core
(experiments/budget/budget_top.v). The skeleton is measurement
scaffolding, never flashed. It is wired end to end so synthesis keeps
everything a real core has.

**Real parts:**
- the platform fabric from ../tangLoader: shell, USB, hotkeys, volume and
  I2S, core options, in-game menu window, DVI, and tl_sdram;
- upstream/mc6809 and two upstream/pia6520;
- the 16 KB BASIC ROM and the 16 KB cartridge in BSRAM, written by the
  stream, with the cartridge's $FF rule;
- the 64 KB of RAM in SDRAM, through the slot schedule and the clear at
  hold;
- the 48-line ring of 8-bit dots;
- the scaler's two-row line buffers and the four-sample blend, on the
  1538 x 625 mode;
- the 0xF00 descriptor and the 0xB20 message.

**Stand-ins:**
- the SAM and the video chip: counters, an address generator, a dot
  shifter, a 768-byte character ROM with arbitrary contents, and a
  two-dot artifact table;
- tl_sdram as it is today, without the two changes above;
- E and Q made as logic signals clocking the unmodified CPU;
- sound through a plain synchronizer.

| | used | of | |
|---|---|---|---|
| **BSRAM** | **34** | 46 | 74% |
| logic (LUT + ALU) | 8333 | 20736 | 41% |
| registers | 2492 | 15915 | 16% |

Timing: **not closed.** Paths inside the pixel clock reach 95.1 MHz
(57.6 MHz needed), and clk48 91.8 MHz. But the stand-in CPU clocking
fails on its way into the pixel clock (budget.tr, Codex 2026-11-30):
- 169 setup endpoints fail, worst -3.764 ns, all from cpu_e's fall to
  pclk. The paths run from the CPU into the PIA registers and the CPU's
  data-in register.
- One hold endpoint fails, -0.093 ns, from pclk to cpu_q (a PIA output
  into the CPU's FIRQ sample).

That clocking is disposable and isn't fixed here. The real core runs the
CPU from master-edge enables on the pixel clock (docs/VIDEO.md, "Clocks"),
and that integration has to close these paths.

Where the 34 blocks go (synthesis netlist, by memory):

| user | blocks |
|---|---|
| shell buffer 1, USB 2, in-game menu (font 2, cells 2) | 7 |
| BASIC + Extended BASIC, 16 KB | 8 |
| cartridge, 16 KB | 8 |
| picture ring, 48 x 320 x 8 bits | 8 |
| scaler line buffers (four rows of 320, two read ports: the two copies are one pair of blocks) | 2 |
| character ROM, 768 bytes (synthesis made it a block ROM; it can be forced into LUTs) | 1 |
| **total** | **34** |

This lands inside the estimate (33-35), with 12 blocks free.

### The finished core, estimated from the skeleton

| addition | BSRAM | logic |
|---|---|---|
| skeleton (measured) | 34 | 8333 LUT+ALU |
| the real SAM and video chip, in place of the stand-ins | 0 | the measured figure when written |
| tl_sdram's single-word read and external refresh | 0 | small |
| sound: box filter and toggle handshake (as the Atari) | 0 | small |
| keyboard matrix from the platform's raw report | 0 | small (the report's own block is the platform's) |
| the shared scaler from fabric/video, in place of the stand-in | 0-1 | about the Atari's |
| **v1 estimate** | **34-35 of 46** | **about 45-50%** |
| disks in the second round (Disk BASIC 4, sector buffer 1) | +5: **39-40** | |

The 4-bit ring (docs/VIDEO.md, Decision at build time) would give back 4
blocks, and the character ROM in LUTs 1 more. Each real build's synthesis
report replaces this table.
