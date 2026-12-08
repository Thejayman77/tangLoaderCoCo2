# Video, clocks and who owns the picture

Current V1 timing and ring-phase contract updated 2026-12-07. Later dated
sections preserve the renderer/scaler design history and its original test
results; their old timing figures are superseded by the V1 sections.

Sources for the machine's timing: the MC6847 datasheet; MAME
`src/devices/video/mc6847.cpp` and `src/mame/trs/coco12.cpp` at commit
`6a8836165eec6a16f29fcb7e78b88a91a881654d` (BSD-3-Clause); and the Color
Computer 2 NTSC service manual.

## The machine's timing is fixed

- **Master clock** 14.318181 MHz (4 x the NTSC color subcarrier). The SAM
  makes the rest from it:
  - the video chip's clock, master / 4 = 3.579545 MHz;
  - the CPU's E clock, master / 16 = 0.894886 MHz, or twice that in the SAM's
    fast modes.
- **Video chip line:** 228 of its clocks (63.696 us), so 456 dots at
  master / 2. 372 dots are visible: 256 picture plus 58 border on each side.
  The datasheet says 227.5 clocks. MAME's notes say 228 was measured, and a
  cartridge's timing loop depends on it (coco_cart:drgnfire).
- **Frame:** 262 lines, 243 of them visible (25 border, 192 picture, 26
  border). That is 262 x 228 = 59,736 video-chip clocks, **59.922751 Hz**.

Software cannot change any of this. Unlike the 2600, the CoCo has no
program-controlled sync: every frame of every program is 262 lines.

## V1 display mode: 1502 x 640, 59.920107 Hz

Updated 2026-12-07 for the enclosure's native 1024x600 HDMI panel. The
previous 1538x625 mode is superseded. The pixel clock remains 57.6 MHz;
active pixels remain 1024x600. Horizontal sync is low at x1184..1319.
Vertical sync is high from (1184,602) through (1183,608), with both edges
aligned to horizontal sync's leading edge and the same output latency.

One screen frame per CoCo frame, without frame repeats or drops. The machine
is locked to this output rate: about -44.1 ppm against 59.922751 Hz
(0.0044% slow), compared with the old mode's -12.9 ppm.

## Clocks

The machine, SDRAM, picture ring and scaler share the 57.6 MHz pixel domain.
The master-edge accumulator adds 7,467 and subtracts 30,040 on overflow.
That produces exactly 238,944 master edges (262 x 228 x 4) for every
961,280 pixel clocks (1502 x 640). Master edges occur every four or five
pixel clocks. The 6809 and SAM use enables; video has no clock crossing.

Startup uses the shared independent 27 MHz lock qualifier and coordinated
pixel/48 MHz resets documented in tangLoader's docs/CLOCK_RESET.md. The
clock divider waits for qualification. Both input handoff domains, hotkeys
and the shell menu latch receive explicit resets. Video timing and its
phase counters continue together while the machine is held or paused.

## Two halves: the machine and its video

The machine is split for the purpose of pause and hold:

| part | runs during pause | runs during hold (loading) |
|---|---|---|
| video timing (video chip counters, SAM video address counter, sync) | **yes** | **yes** |
| CPU, PIAs, SAM register writes, sound, cartridge | no | held in reset; the clock runs (reset needs it) |

**The video timing never stops.** It starts when the FPGA is configured,
at a fixed position against the screen ("Phase" below), and runs until the
core is replaced. Hold, reset, pause and resume never move it, so the
picture stays locked to the screen for the whole session and nothing ever
needs aligning again.

- **Pause** (in-game menu): the CPU stops, so RAM and the mode bits (SAM
  V0-V2 and F0-F6, PIA1 PB3-PB7) stop changing. The video chip keeps
  drawing the same picture from RAM, and it shows under the menu without a
  frame buffer.
  - A program that changes modes in the middle of a frame (a raster
    effect) shows only the modes as they were at the pause while paused.
- **This is a compatibility tradeoff, not exact pause behavior.** The
  video keeps running while the CPU waits, so after resume the CPU carries
  on at a different raster position than where it stopped. The real
  machine never paused, so there is nothing exact to match.
  - Software that counts its own cycles against the raster (from the last
    HS or FS interrupt) may draw one wrong frame, or more, after resume.
  - The video chip's sync goes to PIA0 CA1/CB1, and the frozen PIAs miss
    those edges while paused.
  - **Verify** on representative software: a raster-timed cartridge
    (coco_cart:drgnfire, from the timing note above) and BASIC programs
    that wait on the vertical sync, paused and resumed repeatedly. The
    picture and the program must recover. If one doesn't, the alternative
    is a full frame buffer for the pause picture, which costs memory.
  - Save states are not designed yet. This document does not claim the
    running video suits them; they get their own design (last).
- **Hold:** the screen shows black from hold until the first full frame
  after release. That covers the cleared RAM (docs/LOADING.md) and BASIC's
  start-up.
- **CPU speed modes** (the SAM's R1/R0 bits, set by software):
  - slow, everything at 0.89 MHz (the default);
  - address-dependent (R0), where ROM and cartridge accesses run fast and
    RAM stays slow, so the video chip keeps its cycles;
  - full fast (R1), every access fast.

  On a real CoCo 2, full fast takes the video chip's (and refresh's) cycles
  away, and the picture breaks up while it is on.

  **Decided (2026-11-29):** the core keeps the speed as
  programs see it, but the picture stays correct in every mode. This is a
  documented difference from the hardware, with no menu option. MAME's SAM
  says its CPU-rate behavior is approximate and that it doesn't emulate the
  lost video and refresh cycles. So it is no reference for fast-mode
  timing; the MC6883 datasheet is.

## Who owns the picture: a ring of lines, no frame buffers

Because the rates are locked and every frame is 262 lines, the screen can
show each CoCo line a fixed short time after the video chip draws it.

- **Capture window:** 320 x 240 dots, the 256 x 192 picture with 32 dots of
  border left and right and 24 lines above and below. It is fixed, because
  the video chip's geometry is fixed. No automatic positioning is needed,
  unlike the 2600.
- **Ring:** the last 48 window lines, in BSRAM. The video chip writes line
  k into slot k mod 48. The scaler reads it.
- **Ownership by time, not by flags.** The writer's position is fixed
  against the screen's for the whole session. So the rule "the reader
  never reads a line before it is complete, and the writer never overwrites
  a line still to be read" holds by construction, given one constant (the
  phase, below). It is checked by arithmetic here and by an assertion in
  simulation.
- **Pixels:** the video chip's color index, one per dot. **Decision** at
  build time: 4 bits (the chip's 12 colors) or 8 bits (room for artifact
  colors, below). The budget counts 8.

### Phase

Let **delta** be the time from the end of window line 0 being written to
the start of screen line 0.

The current screen starts at line **474**, x0; the machine's video timing
retains its configured starting state. Each screen line is 26.076389 us;
each CoCo line is 63.699109 us. Relative to the writer, the default 2x
reader advances 11.546331 us per source row, while 2.5x advances later by
1.491863 us per source row. This differs from the old 625-line mode and
requires rechecking the phase, rather than retaining its old margins.

The conservative whole-frame schedule test checks completed rows, ring
reuse and common source-frame ownership. It is supplemented by the actual
`coco_scaler` read pipeline: tags follow every copied byte into its line
buffers, and every displayed row must have the expected source row/frame.
Mode requests change mid-frame and latch at line 600; both 2x and 2.5x
vertical scales are covered. The test also counts exactly 238,944 master
edges between output frame boundaries. Current numerical results are
recorded in the V1 validation entry below; older results later in this
file describe their historical builds.

- One phase works for every scaling mode, but that alone doesn't make a
  change mid-frame safe. The scaler's two-row line buffers hold rows
  already fetched for the old mode. So **picture options (0xB00) are
  latched at the screen's vertical blank (line 600)**: each screen frame is
  scaled by one mode from start to finish, and its prefetches belong to
  that mode. A change written by the S3 shows on the next frame.
- **Verify** with a simulation over many whole frames, using the scaler's
  real prefetch timing (each line's next row fetched one screen line
  ahead), the ring's wrap, the CoCo frame's wrap against the screen's, and
  picture options changed at random points, including mid-frame:
  - no read of a ring line before it is complete;
  - no write into a slot whose line is still to be read, including rows
    already in the scaler's line buffers;
  - each screen frame drawn in one mode.

### Latency

The 48-line ring retains sub-frame display latency. The historical latency
figures below the original design do not characterize the revised phase;
use the current simulation margins for buffer safety.

## Scaling and aspect

The in-game menu's Picture names these 8:7, 4:3 and Stretch.
- **8:7** (default): 2x across and down, so the window becomes 640 x 480,
  centered. The picture is 512 x 384, close to its shape on a TV.
- **4:3** (0xB00 bit 0; "Fill" in earlier notes): 2.5x, 800 x 600.
  **Stretch** (bit 2): 3.2x across, 1024 x 600.
- **Smooth / Sharp** (bit 1) and **Hide overscan** (bit 3) work as on the
  Atari. Hide overscan blanks the border part of the window.
- **Framework first.** The Atari's scaler and blend (tangLoaderAtari2600
  src/a26_video.v and a26_blend.v: four samples a clock, area-weighted
  blend, tests 5-7) are what this core needs, at a different source size.
  - Only the scaling pieces move into the platform as `fabric/video`
    blocks, with the source size and scale table as parameters: the
    position and sample addressing, the four-sample blend, and the
    two-row line buffers.
  - The Atari's frame buffers, buffer roles and state-preview machinery
    stay in the Atari repo.
  - **Verify:** the Atari core is rebuilt on the extracted blocks and
    passes its own video tests 5-7, and a board check, unchanged.
- The scaler reads the ring into its own two-row line buffers. That part
  of the Atari's design is reused, only fed from the ring instead of SDRAM.

## Artifact colors

In the 256-dot two-color modes (PMODE 4, used by many games), NTSC turns
pairs of dots into red and blue. The phase depends on the machine's
power-up, and games ask the player to press a key until the screen shows
the right colors.

- **Decided (2026-11-29):** a core option
  `Artifacts=Red,Blue,Off`.
  - The default is Red, the first value: one consistent phase, always on.
  - Red and Blue swap which dot patterns give red and which give blue.
  - A change shows at once (the next frame), so the player can pick the
    look the game intends.
  - No per-game Auto. There is no way to detect the phase, and per-game
    options only apply on restart. Remembering a phase per cartridge can
    come later if switching gets tiresome.
- The colors come from the dot pattern. They are computed between the
  video chip and the ring, which is why the budget allows 8-bit pixels.
  Source for the colors: MAME's artifacting (BSD-3, same commit), recorded
  when written.

## The renderer (design for review, 2026-11-30)

The video chip's picture side: from the fetched bytes, the DA0
transitions and the mode pins to one color index per dot, written into
the ring. The timing and the address counter are built
(docs/SAM_TIMING.md). The scaler and the output palette are separate,
covered in "Scaling and aspect" above.

Sources: MAME mc6847.cpp and mc6847.h (BSD-3-Clause, Nathan Woods, the
same commit), and coco.cpp's pin list. The CoCo 2 (not the 2B) uses the
plain MC6847, not the T1, so there is no lowercase.

### Inputs

- **The byte:** coco_sam's V-slot byte (`vid_valid`, `vid_q`). The
  renderer keeps the last one. At each DA0 transition, it is the byte for
  the address being replaced. sim/vcounter checks that this byte arrives
  in time on every picture line.
- **Timing:** DA0, HS, FS, line and cycle from coco_vtiming, and the
  master edges.
- **Mode pins** (PIA1 port B, MAME coco.cpp):
  - PB7 is A/G.
  - PB6-PB4 are GM2-GM0. PB4 is also INT/EXT.
  - PB3 is CSS.
- **Per byte, in the alphanumeric modes:** data bit 7 is A/S and bit 6 is
  INV. MAME's coco12_m.cpp `sam_read()` drives them from the byte, and the
  same file has PB4 driving both GM0 and INT/EXT (found by Codex,
  2026-11-30).

### Dots and positions

- One dot every 2 master edges: 456 a line, dot 0 at HS rising.
- DA0's transition in cycle c is at dot 8c + 4. The first, cycle 6, is
  dot 52.
- **Latching.** At each transition on a picture line, the renderer takes
  two things:
  - the byte;
  - the mode pins, so a mode change takes effect at the next byte, at a
    4-clock position as in MAME.
- **Showing.** A byte is shown from its transition until the next
  transition, at the pixel width of the mode latched with it (8 dots for
  a 32-byte mode's byte, 16 for a 16-byte mode's).
  - If its bits run out before the next transition, which can happen
    only when the cadence changes inside the line, the rest shows its
    mode's off color.
- **The picture is dots 52-307, always.** It is a fixed window, not a
  count of bytes, so it still holds when byte widths change inside a
  line. Dots outside it are border.
  - On a line in one mode, this is the first 32 or 16 bytes. The 10 or 6
    after them are latched but not shown.
- **Capture window:** dots 20-339, so 32 border dots on each side, and
  lines 1-240, as window lines 0-239: 24 border lines, picture lines
  25-216, 24 border lines.
- **Rows:** the text and semigraphics row is (line - 25) mod 12, as in
  MAME. Each frame starts at row 0. This is a selected v1 timing.

### Colors (indices 0-15)

The table below gives the indices; the RGB behind them is one of two
palettes, by the core option `Colors=Vivid,MAME` (below, "Colors: Vivid
and MAME").

| Mode | Dot color |
|---|---|
| CG1, CG2, CG3, CG6 (A/G = 1, GM0 = 0) | 2 bits per pixel: CSS × 4 + the pair (0-3 or 4-7) |
| RG1, RG2, RG3, RG6 (A/G = 1, GM0 = 1) | 1 bit per pixel: on is 9 (green) or 11 (buff) by CSS; off is 8 or 10 (black) |
| Alphanumeric | glyph dot: on is 13 or 15, off is 12 or 14 (bright and dark green, or bright and dark orange, by CSS); INV inverts the glyph |
| Semigraphics 4 (A/S = 1, INT/EXT = 0) | elements are bits 3-0, two columns of 4 dots and two rows of 6 lines; on is bits 6-4 (0-7), off is 8 (black) |
| Semigraphics 6 (A/S = 1, INT/EXT = 1) | elements are bits 5-0, two columns and three rows of 4 lines; on is CSS × 4 + bits 7-6, off is 8 |
| Border | graphics: 0 (green) or 4 (buff) by CSS; alphanumeric and semigraphics: 8 (black) |

- **Pixel width,** in dots: CG1 is 4. RG6 is 1. All the others are 2.
- **The border's mode:** the border takes its color from the mode pins
  at that dot. MAME uses the line's first and last bytes' modes; the two
  differ only when the mode changes inside a line. This is a selected v1
  behavior.
- **Alphanumeric with INT/EXT = 1** (GM0 set in an alphanumeric mode,
  A/S = 0): the chip expects an external character ROM, and the CoCo has
  none. As MAME does it:
  - every row of the character shows the same 8-dot pattern, data & $7F,
    complemented when INV is set;
  - the colors are the text colors.

### Artifact colors (RG6 only)

- MAME's method: each pair of dots is colored from a 6-dot window around
  it (dots x-2 to x+3), through a 128-pattern correction table, into 16
  colors. The colors are mixed from black and the foreground by a factor
  table.
- **Pairs:** even dots, so the picture's first pair is dots 52-53. Only
  pairs whose own dots are RG6 picture dots are recolored.
- **Window samples:** every dot of the line, picture or border, can be a
  sample. A dot is "set" when its color has the same RGB as the RG6
  foreground for that dot's own CSS, as MAME's `is_set` compares colors.
  - So with CSS = 0, border green (0) counts as set, and so do RG6's
    green (9) and the alphanumeric bright green (13). All three are the
    same color.
  - Each sample uses its own CSS, so a CSS change inside the line is
    handled per dot.
- **No leak between lines:** the window stops at the line's ends. A
  sample before dot 0 or after dot 455 is not set.
- **Latency:** the window needs dots up to x+3, so ring writes are
  delayed by a fixed number of dots. Each dot carries its window
  position, line, valid flag, own color, CSS and RG6 flag through the
  delay.
- The Red/Blue option swaps the phase (MAME's `^ (m_artifacting & 1)`).
  Off shows plain RG6.
  - **Latched per frame:** the renderer takes the option at line 0, dot
    0, after the window's last line and before its first. So a change
    shows from the next frame, as "Artifact colors" above promises. CSS
    and the mode pins stay live, because software drives them.
  - **Red is MAME's "Standard"** (its default, `m_artifacting & 1` = 1).
    With CSS = 1, lit even dots come out orange-red (`bf7c16`) and lit
    odd dots blue (`267cad`). Blue is MAME's "Reverse".
- **Built as tables,** generated by a script from MAME's tables and
  formula, with the attribution recorded, so no arithmetic in the FPGA.
  - The tables run from the 6-bit window, CSS and the phase to two dot
    colors.
  - Their colors get palette indices 16 and up. That is why pixels are 8
    bits.

### The character font

**Decided (2026-11-30): option (b),** our own font, built in. MAME
has no font in its source: it loads a dump of the chip's internal ROM
(`mc6847_charset.bin`, 280 bytes), and no such dump is at hand.
- 64 characters in the chip's code order (MAME's `characters 64-95 mirror
  0-31` is beyond the 6-bit code). 5 × 7 glyphs in an 8 × 12 cell, on
  rows 3-9 as in MAME's layout, drawn for this core.
- INV inverts the whole cell, blank rows and columns included, as on the
  chip.
- A loadable dump that overrides it is deferred (Codex). The table layout
  allows one later.

### Ring, phase and blanking

- **Ring writes:** window dot x goes to ring slot (window line mod 48) at
  x. One write every 2 master edges.
- **Phase:** delta = 1,100 us, from "Phase" above. It comes from the
  starting state alone. Both counters start together at configuration,
  and the master-edge pattern is fixed, so no alignment logic is needed.
  - coco_vtiming keeps its start (line 216, cycle 56). Its HS, FS and DA0
    starting levels are correct only for that spot, so moving it would
    mean working out new levels too.
  - The screen counter's starting position is the free constant, set
    for delta. The renderer's and the artifact window's fixed latency
    count in delta.
  - **Worked out (2026-11-30)** from the actual start, by stepping the
    master-edge counter from configuration:
    - The first τ3 edge is the 3rd master edge, which starts line 217.
      Line 1 starts 46 lines later.
    - Window line 0 (CoCo line 1, through dot 339) is finished at pixel
      clock 171,513, plus 8 clocks per dot of renderer latency.
    - The screen counter starts at **line 472, column 0**, so screen
      line 0 starts at pixel clock 153 × 1,538 = 235,314.
    - That gives **delta = 1,107.7 us** with no latency, and 1,106.0 us
      with 12 dots. It meets "Phase": at least 986 us, and a largest gap
      of about 42.5 CoCo lines inside the 48-line ring.
  - Checked again in simulation by the ring assertions under **Verify**
    in "Phase".
- **Black until the ring is valid:** the screen shows black until the
  rows the scaler needs have been written. That is the first screen frame
  that starts after a full CoCo frame has gone into the ring since
  configuration, or since hold was released. The blank flag changes only
  at a screen frame's start.
- **Pause:** the renderer keeps running, like the timing.

### Tests (v1)

- **sim/renderer:** the real timing, counter, SAM and SDRAM model, with
  RAM preloaded and the mode set per frame. The ring's content is
  compared with an independent model of the window image, written from
  the table above. Per frame:
  - every graphics mode, and both CSS values;
  - alphanumeric with INV;
  - semigraphics 4 and 6;
  - the border;
  - artifacts Red, Blue and Off, including a byte boundary inside the
    6-dot window;
  - the first and last picture dots (52 and 307) and their border
    neighbors;
  - one frame with a mode change inside a line, at a byte boundary.
- **The ring and phase assertions** from "Phase" above, over many frames,
  with options changed at random.
- No exhaustive mode-switch campaign, as with the counter.

### Built (2026-11-30)

- **src/video/coco_vdg.v:** the renderer.
  - Each dot is handled on the clock after its master edge, in stages
    one clock apart.
  - Ring writes come 3 dots plus 4 clocks after each dot.
- **tools/video/gen_tables.py:** writes the three tables in src/video:
  - coco_palette.hex: 80 colors, MAME's 16 plus 64 artifact colors
    (since 2026-12-01 two palettes of 80: "Colors: Vivid and MAME");
  - coco_artifact.hex: 64 windows to two dot colors;
  - coco_font.hex: our own font, 64 characters × 16 rows.

  The palette and artifact numbers are MAME's, with its BSD-3-Clause
  notice in the script.
- **sim/renderer** (`zsh sim/renderer/run.sh [frames] [seeds...]`): the
  real timing, counter, SAM and SDRAM model, with the model described
  under "Tests" (RGB, artifacts by MAME's real-valued formula and its own
  copy of MAME's tables).
  - **Result:** 2 of 2 seeds PASS, 14 frames each. Per seed:
    - 1,075,200 window dots match, each window position written exactly
      once;
    - 13,440 checks at the picture's edges and 19,520 dots in the
      mid-line frame;
    - 69,824 artifact pairs, with all 64 windows seen;
    - `ring_valid` through the blank pulse;
    - the artifact option changed from Red to Blue at line 100 of frame
      10: frame 10 stays Red, and frame 11 is Blue from that change alone
      (its setup doesn't write the option);
    - no SDRAM model errors.
  - **Broken renderers caught (12), each in the frame meant for it:**
    - the artifact option read live instead of latched per frame (Codex,
      2026-11-30: frame 10, line 100);
    - semigraphics 4's columns swapped;
    - semigraphics 6 ignoring CSS;
    - the artifact phase swapped;
    - green border not counting as set (an artifact frame);
    - the picture starting at dot 53;
    - CG1 at 2 dots a pixel;
    - the text row starting at line 26;
    - inverse not applied to stripes;
    - blank not clearing `ring_valid`;
    - the artifact window one dot off;
    - the border from latched instead of live pins (the mid-line frame).
- **sim/ringphase** (`zsh sim/ringphase/run.sh [screen frames]
  [seeds...]`): the real writer, from configuration, against the read
  schedule in "Phase".
  - Each line needs rows k and k + 1, fetched one screen line ahead, in
    default or Fill picked at random per screen frame.
  - The screen counter starts at line 472.
  - **Checks:** each row is complete when fetched, isn't overwritten
    before it is shown, and every row of a screen frame comes from one
    CoCo frame.
  - **Result:** 2 of 2 seeds PASS, 40 screen frames each, about 21,000
    screen lines each.
    - The smallest margin from a row being finished to its fetch is
      169 us, more than the one CoCo line (64 us) "Phase" asks for.
  - **Fails as it should:** starting the screen at line 490 makes a row
    be fetched unfinished, and starting it at 440 makes the reader find
    an older row in the slot.
  - The reader is the schedule, not the scaler's code. The scaler is
    still to be extracted from the Atari core ("Scaling and aspect"), and
    this check is to be rerun against it then.
- **experiments/timing:** the renderer replaces the picture stand-in. In
  that build:
  - the ring is written from coco_vdg;
  - the screen counter starts at line 472;
  - the screen is black until `ring_valid`, latched with the options at
    line 600;
  - the palette comes from coco_palette.hex.

  **Result** (rebuilt with the latched artifact option): timing met with
  no new exceptions. 9,172 LUTs (45%), 2,693 registers, 34 of 46 BSRAM;
  the font takes the stand-in character ROM's block. The renderer's worst
  path is 6.5 ns, with +10.9 ns slack.

## Sound

Not part of this review. The 6-bit DAC, 1-bit sound and the analog mux go
through the same box filter and toggle handshake as the Atari's (its
docs/VIDEO.md "Sound"). That needs a short design of its own, along with
the joystick comparator, which shares the DAC.

## Built: the scaler and the output stage (2026-12-01)

The first board run of BASIC (2026-12-01) showed the text with a shadow,
lines at the window's edges, and garbled text at 4:3 and Stretch. The
scaler had never been simulated. It is now its own module with two tests.

- **src/video/coco_scaler.v:** the ring to the screen, as "Scaling and
  aspect" above. Fixed:
  - the next column's share was the DDA's phase instead of the area past
    the column's end, so 8:7 half-blended every second column (the
    shadow);
  - the share and the on signal ran one pixel behind the colors (the
    right edge's line; the 4:3 and Stretch text);
  - rows 0 and 1 of each frame were never fetched (a stale ring line at
    the top); they are fetched on the two lines before the window;
  - the first column read a value left from the line before (the left
    edge's line);
  - Stretch's window start (x0 = 0) never matched the wrapped counter, and
    its first pixels saw the previous row (the row now steps 4 clocks
    before the line ends);
  - the line buffers were declared 1,280 bytes for 2,048 addresses.
  Its output for screen pixel (x, y) comes when hx == x + LAT (4).
- **src/video/coco_dviout.v:** the menu window over the picture and
  DE/HS/VS, on one contract: everything reaches the DVI inputs when
  hx == x + 5. The sync delays had stayed at 9 clocks and the menu
  window's coordinate at 6 (Codex review: Stretch lost its first 4
  pixels and showed 4 black ones at the right).
- **sim/scaler** (`zsh sim/scaler/run.sh`): every screen pixel of a frame
  in 8:7, 4:3 and Stretch, smooth and sharp, against a model computed from
  the pixel's position (column and row it starts in, the share by area in
  quarters, the 2.5x middle line half and half); the window exactly where
  it should be and black outside; the delay equal to LAT. The ring is
  refilled before each frame, so a row not fetched shows. Catches each of
  the bugs above when put back.
- **sim/dviout** (`zsh sim/dviout/run.sh`): the same at the DVI inputs,
  counted from DE: 1024 pixels on each of 600 lines, both edges, HS at
  1184-1319 and VS on lines 603-608 against the same count, and the menu
  window exactly over x 256-767 and its rows with the dimmed picture
  beside it. Catches the old sync and menu-window delays.
- Gowin: timing met, 9,936 LUTs, 3,220 registers, 34/46 BSRAM.

## Colors: Vivid and MAME (2026-12-01)

Visual comparison: the CoCo 2 cores looked washed out next to XRoar. Measured, it is
the palette, not composite simulation: XRoar 1.13.1 on its defaults
draws ordinary colors from a palette (TV input S-video) and artifacts
with its 5-bit LUT, and MAME's palette is darker and greyer.

- **Measured:** screenshots XRoar saved itself (File, Screenshot to PNG:
  the exact pixels, no display profile), machine `coco2bus`, no config,
  of three test screens: the eight colors as blocks with green
  text and inverse text; the same text in orange (CSS 1); and PMODE 4 with
  every byte value as a block, in both artifact phases and with artifacts
  off. The programs and screenshots were scratch files, not kept.

  | Index | MAME | Vivid (XRoar) |
  |---|---|---|
  | 0-7 | 30d200 c1e500 4c3ab4 9a3236 bfc8ad 41af71 c84ef0 d47f00 | 2ebc24 ffff97 2c2581 831a37 ffffff 2ead73 ff5aff ff703b |
  | 8, 10 (black) | 263016 | 000000 |
  | 9, 11 | 30d200, bfc8ad | 2ebc24, ffffff |
  | 12, 13 (text green) | 007c00, 30d200 | 001f00, 2ebc24 |
  | 14, 15 (text orange) | 6b2700, ffb700 | 440700, ff703b |

  XRoar's two-color black with artifacts off is 0d0d0d; its artifact
  modes and every other black are 000000, used for both here.
- **Artifacts:** XRoar's 16 artifact colors are MAME's 16 (MAME's
  factors x 255); MAME blends them between its black and buff (263016,
  bfc8ad), XRoar between 000000 and ffffff. Our renderer's rule (MAME's
  6-dot window and correction table) with Vivid's ends gives XRoar's
  screenshot on all 23,808 dots of the test screen: Red is XRoar's first
  phase, Blue its second, no differences. So only the palette changes.
- **Our own conversion** from the MC6847 data sheet's output levels
  (luma and the two chroma voltages, NTSC 1953 primaries to sRGB with
  gamma, a 90 or 100 degree chroma encoder) came within about 15 levels
  per channel but not closer; the measured colors are used.
- **Hardware:** coco_palette.hex is 256 entries, Vivid at 0-79 and MAME
  at 128-207, read by coco_scaler at {pal_sel, index}. The option
  (`opt[15:12]`, default Vivid) is latched with the picture options at
  the screen's vertical blank, so a frame never mixes palettes. The
  renderer is unchanged.
- **Tests:** sim/renderer checks the renderer's indices through the MAME
  half as before, and every Vivid entry against XRoar's 16 colors and the
  artifact formula between Vivid's ends (a changed entry fails).
  sim/scaler adds frames with Colors=MAME (4:3 blended and 8:7) and back
  to Vivid; a scaler that ignores pal_sel fails every pixel of those
  frames. sim/dviout passes unchanged.
- Gowin: timing met, 11,428 LUTs (about 1,000 for the second palette's
  four read copies), 3,659 registers, 34/46 BSRAM.


## V1 native-panel validation (2026-12-07)

Candidate: 1502x640, initial screen line 474, ratio 7467/30040. The native
Gowin build passes every setup/hold endpoint (14 clock/check pairs), using
34/46 BSRAM; pclk Fmax is 58.855 MHz for a 57.6 MHz requirement.

The conservative ring schedule has a 77.7 us minimum completion-to-fetch
margin. The actual scaler pipeline has a 69.5 us minimum margin in both
20-frame runs, exceeding one 63.699 us CoCo line. Every copied byte
and displayed row is tagged with source row/frame; mixed frames and reads
of unfinished/overwritten rows fail. Moving the start to line 500 or 450
is caught by this check. The master-enable count is also checked per frame.
Final run logs, image identity and hardware acceptance are recorded in
`tangLoader/release/audit/coco-native-reset-20261207.json`.
