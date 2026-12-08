# SAM cycle timing

Analysis (2026-11-30) for docs/MEMORY_BUDGET.md's access schedule, which
was waiting on it. Where the datasheet is silent, "v1 assumptions" below gives the rule the core follows.

Source: Motorola SN74LS783/MC6883 "Advance Information" datasheet, 25
pages, from the MC6800 datasheet catalogue
(alshapton.github.io/MC6800Catalogue, Datasheets, MC6883). It is a scan
with no text layer, so the figures below were read off the timing
diagrams. They are not in the repo.
- Figure 2: timing waveforms for MPU rate = slow (page 5).
- Figure 3: the same for fast (page 6).
- Figure 6: address multiplexer routing and timing (page 9).
- "Changing the MPU rate" and Figure 8: rate-change E and Q waveforms
  (page 11).
- Theory of operation: shared RAM (page 13).

## The machine cycle

- The SAM counts one **machine cycle** of 16 oscillator periods (master
  clocks), named τ0 to τF.
- This count is tied to the video chip:
  - its clock (VClk, master / 4) rises at τ1, τ5, τ9 and τD;
  - the SAM keeps the video chip's DA0 rising between τA and τC;
  - if DA0 drifts out of that window, the SAM stops VClk to pull the chip
    back into phase (page 10).
- So the τ count never moves against the picture. In our core it starts
  with the video timing and never stops, as in docs/VIDEO.md.
- RAM is shared by halves of the machine cycle (Figure 6, 64K dynamic):

| half | row address | column address | RAS low | CAS low | used by |
|---|---|---|---|---|---|
| video | τF-τ2 | τ2-τ7 | τ1-τ6 | τ3-τ8 | the video chip, or refresh during horizontal sync |
| CPU | τ7-τA | τA-τF | τ9-τE | τB-τ0 | the CPU |

- The video chip gets one byte per machine cycle (8 dots at its highest
  resolution). Refresh takes the video half: 8 rows after each horizontal
  sync falls, 128 rows in about 1.1 ms.

## CPU cycles, by rate

E and Q edges, read off Figures 2 and 3:

| rate | Q rises | E rises | Q falls | E falls (cycle ends) | cycle |
|---|---|---|---|---|---|
| slow | τ3 | τ7 | τB | **τF** | 16 |
| fast, first of a pair | τ0 | τ2 | τ4 | **τ6** | 8 |
| fast, second of a pair | τ8 | τA | τC | **τE** | 8 |

- The 6809E puts out its address after E falls, and the SAM wants it
  valid a setup time before τ7 (slow) or before τ1 / τ9 (fast). Data is
  taken at E's fall.
- **Slow and fast cycles don't share a grid.** Slow cycles end at τF;
  fast ones at τ6 and τE. The 8-master-clock grid that
  docs/MEMORY_BUDGET.md assumed doesn't exist. Every speed change shifts
  the CPU against the machine cycle by one master clock or more.
- In full fast mode both CPU cycles of a pair use RAM: the first takes the
  video half (Figure 3, note 1: "the time slot otherwise used for a VDG
  address is used for a second MPU address"). That's why the real
  machine loses its picture and refresh in that mode.

## Changing rate in address-dependent mode

In address-dependent mode (R1=0, R0=1), the SAM picks each cycle's rate
from the address the CPU puts out after E falls:
- **slow:** $0000-$7FFF, and $FF00-$FF1F (PIA0, the keyboard and the
  joystick comparator);
- **fast:** everything else, including the 6809's dead cycles, which put
  out $FFFF.
  - The 6809 we kept (upstream/mc6809) does put out $FFFF in dead
    cycles. Checked in mc6809i.v: `addr_nxt = 16'HFFFF` on every
    non-memory cycle.

In map type 0 (the CoCo's normal map) RAM is $0000-$7FFF, so RAM cycles
run slow in this mode and fast cycles don't touch RAM. Map type 1 is the
exception (v1 assumption 3 below).

Read off Figure 8 (the rate changes):

| from | to | what happens | cycle length |
|---|---|---|---|
| slow (ended τF) | slow | | 16 |
| fast | fast | | 8 |
| fast ended at τE | slow | Q waits for τ3, E for τ7, the cycle ends τF | **17** |
| slow (ended τF) | fast | τ0's Q rise comes too soon after E's fall, so Q waits for τ8 and E for τA; the cycle ends τE | **15** |
| fast ended at τ6 | slow | **v1 assumption 1.** Figure 8 only shows the τE case. A slow cycle's Q has to rise at τ3, which has passed, so by the same rule it waits for the next τ3. That makes the cycle end at the next machine cycle's τF. | **25** (inferred) |

Every case ends where the new rate's cycles end (τF for slow; τ6 or τE
for fast). So a CPU cycle always ends on one of three fixed τ positions,
known at the cycle's start.

## What this changes in the access schedule

The schedule in docs/MEMORY_BUDGET.md was laid out on 8-master-clock
windows started by CPU cycles. It now hangs off the machine cycle (τ):
- a fixed set of slots in each 16-master-clock machine cycle;
- each CPU cycle uses the slot that ends before its own end.

That is how the real SAM works, and the cycle lengths above (15, 16, 17,
25, 8) then never touch the schedule.

Slots, in pixel clocks from the master edge that starts τF (a master
edge falls every 4 or 5 pixel clocks, 4.02 on average, so a machine cycle
is 64.4):

| slot | starts | clocks | access | used by |
|---|---|---|---|---|
| CA | τF edge | 0-9 | CPU | a RAM cycle that ends at τ6 |
| V | τF edge | 10-19 | video chip byte | every machine cycle on picture lines |
| R | τF edge | 20-25 | refresh | as often as tl_sdram's refresh needs (a machine cycle is 1.117 µs, against 7.8 µs required) |
| CB | τ7 edge | 0-9 from τ7 | CPU | a RAM cycle that ends at τE or τF |

- **Which slot:** chosen by the CPU cycle's end point and whether it
  addresses RAM, never by the rate mode:
  - a RAM cycle that ends at τ6 uses CA;
  - a RAM cycle that ends at τE or τF uses CB, the last one before its
    end;
  - a 25-clock cycle (v1 assumption 1) passes a CA and a CB in its first machine
    cycle without using them, and uses the CB in its second.
  - Each RAM cycle makes exactly one access. Cycles that don't address RAM
    use no slot.
- Full fast mode gives RAM cycles that end at τ6. So does
  address-dependent mode in map type 1, under v1 assumption 3.
- **Address ready:** a CPU cycle's address comes from the transaction
  latch, taken 3 pixel clocks after the cycle starts (see "CPU
  transaction boundaries"). Master edges are 4 or 5 pixel clocks apart,
  so:
  - for CA, the cycle starts at τE and the latch is in place 2 to 3
    clocks before the slot;
  - for CB, a cycle starting at τ6 has the same 2 to 3 clocks; one
    starting at τE or τF has about 32 or more.
- **Data deadline:** with a read's data at +7 clocks (tl_sdram's
  figures), the margins are:

  | slot | data ready | deadline | margin |
  |---|---|---|---|
  | CA | τF + 7 clocks | τ6 at τF + about 28 | about 21 clocks |
  | CB, fast cycle | τ7 + 7 clocks | τE at τ7 + about 28 | about 21 clocks |
  | CB, slow cycle | τ7 + 7 clocks | τF at τ7 + about 32 | about 25 clocks |

  A write (about 8 clocks) also fits inside its 10-clock slot.
- **Full fast mode keeps the picture:** CA, V and R share the video half
  (26 of about 32 clocks). The SDRAM is fast enough to give the video chip
  its byte and the CPU its first fast cycle in the same half, which the
  real board's DRAM couldn't. This is the decided difference from the
  hardware (docs/VIDEO.md, "CPU speed modes"), and it costs nothing
  extra.
- **Busy fraction:** at most 36 of 64 clocks per machine cycle (CA + V +
  R + CB), all four in fixed places. That leaves room for save states
  and the disk sector buffer later.
- **Order:** V comes before CB in a machine cycle, as on the board. A
  byte the CPU writes in CB is fetched by the video chip from the next
  machine cycle on. In full fast mode, CA comes before V in the same half.

## CPU transaction boundaries (Codex, 2026-11-30)

These rules have to be in place before the scheduler is written.
- **The new address arrives after E falls.** On the enable for the
  previous cycle's E fall, the CPU core is still showing the old
  cycle's address. So the SAM doesn't pick the next cycle's speed on that
  enable. It takes the address the core puts out afterwards, when it is
  settled.
- **The latch is taken 3 pixel clocks after the cycle starts** (`LAT` in
  coco_sam.v). A cycle starts at the previous cycle's E fall, or at a τF
  edge after a pause. The core's outputs are combinational logic driven
  by registers that change on the E-fall clock, and that logic is not
  guaranteed to settle within one clock: in the skeleton build
  (docs/MEMORY_BUDGET.md) the CPU's worst path to the pixel clock
  failed setup by 3.764 ns, about 21 ns against one 57.6 MHz clock of
  17.4 ns. The 3 clocks are the settling budget for the path from
  those registers to the latch, and timing analysis has to show the path
  fits it. That path, and only that path, is to be constrained as a
  3-clock multicycle path, with its setup and hold tied to the actual
  launching registers in the CPU and the receiving latch registers in
  coco_sam (the CPU timing rule in upstream/PROVENANCE.md). The Gowin
  build (below, "Timing") needed one more exception, on the CPU's own
  paths into its E-fall registers; see there.
  sim/sam_sched shows garbage on the bus for the first 2 clocks to
  check the latch doesn't sample early.
- **Each cycle is a transaction the SAM holds.** At the start of each
  cycle the SAM latches:
  - the address and the direction;
  - the write data;
  - the chosen end point (τ6, τE or τF, and which machine cycle);
  - a flag saying whether its memory access has happened yet.

  The slot logic works from that record, not from the core's live
  outputs. This matters most for the 25-clock cycle, which passes slots
  it must not use.
- **A read's data is held** from the moment the slot delivers it until the
  CPU takes it at E's fall. It is not left on the SDRAM's output.

## What the SAM block has to do

- The τ counter runs from the master edges, starts with the video timing
  and never stops. It drives VClk and the slot timing.
- At each CPU cycle's start, and 3 pixel clocks after it for the latch:
  - latch the transaction (above);
  - pick the rate from R1/R0 and the address-dependent ranges;
  - work out where Q and E rise and fall from the table above;
  - give the CPU core its E and Q edges as enables.
- The memory decode (Figures 14-16, map type 0 and 1), the page bit P1,
  the video address counter with its modes (Figure 5), and the control
  register writes at $FFC0-$FFDF.

## v1 assumptions (where the datasheet is silent)

The datasheet leaves three behaviors unsettled. For v1 each one is a
labeled assumption, agreed with Codex on 2026-11-30, and no hardware
research comes first. Simulation can show the core does what each rule
says. It can't show the rule matches a real CoCo 2.

1. **A fast cycle ending at τ6, then a slow one: 25 master clocks.**
   - Figure 8 shows only the τE case. A slow cycle's Q has to rise at τ3,
     which has already passed, so by the same rule as Figure 8 it waits
     for the next τ3. That is the inference.
   - Timing-sensitive software in address-dependent mode could notice if
     the rule is wrong.
   - **Support from measurement (found 2026-11-30):** MAME's
     `6883sam.cpp` at the pinned commit (`address_dependent_cycle`) gives
     address-dependent timing "measured on a CoCo 1 (MC6883) and a CoCo
     2B (SN74LS785)":
     - a slow access starts on a slow-cycle boundary;
     - the cycle after a slow access also lasts a full slow period.

     MAME counts in fast cycles of 8 master clocks, so its stretches come
     out as 16 and 24, where ours are 17, 15 and 25. They agree to within
     the one master clock MAME can't represent.
     - Fast cycle ending at τ6, then slow: MAME 24, ours **25**.
     - Fast ending at τE, then slow: MAME 16, ours 17.
     - Slow, then fast: MAME 16, ours 15.

     This is the same rule seen at a coarser grain. The one-clock detail is
     still the datasheet inference.
2. **A write to the SAM's rate bits takes effect from the next CPU
   cycle**, once the write's own cycle has completed.
   - The page 11 diagram gives the allowed switches:
     - slow → address-dependent: set R0;
     - address-dependent → fast: set R1;
     - fast → address-dependent: set R0, then clear R1;
     - address-dependent → slow: Sequence #1. That is TST of any address
       $0000-$7FFF, BRN, then STA $FFD6, which clears R0.
     - Slow ↔ fast directly is allowed only through a hardware reset.
   - Sequence #1 is there to place its STA at a known point. The
     datasheet says "during T2-TG (Figure 8)", which can't be read: there
     is no "TG" in Figure 8 or anywhere else in the scan. So it doesn't
     support any more precise switching rule than this one.
   - These are software rules, and the core doesn't enforce them.
3. **Address-dependent mode in map type 1** (64K all-RAM): speed follows
   the documented address ranges, and RAM is still served.
   - $8000-$FEFF runs fast, as the datasheet's address rule says. In map
     type 1 that's RAM, and the access is still made: in CA or CB, chosen
     by its end point.
   - Whether a real SAM slows those addresses, or breaks, is unknown. The
     datasheet notes that SAMs made before 1983 didn't allow the fast rate
     with map type 1 at all. This sits with the decided enhanced memory
     behavior (full fast mode keeps the picture), and its hardware
     fidelity is uncertain.

## The SDRAM port the scheduler needs

This is tl_sdram's single-access mode in ../tangLoader
(`fabric/sdram/tl_sdram.v`, `SINGLE = 1`, added 2026-11-30); the Atari's
burst mode is unchanged. coco_sam's `sd_*` signals connect to its `sa_*`
inputs, `rd_valid` / `rd_data` and `init_done`. All times are clocks of
57.6 MHz, counted from the **acceptance edge** k: the rising edge that
samples `sa_req` high. Everything the request carries is latched there.
- **One request port:** a one-clock `sa_req` with:
  - `sa_we` (write) or `sa_ref` (refresh);
  - a word address {row, bank, column};
  - write data and byte enables.
- **Fixed latency** (measured in fabric/sdram/sim/tb_single.v):
  - read: ACTIVATE at k, READ with auto precharge at k+2, and the word on
    `rd_valid` / `rd_data`, registered at edge k+3+RD_LAT, for one clock.
    That is **k+6** with `RD_NEG = 1`, the Tang Nano 20K's capture
    setting (k+5 with `RD_NEG = 0`);
  - the next request may be sampled at **k+7** after a read, **k+8**
    after a write (WRITE at k+2) and **k+5** after a refresh (REFRESH at
    k).
  coco_sam registers its request, so a slot decided on clock c is
  accepted at edge c+1. Its slots are placed for those figures, and
  nothing in it depends on the read latency beyond the data deadline
  above.
- **External refresh:** in this mode tl_sdram makes no refresh of its
  own after initialization. Refresh comes only from `sa_ref` requests,
  so the scheduler owns the 7.8 µs rule.
- **No queuing or arbitration:** the scheduler guarantees no request
  arrives before the port can take it. One that does is not taken and
  pulses `sa_err` (a test signal).
- **Ready (initialization gating):** `ready` is tl_sdram's `init_done`.
  In single-access mode it is also low on any clock `rst` is high, so it
  is low on every clock the controller would ignore a request. (`rst`
  takes effect on its first clock and the register only falls a clock
  later; without this, a request on that clock would be dropped while
  ready still looked high, and a CPU write would be lost. The run against
  tl_sdram catches that: with the change reverted, a CPU read returns
  the wrong byte.)
  It is low from the platform reset until the controller's power-up
  sequence ends (the 200 us wait, a precharge, 8 refreshes and the mode
  register, about 11,600 clocks). On the platform that reset is the
  top-level power-on reset, so `ready` falls again only when the whole
  machine is reset. **Losing `ready` requires a machine reset:** an
  interrupted read or write can leave the CPU's execution wrong, so the
  scheduler's handling below only keeps the hardware orderly until the
  reset; it is not a transparent continuation. The gates are defensive,
  and readiness loss isn't to be handled any further than this:
  - **Nothing is sent while it is low.** A request on a clock `ready` is
    low is not taken, as tl_sdram ignores everything while its reset is
    held. coco_sam's request output is ANDed with `sd_ready`, because a
    request decided on the last ready clock would otherwise reach the
    port on the first unready one. Read data is likewise taken only
    while ready; a read in flight when `ready` falls is lost.
  - **No CPU cycle starts while it is low.** The CPU's E and Q stop at
    the end of the cycle in progress, as for a pause. Once the CPU has
    stopped, the first cycle after `ready` returns starts at a τF edge.
    If `ready` returns before the interrupted cycle ends, the next cycle
    follows at that cycle's E fall (τ6, τE or τF) as usual; nothing
    forces τF in that case, since the machine is being reset anyway.
  - **A cycle `ready` interrupts is written off.** It finishes its E and
    Q, but makes no access from then on, even if `ready` comes back
    before its slot; its read data isn't delivered; and it isn't
    counted as a miss. An access made before the fall has been sent,
    but it isn't guaranteed to complete: a write accepted up to 2 clocks
    before the controller's reset never reaches the SDRAM (its WRITE goes
    out at k+2). RAM contents across a re-initialization are not
    guaranteed in any case; the run against tl_sdram takes such a byte
    from the memory instead of expecting the written value.
  - **Refresh restarts from ready.** The controller's initialization
    ends with 8 refreshes, and the R slot is due within 4 machine cycles
    (about 260 clocks) of `ready`.
  - **Video:** no byte is fetched while `ready` is low; a byte in flight
    when it falls is dropped. What the picture shows meanwhile is the
    video chip's business (it isn't written yet).
  - **Required of the machine wiring:** the CPU (and the rest of the
    machine) is held in reset whenever `ready` is low, and released only
    after it is high. On the platform this follows from `ready` falling
    only with the power-on reset, but the wiring must make it explicit
    rather than rely on that.

## Status (2026-11-30)

- **src/sam/coco_sam.v**, the scheduler. It contains:
  - the τ counter;
  - E and Q with the table's lengths;
  - the transaction latched 3 clocks after each cycle starts and held to
    the E fall;
  - the rate choice;
  - the control register, written at the E fall;
  - the Figure 16 decode;
  - the RAM address: P1 in map type 0 with M1 set (as MAME), then the
    memory-size mask;
  - the CA, V, R and CB slots on the port above;
  - the initialization gating above (`sd_ready`).

  Not in it yet:
  - the video address counter (Figure 5): V takes an address as an
    input;
  - how M1/M0 and the 64K/32K/16K option map addresses beyond a plain
    mask.
- **sim/sam_sched**, the targeted test:
  - The scheduler drives a model of the port that enforces the busy
    times and the read latency.
  - A synthetic bus master stands in for the CPU, so every rate, map type
    and transition, including 25-clock RAM cycles, comes up thousands of
    times. It shows a garbage address for two clocks after each E fall,
    as the real CPU's outputs settle.
  - The checker has its own model: τ, the register, the decode, and
    lengths found by search.
  - The port starts unready for a random time up to and past tl_sdram's
    own (200 to 12,200 clocks), and goes unready again at random moments,
    mid-cycle included. A quarter of those drops are 1-100 clocks long,
    so `ready` also comes back within a cycle. While unready the port
    drops reads in flight and treats a request as an error. The checker
    requires that no CPU cycle starts while unready, that an interrupted
    cycle makes no access after the fall and isn't flagged as a miss,
    and that refresh comes within 450 clocks of ready. A run fails
    unless it had at least two initializations and an interrupted RAM
    cycle; a 100,000-machine-cycle run has about 50.
  - The device select (Figure 16) is checked against its own table of
    address ranges on every CPU cycle. Every decode boundary is mixed
    into the traffic, and the run fails unless all 28 (map type,
    direction, select) combinations those boundaries give came up.
  - It caught each of 21 deliberately broken copies: latch too early,
    wrong slot rule, wrong 25- and 15-clock lengths, refresh too rare,
    wrong read lane, overlapping video slot, wrong address-dependent
    range, register written early, P1 without M1, pause resuming off τF,
    select stuck at RAM, $FF40-$FF5F not selecting the cartridge, map
    type 1 writes selecting RAM; and for the ready gating: CPU cycles
    starting while unready, the CPU slot not gated, an interrupted cycle
    flagged as a miss, the written-off state not held when ready comes
    back, the request output not gated, read data taken while unready
    (caught only in a full 300,000-machine-cycle run: it needs a video
    byte returning on the exact clock ready falls), and a CPU request
    leaving a stale video flag.
- **Run against the real tl_sdram** (`REAL_SDRAM=1 zsh
  sim/sam_sched/run.sh`): tl_sdram in single-access mode with
  ../tangLoader's SDRAM model, which checks command timing (tRCD, tRAS,
  tRP, tRC, banks open). Ready is the real `init_done`, and each
  re-initialization is a reset of the controller with its full 200 µs
  initialization. Both capture settings. Result (2026-11-30): 18 of 18 PASS (3 seeds ×
  64K/32K/16K × `RD_NEG` 1 and 0 × 300,000 machine cycles), with no SDRAM
  model errors, about 70,000 refreshes and 131-146 controller resets per
  run, all 28 select combinations, and a longest refresh gap of 258
  clocks. One seed has 2 writes cut by a reset (above).
- **The real 6809 on the SAM: src/coco_cpu_sam.v** (2026-11-30).
  mc6809i_en, coco_sam, the reset sequence and the CPU's data input:
  - **Reset.** The machine is in reset while the platform's `rst` is
    high or the SDRAM isn't ready, and for 8 more E cycles after both
    clear. The CPU latches /RESET only at an E fall, and no cycles run
    while the SDRAM is unready, so it sees its reset in those 8 cycles.
    Until then it can still show the interrupted instruction's outputs.
    While in reset, the SAM therefore sees every transaction as a read
    (no RAM or register write; a warm reset keeps RAM), its register is
    held clear, and no device strobe goes out. A transaction latched
    before the reset keeps its access. Reset takes priority over a
    pause: the SAM runs E cycles while in reset (still only while the
    SDRAM is ready), so a reset requested from a paused machine (the
    in-game menu) completes. The cycle started by the last reset edge
    (a $FFFF read, the CPU still in reset) runs to its end; then the
    machine stops until the pause ends, and the reset vector fetch
    follows.
  - **Data input** at the E fall: `ram_q` for RAM reads, the ROM for
    S = 1-3 (including the vectors), I/O for S = 4-6, and $FF otherwise.
  - The ROMs and devices sit outside on `bus_*`, with `bus_wr` /
    `bus_rd` strobes at the E fall. /HALT is an input; DMA isn't used.
- **sim/cpu_sam** (`zsh sim/cpu_sam/run.sh [bus cycles] [seeds...]`):
  coco_cpu_sam with tl_sdram (single-access mode) and the SDRAM model,
  checked against the original 6809 (upstream/mc6809/mc6809i.v,
  unchanged) on a plain memory model with the same address map, ROM, I/O
  and starting RAM. Both must make the same bus cycles in the same order:
  address, direction, BS/BA, and the byte read or written.
  - **The test program** (sim/cpu_sam/prog.py, our own, hand-assembled)
    runs all three rates (including Sequence #1 back to slow), map type 1
    (the program copied into RAM by a copier that flips TY per byte), P1
    with and without M1, RAM, ROM and I/O reads, device writes read
    back, IRQ, FIRQ, NMI and SWI. Interrupts follow one schedule on both sides,
    counted in bus cycles.
  - **Resets:** power-up, platform resets and SDRAM controller resets,
    half of them cut into a write cycle. Each restarts the comparison;
    the golden's RAM is loaded from the SDRAM model when it leaves reset,
    since RAM across a reset isn't guaranteed. One pause in 50 gets a
    platform reset inside it, which must complete (in_reset falls) while
    the machine is still paused.
  - **Devices:** a mock register block at $FF00-$FF5F, decoded from
    `bus_sel` and driven only by the strobes: a write stores
    `bus_wdata`; a read returns the stored byte plus the number of reads
    so far. The golden keeps its own copy (taken from the machine's at
    each reset, like RAM), so a lost, extra or misaddressed strobe or
    wrong write data changes a later read. Every compared cycle must also
    carry exactly one strobe, at its E fall, of its direction, with its
    address and write data, and no strobe may appear at any other time.
  - **Also checked:** the SAM's transaction equals the CPU's outputs at
    every E fall; the SAM register equals the writes since reset; no RAM
    write for a transaction latched in reset; no device strobe in reset;
    no port error, missed access or SDRAM model error.
  - **Broken copies caught, first round (8, against the first version
    of the test; not rerun since):** no forced read in reset, no reset
    hold, I/O data from the ROM, $FF60-$FFDF not $FF, register not
    cleared on an SDRAM reset, upper RAM reads from the ROM, device
    strobe in reset, P1 without M1.
  - **Broken copies caught, second round (6, against the current test):**
    pause blocking reset, no write strobe, read strobe not tied to the E
    fall, wrong write data, wrong strobe address, PIA1 with the wrong
    select (caught only by the mock's read-back).
  - **Result (2026-11-30, after the pause and device fixes):** 9 of 9
    PASS (3 seeds × 64K/32K/16K × 300,000 compared bus cycles). Per
    run: 25-35 program passes (longest run between resets 8-11); 7-14
    platform resets, 5-13 of them while paused; 2-11 SDRAM resets;
    268-301 pauses; 160-240 device writes and 643-922 device reads;
    every rate, map type 1, P1 and each interrupt (gated); no SDRAM
    model errors. The program takes the same path at every memory size,
    so 32K and 16K only check the address mask.
  - **What it can't show:** settling. In simulation the CPU's outputs
    are correct the clock after the E fall, so even a latch at 1 clock
    passes. Whether 3 clocks are enough, and the path from the data
    sources to the CPU at the E fall, are for timing analysis ("Timing"
    below).

## Timing (Gowin, 2026-11-30)

**The build:** the core itself since 2026-12-01 (`zsh build.sh`, src/coco2_top.v; before that experiments/timing). It
exits non-zero if gw_sh fails, if the bitstream or timing report is
missing, or if any clock has a failing setup or hold endpoint. A missing
Gowin install and a run with the exceptions removed both fail.
- It is the budget build (experiments/budget) with its CPU, SAM and SDRAM
  stand-ins replaced by the real machine:
  - coco_cpu_sam;
  - tl_sdram in single-access mode;
  - the ROMs and cartridge in BSRAM;
  - two upstream/pia6520 on the device bus.
- The rest of the platform is real: shell, USB, menu, DVI, the scaler and
  the ring. The video timing and dot shifter are still stand-ins.
- The cartridge's /NMI and /HALT are driven from pad bits, so synthesis
  keeps that logic, the NMI helper included.
- Device GW2AR-18C, Gowin 1.9.12.04. 8,379 LUTs (41%), 2,520 registers,
  34 of 46 BSRAM.

**Without exceptions:** pclk failed at 96 endpoints, worst −1.95 ns. All
of them were CPU registers, reached by two kinds of path:
- the data input: the cartridge BSRAM, through the data mux, into the
  CPU's next-state logic;
- the CPU's own paths, such as Inst1 through the ALU into A, about 19.3 ns
  against the 17.36 ns clock.

**A design change: the data input is registered** (`d_q` in coco_cpu_sam).
- The CPU used to take the mux's output straight at the E fall. A PIA's
  read data is combinational from its state, which can change on any clock
  (port inputs, CA1/CB1 edges). So that path couldn't be relaxed, and
  any path that ends where it does would have needed a single-clock budget.
- `d_q` captures the mux output at Q's fall and holds it through the E
  fall. Q falls 2 master edges (fast) or 4 (slow) before E. The PIA path
  now ends at `d_q`, in one clock.
- **Early sampling is the chosen v1 behavior.** A read sees its data as
  it stood at Q's fall, a quarter cycle before E's fall, where the real
  CPU takes it. The device's read strobe still comes at E's fall. So a
  PIA input or flag that changes in that last quarter of a read cycle
  shows on the next read, and a flag that sets there can be cleared by the
  read's strobe before any read has shown it. On the real chips the
  window is different, not absent: data has to be on the bus ahead of E's
  fall. Nothing here shows the two behave the same for PIA inputs that
  change during a read; the campaign's devices only change at strobes.
- sim/cpu_sam checks:
  - Every read's data is unchanged from Q's fall to E's fall. This covers
    RAM data, so RAM data is in `ram_q` by Q's fall.
  - The exception is $FF5E, a directed case: its value flips (XOR $FF)
    between the two edges. The golden expects the value from before Q's
    fall, and the read strobe must still come once, at E's fall (the
    mock's read count shows on the next read). A CPU fed straight from
    the mux fails it.
- With `d_q`, the campaign passes 9 of 9 runs.

**Two exceptions** (src/coco2.sdc, with their reasons).
Each runs from named source registers to named pins of named receiving
registers. Every other source stays single-cycle: the SAM's own counters
(which make `e_fall` and `q_fall`), the PIAs, the reset and SDRAM-ready
lines, and the NMI helper's inputs.
1. **The CPU's E-fall registers.** These are all of mc6809i_en's registers
   loaded at `e_fall`, except `rnRESET`, whose /RESET input can change on
   any clock.
   - The exception covers their D and CE pins. Synthesis folds part of the
     next-state decode into the clock enable (CE = `e_fall` AND a condition
     from these registers). Only the condition's paths are relaxed;
     `e_fall` itself comes from the SAM's registers and stays single-cycle.
   - Their sources change only:
     - at an E fall: the E-fall registers themselves and `rnRESET`;
     - at a Q fall: the interrupt samples and `d_q`;
     - one clock after an E fall: `NMILatched`.
   - A Q fall is at least 2 master edges before an E fall, and master edges
     are at least 4 clocks apart, so every such path has at least 8 clocks.
     It is constrained at 4, half of that.
   - This exception goes beyond the transaction-boundaries rule above,
     which named only the latch path. It follows the CPU rule in
     mc6809i_en and PROVENANCE.md: multicycle only where the receiving
     register really waits.
2. **The SAM's transaction latch:** the registers loaded at `lat == 1`
   (address, direction, write data, the RAM decode, the RAM address
   record, the speed and the cycle length).
   - The sources are the CPU's E-fall registers and interrupt samples, at
     3 clocks: the settling budget.
   - `NMILatched` (one clock after the E fall) and `in_reset` (forced
     reads) are not in the source list, so their paths stay single-cycle.

**Result:** met; setup and hold have no failing endpoint in any clock
domain. Per group (worst path):

| Group | Constraint | Worst path | Slack |
|---|---|---|---|
| CPU → transaction latch | 3 clocks (52.1 ns) | 16.5 ns | +35.5 ns |
| CPU → its E-fall registers (D, CE) | 4 clocks (69.4 ns) | 26.5 ns | +42.9 ns |
| any source → transaction latch | 1 clock | 8.4 ns (SDRAM ready → `len`) | +8.9 ns |
| data mux → `d_q` | 1 clock | 13.6 ns | +3.7 ns |
| SAM counters (`e_fall`) → CPU CE | 1 clock | 12.6 ns | +4.7 ns |
| NMI helper | 1 clock | 2.0 ns | +15.3 ns |
| SDRAM ready → `rnRESET` | 1 clock | 5.9 ns | +11.5 ns |

Hold slack on the relaxed paths is at least +1.29 ns (latch) and +0.43 ns
(CPU). The latch path needs 16.5 ns, so the 3-clock budget has a wide
margin. The CPU's next-state paths need two clocks and have at least
eight.

**Gowin notes:**
- A pattern that matches no register is a hard error. That is why the
  DMABREQ registers are not in the lists: coco_cpu_sam ties /DMABREQ high,
  so synthesis removes them.
- Gowin drops the first `report_timing` after a comment block, so the
  report list starts with a repeat.
- Warning EX2478 says initial values on output-port registers are
  ignored in SystemVerilog mode. They aren't: the netlist has INIT=1 on
  `tr_rnw` and on `sdram_dqm`.

**Rerun with the video timing and address counter (2026-11-30).**
- coco_vtiming and coco_vcounter are now inside coco_cpu_sam. The build
  takes HS and FS from them into PIA0, and the 16-byte cadence from
  PIA1's port B.
- The stand-in's address generator is gone. Its dot timing and dot
  shifter remain.
- This build also has mc6809i_en's change 5: reset clears the NMI latch
  (upstream/PROVENANCE.md).
- Utilization: 8,547 LUTs (42%), 2,550 registers, 34 of 46 BSRAM.
- Met, with no failing endpoint. The counter and sequencer need no
  exception.
- Placement moved every group. The table above is the first build; this
  is the rerun:

| Group | Constraint | Worst path | Slack |
|---|---|---|---|
| CPU → transaction latch | 3 clocks (52.1 ns) | 17.6 ns | +34.4 ns |
| CPU → its E-fall registers (D, CE) | 4 clocks (69.4 ns) | 24.1 ns | +45.3 ns |
| any source → transaction latch | 1 clock | 7.4 ns (reset → `len`) | +10.0 ns |
| data mux → `d_q` | 1 clock | 10.5 ns | +6.9 ns |
| SAM counters (`e_fall`) → CPU CE | 1 clock | 12.2 ns | +5.2 ns |
| NMI helper | 1 clock | 1.5 ns | +15.8 ns |
| reset → `rnRESET` | 1 clock | 6.3 ns | +11.1 ns |
| into the video counter and sequencer | 1 clock | 8.4 ns (HS → B5-B15) | +9.0 ns |
| from the video counter | 1 clock | 7.5 ns (B1 → B5-B15) | +9.8 ns |

Hold slack on the relaxed paths is at least +1.12 ns (latch) and
+0.43 ns (CPU).

**Still open:**
- One placement, one seed per build.
- The renderer and keyboard will change placement again, so this build
  is to be rerun as they land, and the core's own build carries the same
  constraints.

## Video address counter and the video chip's timing (design for review, 2026-11-30)

The order (Codex, 2026-11-30):
1. Settle the video chip's timing as the counter sees it: DA0, HS, FS and
   the fetches. Not the whole renderer.
2. Then build the counter and test it.

Sources:
- the MC6883 datasheet: the block description on page 8 and Figure 5;
- the MC6847 datasheet (Motorola, 1984; the Internet Archive scan):
  Figures 6-8 and 13, and its signal descriptions;
- MAME's mc6847.cpp and 6883sam.cpp (BSD-3-Clause, commit 6a8836165eec);
- Ciaran Anscomb's notes, as a check only, with no license stated:
  - www.6809.org.uk/dragon/sam-vdg-interaction.shtml, with Phill
    Harvey-Smith's logic-analyzer trace of one 32-byte-mode line;
  - dev/tm002 and its samvdg.pl model, which XRoar's development branch
    implements.

### The video chip's timing as the counter sees it

All times are on the master clock. A machine cycle is 16 master edges,
τ0-τF. A VDG clock is 4 master edges. A line is 228 VDG clocks, which is
57 machine cycles. Line numbers follow MAME: lines 0-24 are top border,
25-216 the 192 active lines, 217-242 bottom border, 243-248 retrace, and
249-261 vertical blank.

The ordinary address transitions are kept apart from the sync edges and
mode writes:
- DA0's address transitions are at τB of a machine cycle;
- HS and FS edges are at τ3;
- the SAM register (mode bits) changes at an E fall, which is at τ6, τE
  or τF.

DA0 does change with a sync edge in exactly three places:
- **HS falls on an active line:** DA0 returns to 0 on the same edge.
- **FS falls** (with HS's fall, line 216): DA0 goes straight to its
  floating level, high. It is already high after 41 or 21 transitions,
  so it doesn't change. There is no intermediate low.
- **FS rises** (with HS's fall, line 248): DA0 goes straight from
  floating high to driven low.

Within a line, in VDG clocks from HS rising (clock 0, at τ3 of cycle 0):

| Event | 32-byte modes | 16-byte modes (CG1, RG1, RG2, RG3) |
|---|---|---|
| DA0 at line start | low (each row's address is even) | low |
| DA0 transitions | 41, every 4 clocks (τB of each cycle), clocks 26-186 | 21, every 8 clocks (τB of every other cycle), clocks 26-186 |
| addresses presented | 42: 32 shown and 10 more | 22: 16 shown and 6 more |
| DA0 after the last transition | high (41 is odd) | high |
| HS falls | clock 212 (τ3 of cycle 53); DA0 returns to 0 on the same clock | the same |
| HS low | clocks 212-227: 16 clocks; DA0 doesn't move | the same |

| Lines | DA0 | HS | What the counter does |
|---|---|---|---|
| 25-216 (active) | as above | every line | counts; HR at each HS low |
| HS fall of line 216 through HS fall of line 248 | FS is low. MS is tied to FS, so DA floats and reads high | every line | VP at each HS rise (lines 217-248), 32 times |
| from the HS fall of line 248 to the end of line 24 | driven low; no transitions | every line | holds the preloaded value; HR clears bits that are already 0 |

- The counts (42 addresses, 41 transitions, 10 and 6 more) are from the
  Anscomb trace and text. The trace shows DA0 still while HS is low.
- DA0's return to 0 at HS fall is from Anscomb's worked example, where
  bit 0 is cleared with bits 1-3. It is also why VP doesn't fire on
  active lines: DA0 is low when HS rises.
- FS's edges (line 216 and line 248, both with HS's fall) are MAME's. The
  datasheet gives FS low for 32 lines, from the end of the active area to
  the trailing edge of vertical sync.
- DA0 being still on the non-active lines is what MAME and XRoar do
  (they fetch only on active lines). It is required for the picture to
  start at the F offset. The sources don't state it for the real chip.
- **Selected v1 timings,** not established ones:
  - the first transition at clock 26 (MAME starts the picture 24 VDG
    clocks after HS rises);
  - HS 16 clocks wide (the datasheet says 16.5; MAME uses 16).

  MAME's own notes describe calibrating its timing against several tests
  and still list failures. coco_cart:drgnfire is a regression check here;
  passing it can't establish both the DA0 phase and the HS width. The
  counter doesn't depend on them, only on the order of events.

**Fetches:**
- The SAM's V slot (τF edge + 11 pixel clocks) fetches the counter's
  current address every machine cycle (`vid_req` held high).
- The video chip latches each byte at its next DA0 transition (datasheet:
  data is latched on every address transition). The byte for address n
  is fetched in the cycle after the transition that presented n, and
  latched at the next τB.
- 16-byte modes fetch each byte twice, as the real SAM does.
- The 10 or 6 trailing addresses are presented and fetched like any
  other. They are not shown, but they clock the counter, and that is what
  makes the horizontal-reset carries below.

**When the address is stable:**
- The counter registers each step on the pixel clock of the master edge
  where DA0 changes. The divider chain is worked out in that one clock,
  so there is no ripple across clocks.
- So the new address holds from the next pixel clock. The V slot reads it
  at least 4 master edges (16 pixel clocks) later.
- HS and mode changes settle the same way, and also well before the next
  V slot.

### The counter

**What the datasheet fixes:**
- B0-B15 derive from DA0.
- The mode logic (V2-V0) inserts an X divider and a Y divider (Figure 5):
  X = 1, 3, 1, 2, 1, 1, 1, 1 and Y = 12, 1, 3, 1, 2, 1, 1, 1 for modes
  0-7.
- **VP** happens when HS rises while DA0 is high. It loads B9-B15 from
  F0-F6 and clears B1-B8.
- **HR** acts while HS is low. It clears B1-B4 (modes 0, 2, 4, 6) or
  B1-B3 (modes 1, 3, 5); mode 7 clears nothing.

**The design:**
1. **Structure (Anscomb's model):**
   - B0 is DA0's level.
   - B1-B3 count DA0's falling edges.
   - B3's falling edge clocks the X dividers (/2, /3).
   - B4 toggles on the falling edge of its input, which is B3, /2 or /3 by
     mode.
   - B4's falling edge clocks the Y dividers (/2, /3, and a /4 after the
     /3 for /12).
   - B5-B15 advance on the falling edge of the selected Y output.
   - The dividers run free between VPs. Mismatched SAM and video-chip
     modes behave as this structure makes them, not by a table.
   - It runs on the pixel clock with the master-edge enable, in the video
     half (docs/VIDEO.md), so it runs through pause and hold. It is its
     own module beside coco_sam, and its address feeds `vid_addr`.
2. **Carries from HR are kept.**
   - When HR clears bits, the topmost cleared bit, if it was high, makes a
     falling edge into the next stage. In modes 1, 3 and 5 that is B3,
     through the X divider, into B4. In modes 0, 2, 4 and 6 it is B4,
     through the Y divider, into B5.
   - A cleared bit that was already low makes no edge. A bit held clear
     can't toggle, so a carry into it is lost.
   - B3's fall still clocks the X dividers when B4 is the bit held clear.
   - At HR, B0-B3 hold the line's transition count mod 16. That is 9 in a
     32-byte line (41 transitions; B3 high) and 5 in a 16-byte line (21;
     B3 low).
   - Matched modes never carry:
     - 16-byte VDG modes pair with SAM modes 1, 3 and 5, where B3 is low
       at HR.
     - 32-byte VDG modes pair with SAM modes 0, 2, 4 and 6, where B4 is
       cleared and is low after its two toggles.
   - Worked through the structure, each matched pair gives its row size
     and lines per row. The screen sizes come out right: 512, 1024, 2048,
     1536, 3072, 3072 and 6144 bytes for modes 0-6.
   - A 32-byte VDG mode in SAM mode 5 carries at every HR: B3 is high, so
     B4 toggles and the next line starts 48 bytes on. That is the
     documented "48 bytes per line" trick, and it comes out of the
     structure, not a special case.
3. **Mode changes switch directly.**
   - B4's or B5's input switches to the new source on the clock the
     register changes. A switch from a high source to a low one is a
     falling edge and counts.
   - This leaves out the intermediate switching steps the real chip goes
     through. Some of those are repeatable hardware behavior that
     raster-scrolling demos use, not only the cases whose outcome is
     uncertain. v1 doesn't promise those demos work.
4. **VP resets all divider phases.** This is an assumption to verify. The
   sources don't say. MAME resets them on its counter reset.
   - VP is a load, not a clear, so it makes no carry.
   - It also re-initializes the edge history to the loaded values, so a
     preload can't create a count.
   - While FS is low, VP repeats on every line.
5. **HR is a level, and a mask:**
   - Each clock while HS is low, the bits the current mode clears are held
     at 0.
   - Stages HR doesn't hold still count. In mode 7, which clears nothing,
     DA0's return to 0 at HS's fall is a falling edge and counts: after a
     line's 41 transitions the counter is at 42, not 40.
   - The same goes for FS's release at line 248: DA0 falls from floating
     high to low. In modes 0-6, HR holds B1 and absorbs that edge. In mode
     7 it counts. So in mode 7 the preloaded value doesn't hold through
     blanking: the first active line starts at F × 512 + 2, and each line
     adds 42.
   - If the mode changes while HS is low, the cleared set changes on that
     clock. A newly cleared bit that was high makes its carry, as in 2.
   - A bit no longer cleared stays at 0 until the counter moves it.
   - DA0 doesn't move while HS is low, except on the edge where HS falls
     (above). Where HR holds B1 (modes 0-6), that edge is absorbed.
6. **Start-up:**
   - The counter starts at 0 and all dividers at phase 0.
   - Every edge-history register starts equal to its source's start
     value, so the first clock sees no edge.
   - The video timing starts at a fixed point (docs/VIDEO.md). The proposal
     is to start inside the FS-low band, so VP sets the counter before
     the first active line. Hold shows black until the first full frame
     anyway.

**One pixel clock's step:**
1. The mode bits are the SAM register's value as of this clock.
2. If HS rises and DA0 is high: VP. Nothing else happens on that clock.
3. Otherwise, the chain is worked through from B1 up. At each stage, if
   HR holds the stage (HS low, and the current mode clears it), it is 0.
   It makes a falling edge into the next stage if it was high. If HR
   doesn't hold the stage, it follows its input's falling edge as usual:
   B1-B3 from DA0, B4 from the selected X output, B5-B15 from the
   selected Y output.

**Tests (Codex's list), against an independent model in the testbench:**
- normal sequences in every SAM mode, with 32- and 16-byte cadences;
- HR carries, including the mismatched cases that produce them;
- each frame starting at F × 512 (modes 0-6), and mode 7's F × 512 + 2
  with 42 per line;
- the fetch deadline, through coco_sam's V slot and the SDRAM:
  - the V slot captures the right address;
  - the byte comes back before the DA0 transition that consumes it;
  - this holds for the first visible byte and for both fetch cadences;
- a few representative mode changes: during a line, while HS is low, and
  between frames.

No exhaustive glitch emulation and no compatibility campaign for v1.

### Built (2026-11-30)

- **The modules:**
  - **src/video/coco_vtiming.v** makes DA0, HS and FS as in the table
    above. It takes the master-edge enable and coco_sam's `tau`, and starts
    inside the FS-low band.
  - **src/sam/coco_vcounter.v** is the counter. It takes V2-V0 and F6-F0
    as inputs.

  Both are wired into the machine, inside coco_cpu_sam:
  - V and F come from the SAM's register (`sam_reg[2:0]`, `[9:3]`);
  - the V slot always fetches (`vid_req` high) from the counter;
  - the cadence is an input, `vdg_long`.

  The timing build decodes `vdg_long` from PIA1 PB7-PB4. PB7 is A/G and
  PB6-PB4 are GM2-GM0, per MAME coco.cpp. The 16-byte modes are A/G with
  GM = 000, 001, 011 or 101, per MAME mc6847.cpp.
  sim/cpu_sam now runs with the real counter in place of random video
  addresses, flipping the cadence now and then.
  - Its changed random stream found an NMI latched across a reset
    (mc6809i_en change 5, upstream/PROVENANCE.md).
  - With that fixed: 3 seeds × 64K/32K/16K, 300,000 bus cycles each, all
    PASS.
- **sim/vcounter** (`zsh sim/vcounter/run.sh [frames] [seeds...]`) runs
  both, with coco_sam fetching through tl_sdram's single-access mode and
  the SDRAM model.
  - The CPU side makes RAM and ROM reads and rate changes (slow,
    address-dependent, fast).
  - The frames cycle through:
    - the seven matched modes;
    - SAM mode 5 with a 32-byte video mode (the 48-byte mismatch);
    - mode 7 with each cadence;
    - two "dirty" frames that change V, F and the cadence at random
      E-fall edges, including while HS is low.
  - **The checks:**
    - the counter against an event-written model, every clock;
    - every displayed byte's address against the screen layout (clean
      frames), including the 48-byte and mode-7 progressions and each
      frame's start;
    - the fetch deadline at every DA0 transition on an active line: the
      byte for the presented address came back through the V slot and
      the SDRAM after the address was presented, before the transition,
      with the right data.
    - the timing itself (added after Codex's review found that a
      sequencer with HS falling one cycle late passed, since the other
      checks schedule themselves from the sequencer's own line and cycle).
      A checker counts master edges from one anchor, the first τ3 edge,
      and never reads the sequencer to place anything:
      - it builds the expected HS, FS, DA0, line and cycle and compares
        them with the sequencer every clock;
      - it measures the sequencer's own edges: HS rise to rise 912 master
        edges (228 clocks), HS rise to fall 848 (16 clocks low), FS fall to
        fall 262 lines, FS low 32 lines, FS edges only at HS falling, on
        lines 216 and 248;
      - it counts DA0 transitions per line wherever the cadence held for
        the whole line: 42 (32-byte) or 22 (16-byte) on lines 25-215,
        41 or 21 on line 216 (DA0 stays high into FS low), 1 on line 248
        (the FS release), 0 elsewhere.
  - **Result (2026-11-30):** 2 of 2 seeds PASS, 26 frames each.
    - 126,720 transitions met the deadline: 3,840 first bytes, 32,256 in
      16-byte modes and 94,464 in 32-byte modes.
    - 98,304 layout checks: 12,288 on the 48-byte mismatch and 18,432 in
      mode 7, with 20 frame starts.
    - 151-154 mode changes while HS was low.
    - About 8.5 million fast-rate clocks.
    - No SDRAM model errors.
    - Rerun with the timing checker: the same counts and both seeds PASS,
      plus per seed about 6,550 lines' DA0 counts (2,567-2,756 32-byte
      picture lines, 2,024-2,223 16-byte, 26 FS releases), 6,595 HS
      widths, 25 frame lengths by FS, and the waveform compared every
      clock.
  - **Broken copies caught (8):**
    - HR carry dropped;
    - mode 7 held by HR;
    - VP not resetting the dividers;
    - B4 not held by HR;
    - the /3 output decoded wrong;
    - no edge on a mode switch (caught by the model, on a dirty frame);
    - DA0 not returning to 0 at HS's fall;
    - the 16-byte cadence on the odd cycles.
  - **Broken sequencers caught by the timing checker (10), at 3 frames:**
    HS falling at cycle 54 (Codex's case); the first transition at cycle
    7; the last at cycle 45; FS falling on line 217; FS rising on line
    247; the 16-byte cadence on odd cycles; 263 lines; DA0 one master edge
    early (τA); no return at HS falling; the active band starting at line
    24. The waveform compare catches all 10. With it taken out, the edge
    measurements alone catch 9; the one-edge-early DA0 needs the waveform
    compare, which is the part that checks positions.

## Verify

A targeted scheduler simulation, run against tl_sdram with its two
changes and the SDRAM model. sim/sam_sched does this, against the port
model and (`REAL_SDRAM=1`) against tl_sdram's single-access mode with
the SDRAM model. It checks:
- every rate (slow, address-dependent, full fast) and every transition in
  the table, including the 25-clock case;
- each CPU cycle's E and Q edges on the master clock the table gives;
- each RAM cycle:
  - exactly one access, in the right slot;
  - read data correct and held until E's fall;
  - writes completed;
- the documented switching sequences, with no access missed or
  duplicated across a rate change;
- address-dependent mode in map type 1, with fast RAM cycles;
- the video byte by its deadline;
- refresh at least every 7.8 µs, through pause, hold and speed changes.

The ring and scaler ownership simulation (docs/VIDEO.md) is a separate
check, still pending.

## Board counters (2026-12-01)

src/coco2_top.v counts, per video frame (FS falling to FS falling): E
cycles, IRQ and FIRQ edges, with the minimum and maximum since a reset
(write 0xC0F), the SAM's rate bits and a frame count, at core registers
0xC00-0xC0B (layout in the top's comment). Read them with the S3's
`GET /api/creg?addr=0xC00&n=12`: reading 0xC00 takes a snapshot of all
twelve bytes and the rest read the snapshot, so one block read is one
moment (Codex review: byte-by-byte reads could mix two frames). The route
only reads 0xC00-0xCFF, the debug range: a read elsewhere can have effects
(USB 0x024 clears the latched presses). At the slow rate a frame is 14,934 E
cycles; BASIC and Daggorath both measured exactly that on the board.
