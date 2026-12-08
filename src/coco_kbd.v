// coco_kbd: the CoCo 2 keyboard matrix from the platform's raw USB keyboard
// report (docs/KEYBOARD.md; tangLoader docs/USB.md, "Raw keyboard report").
// Our own code.
//
// The matrix is 7 rows (PIA0 PA0-PA6) by 8 columns (PIA0 PB0-PB7), from
// MAME's coco12.cpp input ports (BSD-3-Clause, Nathan Woods; the layout
// only):
//
//         PB0   PB1   PB2   PB3   PB4   PB5   PB6   PB7
//   PA0   @     A     B     C     D     E     F     G
//   PA1   H     I     J     K     L     M     N     O
//   PA2   P     Q     R     S     T     U     V     W
//   PA3   X     Y     Z     up    down  left  right space
//   PA4   0     1     2     3     4     5     6     7
//   PA5   8     9     :     ;     ,     -     .     /
//   PA6   ENTER CLEAR BREAK -     -     -     -     SHIFT
//
// Key n = row * 8 + column. A key joins its row and column lines, both ways:
//   - PA r reads low when a pressed key in row r has its column driven low
//     (PB output, set low): BASIC's scan;
//   - PB c reads low when a pressed key in column c has its row driven low
//     (PA output, set low, or a joystick fire button: right on PA0, left on
//     PA1, as MAME's refresh_keyboard_matrix).
// A pin set as an input isn't driving, so the PIA's DDRs come in too.
// Ghosting (three keys showing a fourth) isn't modeled.
//
// Mapping (core option Keyboard): Symbol, you get what the PC key shows,
// with the CoCo's SHIFT faked or hidden where the layouts differ; Position,
// MAME's key codes, PC Shift passed straight through. The option is taken
// only while no key is down, modifiers included. With Symbol, a key that needs SHIFT on wins
// over one that needs it off, and either over the PC Shift keys.
// Each key keeps the PC Shift it was pressed with until it is released: a
// key code already in the last report is looked up with the Shift it had
// then. So Shift let go a moment before = doesn't turn a held + into a new
// = (Symbol: + is CoCo SHIFT+;, = is SHIFT+-).
//
// The menu: while it is open the matrix is empty, and it stays empty after
// Resume until every key is up (modifiers included) and that all-up report
// has been built into the matrix.
//
// On each new report the six key codes are looked up one a clock, and the
// matrix changes 7 clocks later. Port reads are registered (1 clock).
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_kbd (
	input             clk,
	input      [63:0] kbd,       // boot report: [7:0] modifiers, [63:16] key codes
	input             kbd_stb,   // kbd changed
	input             position,  // option Keyboard: 0 Symbol, 1 Position
	input             menu_on,   // core_ctrl[2]
	input      [1:0]  fire,      // joystick buttons, 1 = pressed: [0] right (PA0), [1] left (PA1)
	input      [7:0]  pa_o,      // PIA0 port A output register and DDR
	input      [7:0]  pa_ddr,
	input      [7:0]  pb_o,      // PIA0 port B output register and DDR
	input      [7:0]  pb_ddr,
	output reg [6:0]  pa_in = 7'h7F,   // PA0-PA6 pins (PA7 is the comparator, not here)
	output reg [7:0]  pb_in = 8'hFF,
	output     [55:0] keys       // the matrix as the machine sees it (for tests)
);
	// ---- the table: key code (and PC Shift, for Symbol) to {valid, key n, shift}
	// shift: 0 pass, 1 on, 2 off
	localparam P = 2'd0, ON = 2'd1, OFF = 2'd2;
	function [8:0] lookup(input pos, input pcs, input [7:0] code);
		reg [5:0] n; reg [1:0] sh; reg v;
		begin
			v = 1'b1; sh = P; n = 6'd0;
			if (code >= 8'h04 && code <= 8'h1D)      n = code - 8'h04 + 6'd1;   // A-Z
			else if (code >= 8'h1E && code <= 8'h26) begin                     // 1-9
				n = 6'd32 + code - 8'h1D;
				if (!pos && pcs) case (code)                                    // ! @ # $ % ^ & * (
					8'h1E: sh = ON;                                             // !  Shift+1
					8'h1F: begin n = 6'd0;  sh = OFF; end                       // @
					8'h20, 8'h21, 8'h22: sh = ON;                               // # $ %
					8'h23: begin n = 6'd27; sh = OFF; end                       // ^  up arrow
					8'h24: begin n = 6'd38; sh = ON;  end                       // &  Shift+6
					8'h25: begin n = 6'd42; sh = ON;  end                       // *  Shift+:
					default: begin n = 6'd40; sh = ON; end                      // (  Shift+8
				endcase
			end
			else if (code == 8'h27) begin                                       // 0
				n = 6'd32;
				if (!pos && pcs) begin n = 6'd41; sh = ON; end                  // )  Shift+9
			end
			else case (code)
				8'h28, 8'h58: n = 6'd48;                                        // Enter, keypad Enter: ENTER
				8'h29:        n = 6'd50;                                        // Esc: BREAK
				8'h2A:        n = 6'd29;                                        // Backspace: left
				8'h2C:        n = 6'd31;                                        // space
				8'h4C:        n = 6'd49;                                        // Delete: CLEAR
				8'h4F:        n = 6'd30;                                        // arrows
				8'h50:        n = 6'd29;
				8'h51:        n = 6'd28;
				8'h52:        n = 6'd27;
				8'h36:        n = 6'd44;                                        // , (Shift: <)
				8'h37:        n = 6'd46;                                        // . (Shift: >)
				8'h38:        n = 6'd47;                                        // / (Shift: ?)
				8'h2D: if (pos) n = 6'd42;                                      // Position: :  (MAME KEYCODE_MINUS)
				       else if (!pcs) begin n = 6'd45; sh = OFF; end            // Symbol: -
				       else v = 1'b0;                                           //         _ (none)
				8'h2E: if (pos) n = 6'd45;                                      // Position: -  (KEYCODE_EQUALS)
				       else begin n = pcs ? 6'd43 : 6'd45; sh = ON; end         // Symbol: + Shift+; , = Shift+-
				8'h2F: if (pos) n = 6'd0; else v = 1'b0;                        // Position: @  (KEYCODE_OPENBRACE)
				8'h33: if (pos) n = 6'd43;                                      // Position: ;  (KEYCODE_COLON)
				       else begin n = pcs ? 6'd42 : 6'd43; sh = OFF; end        // Symbol: : or ;
				8'h34: if (pos) v = 1'b0;
				       else begin n = pcs ? 6'd34 : 6'd39; sh = ON; end         // Symbol: " Shift+2, ' Shift+7
				8'h2B: if (pos) v = 1'b0; else n = 6'd30;                       // Symbol: Tab = right
				8'h4D: if (pos) n = 6'd50; else v = 1'b0;                       // Position: End = BREAK (MAME)
				// keypad (Symbol only)
				8'h54: if (pos) v = 1'b0; else begin n = 6'd47; sh = OFF; end   // /
				8'h55: if (pos) v = 1'b0; else begin n = 6'd42; sh = ON;  end   // *
				8'h56: if (pos) v = 1'b0; else begin n = 6'd45; sh = OFF; end   // -
				8'h57: if (pos) v = 1'b0; else begin n = 6'd43; sh = ON;  end   // +
				8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F, 8'h60, 8'h61:  // 1-9
				       if (pos) v = 1'b0; else begin n = 6'd32 + code - 8'h58; sh = OFF; end
				8'h62: if (pos) v = 1'b0; else begin n = 6'd32; sh = OFF; end   // 0
				8'h63: if (pos) v = 1'b0; else begin n = 6'd46; sh = OFF; end   // .
				default: v = 1'b0;
			endcase
			lookup = {v, n, sh};
		end
	endfunction

	// ---- building the matrix from a report
	wire       pcs  = kbd[1] | kbd[5];          // left or right Shift
	wire       none = kbd[63:16] == 48'd0;      // no key codes
	wire       up   = none && kbd[7:0] == 8'd0; // every key up, modifiers too
	reg        pos_f = 1'b0;                    // the option in use
	reg  [2:0] i = 3'd7;                        // key code being looked up; 7 = idle
	reg [55:0] acc = 0, mat = 0;
	reg        f_on = 1'b0, f_off = 1'b0;
	wire [47:0] kc  = kbd[63:16];
	wire [7:0] code = kc >> {i, 3'd0};
	// each key's Shift: from the last report if the code was down then, else now
	reg [47:0] prev_kc = 0;                     // the last report's key codes, walked
	reg  [5:0] prev_s = 0, cur_s = 0;           // their Shift, as looked up
	reg        held, held_s;
	integer    j;
	always @* begin
		held = 1'b0; held_s = 1'b0;
		for (j = 0; j < 6; j = j + 1)
			if (code != 8'd0 && prev_kc[8 * j +: 8] == code) begin held = 1'b1; held_s = prev_s[j]; end
	end
	wire       kshift = held ? held_s : pcs;
	wire [8:0] e    = lookup(pos_f, kshift, code);
	always @(posedge clk) begin
		if (up) pos_f <= position;                  // kbd changes with kbd_stb, so a new report's keys hold it
		if (kbd_stb) begin
			i <= 3'd0; acc <= 56'd0; f_on <= 1'b0; f_off <= 1'b0;
		end else if (i < 3'd6) begin
			cur_s[i] <= kshift;
			if (e[8]) begin
				acc[e[7:2]] <= 1'b1;
				if (e[1:0] == ON)  f_on  <= 1'b1;
				if (e[1:0] == OFF) f_off <= 1'b1;
			end
			i <= i + 3'd1;
		end else if (i == 3'd6) begin
			mat <= {f_on | (pcs & ~f_off), acc[54:0]};   // key 55 is SHIFT
			prev_kc <= kc; prev_s <= cur_s;
			i <= 3'd7;
		end
	end

	// ---- the menu: empty while open, and after it until every key is up and
	// that report is in the matrix (the walk is idle and no new report is
	// starting one)
	reg hold = 1'b0;
	always @(posedge clk)
		if (menu_on) hold <= 1'b1;
		else if (up && i == 3'd7 && !kbd_stb) hold <= 1'b0;
	assign keys = hold ? 56'd0 : mat;

	// ---- the lines
	wire [7:0] pb_low = pb_ddr & ~pb_o;                               // columns driven low
	wire [6:0] pa_low = (pa_ddr[6:0] & ~pa_o[6:0]) | {5'd0, fire};    // rows driven low
	integer r, c;
	reg [6:0] pa_n;
	reg [7:0] pb_n;
	always @* begin
		pa_n = 7'h7F; pb_n = 8'hFF;
		for (r = 0; r < 7; r = r + 1)
			for (c = 0; c < 8; c = c + 1)
				if (keys[r * 8 + c]) begin
					if (pb_low[c]) pa_n[r] = 1'b0;
					if (pa_low[r]) pb_n[c] = 1'b0;
				end
		pa_n = pa_n & ~{5'd0, fire};
	end
	always @(posedge clk) begin pa_in <= pa_n; pb_in <= pb_n; end
endmodule
