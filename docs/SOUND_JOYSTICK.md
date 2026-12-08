# Sound and joysticks

These two go together because they share the 6-bit DAC and the analog
selector. Both are built: src/coco_sound.v and src/coco_joy.v, wired into
the machine in experiments/timing (see "Built" below). Parts 1 and 2 are
the design as written before building; where they differ, "Decisions" and
"Built" are current.

Sources:
- MAME's coco.cpp, coco12.cpp and coco.h (BSD-3-Clause, Nathan Woods),
  read at master `86b2e6867f9d3e618eedc6779b034cdad757f817` (2026-12-01).
  The files' last changes before that: coco.cpp `0181d85e2d82`, coco12.cpp
  `518bb5e53379`, coco.h `2d757ef6ebdb`. The behavior is taken from these;
  no code is copied.
- The Atari core's sound path (tangLoaderAtari2600 docs/VIDEO.md "Sound"),
  which this reuses.

## How the CoCo 2 does it (MAME)

- **The DAC:** PIA1 PA2-PA7, a 6-bit value. Software writes it for sound,
  for the cassette output and to measure the joysticks.
- **The selector** (an MC14529 analog mux) has two halves that share the
  same two select lines, PIA0 CA2 (bit 0) and PIA0 CB2 (bit 1):

  | select (CB2, CA2) | joystick input | sound source |
  |---|---|---|
  | 00 | right stick, X | the DAC |
  | 01 | right stick, Y | cassette in |
  | 10 | left stick, X | cartridge sound |
  | 11 | left stick, Y | nothing (ground) |

- **Sound enable:** PIA1 CB2. The sound half of the selector is off while
  it is low. CB2 is an input at reset, so sound starts off.
- **1-bit sound:** PIA1 PB1, mixed straight into the output and never
  through the selector. MAME gives the DAC-through-selector path and the
  1-bit path the same weight (0.25 each).
- **The comparator:** PIA0 PA7 reads 1 when the selected joystick value is
  at or above the DAC value (`joy >= dac`, both 6-bit). Software finds a
  stick's position by trying DAC values; BASIC's JOYSTK does this.
- **Fire buttons:** right stick on PA0, left stick on PA1, the keyboard's
  row lines. coco_kbd already has the input (its `fire`), tied off for now.
- **Cassette motor:** PIA1 CA2. No sound effect.

## Part 1: sound (this repo)

- **The mix**, in the pixel-clock domain, on every clock:
  `snd = (SNDEN && select == 00 ? dac : 0) + (PB1 ? 63 : 0)`, giving 0-126.
  - Cassette in (01) and cartridge sound (10) are silent in v1: there are
    no tapes, and no v1 cartridge makes sound.
  - The select lines come from PIA0's CA2/CB2 outputs, and SNDEN from
    PIA1's CB2 output. None of these is wired today.
  - The PIA's CA2/CB2 output modes: Skibo's PIA drives the line low for
    control bits 110 and high otherwise. The MC6821 drives it low for 110
    and high for 111, the manual mode the CoCo's software uses. Its
    handshake and pulse modes aren't used on these lines, so this is
    accurate enough for v1. I'll check it against the datasheet table when
    building.
- **Into the platform:** the Atari's method.
  - A box filter over each output sample's period.
  - A toggle handshake to tl_audio_out (46.875 kHz), so a sample is never
    made from two half-updated values.
  - On pause the last level holds.
- **DC:** the CoCo's sound was AC-coupled into the TV. The mix here is
  never negative, and it jumps whenever software switches SNDEN or the
  selector, or leaves the DAC at some resting value. I'd add a simple DC
  blocker, a first-order high-pass at a few Hz, in front of the platform
  block. Its job is to keep the speaker amplifier from sitting on a large
  offset. It also turns those jumps into short clicks instead of steps,
  which is what a TV did.
- **Tests:**
  - A sim drives DAC writes, 1-bit toggles, SNDEN and select changes. It
    checks the mix, that cassette/cartridge/ground are silent, that no
    sample mixes two values, the box filter's average, and the DC
    blocker's settling.
  - Then on the board: BASIC's `SOUND` and `PLAY`, which use the DAC, and
    a 1-bit tone from a short program.

## Part 2: joysticks

### Platform (../tangLoader): pad words without keyboards

Decided: keyboard keys never reach the joysticks, as on the original. But
the platform's pad words include keyboard slots (arrows, Space, Enter...).
- **Proposal:** tl_usb also outputs `jpad1`/`jpad2`, the same OR of slots
  as `pad1`/`pad2` but leaving out slots marked keyboard (+0x00 bit 2,
  already there). tl_usb_port crosses them into the core's clock like the
  pads.
- Nothing else changes. The hotkeys and the menu keep using `pad1`/`pad2`,
  so F12 still opens the menu.
- The USB sim gets a check that a keyboard slot changes `pad1` but not
  `jpad1`.

### The core

- **Which pad is which stick:** player 1's pad is the right joystick, and
  player 2's is the left. MAME has the same default ("P1 Right Controller
  Port"), and most one-player CoCo games read the right stick.
- **Fire:** A, and B too. A CoCo 2 stick has one button.
- **The comparator:** `PA7 = joy[select] >= dac`, registered, using the
  DAC value and select lines as they are now. The real comparator needs
  microseconds to settle after a DAC write; software allows for that, so
  a 1-clock answer is safe.
- **Menu rule:** as the keyboard. While the menu is open the sticks read
  centered with no fire, and they stay that way after Resume until the pad
  is released.
- **Tests:**
  - A sim runs BASIC's search, stepping the DAC and reading PA7. It checks
    every select, the centered and full positions, fire on PA0/PA1, and
    the menu rule.
  - Then on the board: `PRINT JOYSTK(0)` and the others, and a game.

## Decisions (design review, 2026-12-01)

1. **Snap** for v1. Centered at 32; left and up give 0, right and down 63;
   opposite directions cancel to 32. No option. Glide and real analog
   values are for later.
2. **DC blocker: yes.** Run it after the box filter, once per sample, with
   a coefficient of 1 - 1/2048 (about 3.6 Hz at 46.875 kHz). Signed
   arithmetic, with fractional state and defined scaling and headroom.
3. **Fire on A or B.** Both work the same single button.
4. **CA2/CB2 set as inputs.** The PIA drives `cb2_out` high in input mode.
   Wired straight to SNDEN, that would turn sound on at reset. The PIA copy
   now brings out its output enables, and a CA2/CB2 set as an input counts
   as 0. That gives SNDEN off at reset, as MAME has it, and selector 0
   (my assumption; MAME's mux starts there). Port pins set as inputs count
   as 1, both the DAC bits and PB1: port A has pull-ups, and MAME's port
   outputs read inputs as high. The DC blocker makes either level silent.
5. **Pause freezes the machine's sound level, not the audio path.** The
   averaging, the transfer and the DC blocker keep running, so a held level
   decays to silence.
6. **Silent sources silence only the selected path.** PB1 still sounds with
   cassette, cartridge or ground selected, and with SNDEN low.
7. **The menu hold is per player.** One pad still held doesn't keep the
   other stick from coming back.
8. **Platform test:** keyboard and gamepad slots together, plus disable and
   detach. The hotkey words stay as they are.

## Built (2026-12-01)

**Platform (../tangLoader):**
- tl_usb and tl_usb_port output `jpad1`/`jpad2`. Documented in USB.md
  ("Pads without keyboards") and CORE_PROTOCOL.md.
- fabric/usb/sim passes at both speeds. Its tests:
  - a keyboard slot is in `pad1` and not `jpad1`;
  - with a gamepad slot and a keyboard slot on player 1 together, `pad1`
    has both and `jpad1` only the gamepad;
  - disabling the gamepad clears `jpad1` and leaves the keyboard in `pad1`;
  - a slot moved to player 2 as a pad shows in `jpad2`;
  - a detach clears both.
- 2 mutants are caught (keyboard slots 2 and 3 let into `jpad1`).
- Two mutants survive, and that's expected:
  - slot 0's keyboard check, because the test doesn't use slot 0;
  - the enable check, because a disabled slot's pad is already zero.

**CoCo:**
- **src/coco_joy.v** (sim/joystick):
  - BASIC's JOYSTK search over all 64 DAC values for every selector
    setting;
  - all 16 direction combinations on each player, then both together with
    buttons;
  - fire on A or B, right on PA0 and left on PA1;
  - the menu, with each player released on its own;
  - 10,496 comparator reads. 6 mutants caught: wrong player, a strict
    comparator, fire on A only, a shared hold, opposites not cancelling, Y
    inverted.
- **src/coco_sound.v** (sim/sound, both clocks and the real sample
  request):
  - steady mixes against the expected box-filter range: the DAC, sound off,
    selectors 1, 2 and 3, PB1 alone with ground selected and with sound off,
    full scale, and PB1 toggled every clock;
  - 4,000 random changes;
  - `held` never changes between the toggle and clk48's copy;
  - every output sample within 2 of a real-valued model of the DC blocker
    (largest difference 1.02);
  - full steps up and down reach +30,205 and -29,995 and decay;
  - 31,022 samples. 6 mutants caught: sound enable ignored, selector
    ignored, PB1 gated by the enable, coefficient 1/1024, no DC blocker,
    `held` changing after the toggle.
- **The PIA copy** gains `ca2_oe`/`cb2_oe` (upstream/PROVENANCE.md, change
  3). Both PIAs are now pia6520_ddr.
- **experiments/timing:** the stand-ins for sound and the comparator are
  gone; coco_joy feeds PA7 and coco_kbd's fire input. Gowin timing is met:
  9,883 LUTs (48%), 3,150 registers, 34/46 BSRAM (+175 LUTs and +139
  registers over the keyboard build).

**Known residual ripple (Codex review, 2026-12-01):** the box filter
scales every sum by the same 25/128 instead of dividing by its window's
real length. The windows vary by a few pixel clocks around 1229, because the
sample request crosses clock domains. So a steady mix still gives samples
that differ by up to about 3 × 126 × 25/128 ≈ 24 counts (Codex measured 24
peak to peak). The DC blocker removes the offset but not this jitter. It's
about -62 dB below full scale. If it can be heard, the fix is a fixed
window length, counted on the pixel-clock side, instead of the request's
timing. No redesign until the board says so.

**Still to do:** on the board, `SOUND`, `PLAY`, a 1-bit tone,
`PRINT JOYSTK(0)` to `JOYSTK(3)`, and a game. Also listen for hiss or
buzz while idle at the BASIC prompt, with the DAC left at a high value
and sound enabled, and while paused in the menu. That's where the ripple
above would show. These wait until the core is assembled.

## On the board (2026-12-01)

- `PLAY "CDEFG"`: the DAC path through the selector sounds (hardware observation).
- The 1-bit sound sounds: a BASIC loop toggling PB1 gives a low buzz.
  BASIC leaves PB1 an input (PIA1 DDRB = $F8, read on the board), so the
  loop first sets DDRB to $FA; without that the line isn't driven and it is
  silent, as on the real machine.
- JOYSTK(0) follows left and right on the D-pad. The stick isn't mapped to
  the directions in the tested gamepad setup; analog stick values are the next
  design (tangLoader docs/USB.md, to be written).
- Still to listen for: hiss or buzz at the idle prompt, with the DAC left
  high, and in the menu (the residual ripple above).

## Analog joysticks (built 2026-12-01)

Decided (design review): analog first, from the platform's new
`jaxis1`/`jaxis2` (tangLoader docs/USB.md, "Analog sticks"). The digital
snap above stays for pads without a valid stick and for the D-pad.

- **Which stick:** player 1's left stick is the CoCo's right joystick,
  player 2's left stick the left one (as the pads today). The pads' right
  sticks aren't used.
- **Value:** the normalized axis (0 left/up, 128 center, 255 right/down)
  shifted to six bits, `v >> 2`: 0-63, center 32.
- **The D-pad wins, per axis:** with a valid stick, a left or right held
  on a control that isn't a stick (`dpad`: hat, buttons, keys) sets X to 0
  or 63 (both together: 32), whatever the stick says; up or down does the
  same for Y. An axis with neither held follows the stick. Directions that
  come from the stick itself (a saved map or the automatic fallback) never
  override it, so a sweep stays continuous past their digital threshold
  (Codex review).
- **No valid stick:** the axis is the snapped value from the full
  direction bits, as now (32 when nothing is held). Losing validity centers
  the analog channel, not the joystick: held directions still give 0 or
  63.
- **Menu release, per player:** after the menu the stick and buttons are
  held centered and up until that player's pad has every button up and
  the stick inside a neutral band: both axes within 128 +/- 24 (about 19%
  of the travel each way), not exactly 128, so normal jitter can't keep
  the hold on. It is only a release band, never a dead zone in play. A player with no valid stick releases on the buttons
  alone, as now.
- **Fire:** unchanged, A or B.
- **Tests (sim/joystick):** both ends and center of each axis through
  BASIC's JOYSTK search; `>> 2` at every 4th value; the D-pad (`dpad`)
  overriding one axis and not the other, and opposite directions giving
  32; a sweep with the same stick also driving the direction bits staying
  continuous; no valid stick falling back to the snap from the direction
  bits; the menu release inside and just outside the band, and each player
  on their own; losing validity: centered with no direction held, snapped
  with one held.
- **Board:** JOYSTK(0)-(3) swept with the Shield's left stick, and a game.

**Built:** src/coco_joy.v takes `jaxis1`/`jaxis2`; sim/joystick passes
(80,960 comparator reads) with the cases above. Mutants caught: the
override taken from the pad's direction bits (the snap Codex described),
release only at exactly 128, losing validity always centring, `>> 3`.
Gowin: timing met, 10,411 LUTs (51%). On the board the Shield's sticks are
recognized ("sticks: left 16-bit unsigned, right 16-bit unsigned"), and
a JOYSTK(0)-(3) loop in BASIC works as designed: smooth sweeps on the left
stick, the D-pad overriding its own axis, no snapping (2026-12-01).

