# Keyboard

The CoCo 2 needs a real keyboard: BASIC is useless without one. Today the
core has a stand-in (experiments/timing/timing_top.v) that puts pad bits on
two of the matrix columns. This replaces it.

Two parts: a platform addition in ../tangLoader (the raw keyboard report,
CORE_PROTOCOL.md section 2 already says a keyboard machine needs it), then
the CoCo's matrix built from it. Joysticks are a separate design.

## What the platform has today

- The S3 puts a USB boot keyboard into boot protocol (SET_PROTOCOL) and gives
  it a poll slot. The fabric keeps each slot's last report (8 bytes:
  modifiers, reserved, up to 6 key codes) in `rep[]`, but only uses it to make
  pad bits: arrows, Enter = A, Esc = B, Space = Start, Tab = Select, X, Z, Q,
  E, Home, F12 (build_keyboard_map in main/usb.c).
- The core sees only the two 16-bit pad words, crossed into its clock in
  tl_usb_port.v with a toggle handshake.
- F12 and Home open the menu (tl_hotkeys, from the pad word).

## Part 1: the raw keyboard report (platform, ../tangLoader)

- **MCU:** marks keyboard slots: slot register +0x00 bit 2 = keyboard (it
  already knows, `s_slot_kind == 2`). Feature bit 3 in 0x00D says the block
  has the report.
- **tl_usb.v:** new outputs `kbd[63:0]` (the 8-byte boot report) and
  `kbd_stb`. On each new report accepted from a keyboard slot (the E_COPY
  that already runs), the report is also latched into `kbd`. Cleared to
  zeros (no keys) on detach, on that slot being disabled, and when the
  report is the "too many keys" report (all key codes 0x01): then the last
  good report is kept instead, as hosts do.
- **tl_usb_port.v:** crosses `kbd` into the core clock with the same toggle
  handshake as the pads (it changes at most once a millisecond).
- **More than one keyboard:** the newest report wins.
- **Menu open (core_ctrl[2]):** the same rule as the pads: the core clears its
  matrix while the menu is open and keeps it clear after Resume until every
  key is up. That's done in the core (below), so the platform output stays
  raw.
- **Docs and test:** USB.md (the outputs, feature bit 3, slot bit 2),
  CORE_PROTOCOL.md section 2; fabric/usb/sim gets a device sending keyboard
  reports, checking `kbd` after a report, a too-many-keys report and a
  detach.
- Other cores don't change: the outputs are new, and the pad words still
  come from keyboards as before.

## Part 2: the CoCo matrix (this repo, src/coco_kbd.v)

The keyboard is a 7 x 8 matrix on PIA0: software drives the columns low on
port B (PB0-PB7) and reads the rows on port A (PA0-PA6, low = pressed).
PA7 is the joystick comparator, not the keyboard. The layout is from
MAME's coco12.cpp input ports (`coco_keyboard`, checked 2026-12-01):

| row \ column | PB0 | PB1 | PB2 | PB3 | PB4 | PB5 | PB6 | PB7 |
|---|---|---|---|---|---|---|---|---|
| PA0 | @ | A | B | C | D | E | F | G |
| PA1 | H | I | J | K | L | M | N | O |
| PA2 | P | Q | R | S | T | U | V | W |
| PA3 | X | Y | Z | up | down | left | right | space |
| PA4 | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| PA5 | 8 | 9 | : | ; | , | - | . | / |
| PA6 | ENTER | CLEAR | BREAK | - | - | - | - | SHIFT |

- **The matrix:** 56 key bits. On each new report, the core clears them and
  walks the 6 key codes, one a clock, through a 256-entry table (key code to
  row, column and shift handling; a few LUTs or one small ROM), then adds
  the Shift modifiers. About 10 clocks per report.
- **Port A:** row r reads low when any pressed key in row r has its column
  driven low on port B. That's what BASIC's scan expects (it first writes
  all columns low to ask "any key?", then one column at a time). Real
  ghosting (three keys making a fourth appear) isn't modeled; no CoCo
  software I know of depends on it.
- **Menu rule:** matrix forced empty while the menu is open, and until every
  key is up after Resume.
- **Tests:** a sim that drives reports into the matrix and reads port A the
  way BASIC scans (all columns, then each), checking each key in the table,
  Shift, the menu rule and the release rule. Then on the board: type in
  BASIC, and check every key with a short BASIC program that prints the
  scan code (PEEK of the key it read, INKEY$).

## Decisions (2026-12-01)

1. **Key mapping: both, as a core option**, `Keyboard=Symbol,Position`,
   Symbol first (the default).
   - *Symbol:* you get what's printed on the PC key. The core fakes or hides
     the CoCo's SHIFT where the two layouts differ: PC `"` → CoCo Shift+2,
     `=` → Shift+-, `*` → Shift+:, `+` → Shift+;, `(` → Shift+8, and so on.
   - *Position:* each PC key is the CoCo key in the same place, and Shift
     passes straight through. This is for people using a CoCo overlay on the
     keyboard.
   - The option is read when no key is down, so it can't change in the
     middle of a keypress.
2. **BREAK on Esc, CLEAR on Delete**, Backspace as the CoCo's left arrow.
   Board testing will show whether these work in practice.
3. **The keyboard and joysticks are independent, as on the original.**
   - On the real CoCo they are separate hardware, and neither turns the
     other off. The joysticks are analog: each axis is read through the
     6-bit DAC and the comparator on PA7. The fire buttons are wired onto
     keyboard rows PA0 and PA1. So a fire button reads as a key in that
     row, which is the real machine's quirk, and the core copies it.
   - The arrow keys were never the joystick. So in this core, keyboard keys
     only ever reach the matrix, never the joystick. The joysticks take
     input only from pads, not from keyboard slots. How the core gets a
     "pads only" word goes in the joystick design.
4. **More than one keyboard: the newest report wins.** Nothing more.

## Built (2026-12-01)

**Platform (../tangLoader):** as Part 1.
- `kbd`/`kbd_stb` come out of tl_usb and are crossed into the core's clock
  by tl_usb_port.
- Slot +0x00 bit 2 marks a keyboard, and feature bit 3 says the block has
  the report. main/usb.c sets the bit for boot keyboards.
- Documented in USB.md ("Raw keyboard report") and CORE_PROTOCOL.md.
- fabric/usb/sim passes at both speeds. It checks:
  - a slot that isn't a keyboard gives no report;
  - the keyboard bit reads back, and the report and its single strobe come
    through;
  - the too-many-keys report is dropped;
  - releasing the keys, clearing the slot's keyboard bit, and a detach each
    leave no keys.
- 4 mutants are caught: no too-many-keys filter, no keyboard-slot check, no
  clear on detach, no clear when the slot is turned off.
- The S3 firmware builds.

**CoCo (src/coco_kbd.v):**
- **The table** is a case statement on {option, PC Shift, key code}.
- **Symbol:**
  - letters and digits are as printed;
  - shifted digits `! @ # $ % ^ & * ( )` give CoCo Shift+1, @ (with SHIFT
    hidden), Shift+3, Shift+4, Shift+5, up arrow (BASIC's `^`), Shift+6,
    Shift+:, Shift+8 and Shift+9;
  - `-` gives -; `=` gives Shift+-; `+` gives Shift+;; `;` and `:` are
    themselves; `'` gives Shift+7; `"` gives Shift+2;
  - `, . /` pass Shift through, so `< > ?` come out right;
  - Tab gives right arrow, and the keypad works;
  - `_ [ ] { } \ | ~` and `` ` `` give nothing. The CoCo 2 has no such
    keys.
- **Position:** MAME's own PC key for each CoCo key, Shift passed through:
  - `[` gives @, PC `-` gives :, PC `;` gives ;, PC `=` gives -;
  - End gives BREAK too.
- **Both modes:**
  - Enter and keypad Enter give ENTER, Esc gives BREAK, Delete gives CLEAR;
  - Backspace and the arrows give the arrows, and space is space.
- **Lines, both ways** (as MAME's `refresh_keyboard_matrix`):
  - a pressed key pulls its PA row low when its PB column is driven low;
  - it pulls its PB column low when its PA row is driven low;
  - the joystick fire buttons pull PA0 (right) and PA1 (left) low. Their
    input is tied off until the joystick design.
- **"Driven" means output and low,** so the PIA's DDRs are needed.
  src/pia/pia6520_ddr.v is Skibo's PIA with the DDRs brought out, and
  nothing else changed (upstream/PROVENANCE.md).
- **The machine build** (experiments/timing) uses it in place of the
  pad-bit stand-in, with the option `Keyboard=Symbol,Position` (option 2,
  `opt[11:8]`).
- **sim/keyboard passes:**
  - every key code 1-255 in both modes, with and without Shift (245 cases
    with a key, 775 without), read as BASIC reads it, one column at a
    time;
  - each key's release;
  - SHIFT on and off together;
  - right Shift;
  - six keys at once;
  - the option held while a key is down, Shift alone included;
  - the menu rule, with every clock checked while the all-up report after
    Resume is built into the matrix;
  - the PA-to-PB direction;
  - DDR inputs;
  - fire buttons;
  - BASIC's all-columns "any key?" read.
- **Mutants:** the first 12 are caught, each by its intended check. After
  review, 4 more are caught: the old release rule, the release without its
  strobe check, the old option rule, and a release that ignores Shift.
- **Fixed after review (Codex, 2026-12-01):**
  - The menu hold ended as soon as an all-up report arrived. The matrix
    takes 7 clocks to rebuild, so the old keys showed again for those 7
    clocks. The hold now ends only once the walk is idle with the all-up
    report in the matrix.
  - The option was taken while Shift alone was held. Modifiers now count as
    keys down.
- **Gowin timing is met.** The build is 9,708 LUTs (47%), 3,011 registers
  and 34/46 BSRAM: +536 LUTs and +318 registers for the USB report, its
  crossing and the matrix.

**Still to do:** typing in BASIC on the board, and every key through a short
INKEY$ program. This needs the S3 firmware with the keyboard bit and a
bitstream with the core, so it waits until the core is assembled.

## Board fix (2026-12-01): each key keeps its Shift

On the board, `+` sometimes typed `+=`. In Symbol mode `+` is CoCo SHIFT+`;`
and `=` is SHIFT+`-`, so letting go of Shift a moment before `=` turned the
held key into a different CoCo key, which BASIC reads as a new press. Now
each key keeps the PC Shift it was pressed with until it is released: a key
code already in the last report is looked up with its old Shift, and only a
newly pressed key takes the current one. sim/keyboard checks both orders
(Shift up first with `=` held; Shift pressed onto a held `=`) and a new key
pressed while one is held; without the fix the three checks fail.

## Daggorath's typing delay (2026-12-01): the game, not the core

In Dungeons of Daggorath typed commands sometimes appear seconds late while
things move on screen; BASIC types instantly. Checked on the board with the
core's counters (registers 0xC00-0xC0F, src/coco2_top.v; read with the S3's
`GET /api/creg?addr=0xC00&n=12`): during the delay every frame had exactly
14,934 E cycles (a real CoCo 2's count; minimum and maximum equal since the
launch), one IRQ (the 60 Hz FS interrupt), no FIRQ, the slow rate. XRoar
(coco2bus, BASIC 1.3) shows the same delay (visual comparison). The game collects keys
in its interrupt and shows them from a main loop busy drawing and making
sound (Codex). Nothing to change in the core.
