// coco_joy: the CoCo 2's two joysticks from the platform's pads and analog
// sticks (jpad1/jpad2, jaxis1/jaxis2; tangLoader docs/USB.md, "Pads without
// keyboards" and "Analog sticks"), and the comparator on PIA0 PA7
// (docs/SOUND_JOYSTICK.md). Our own code; the behavior is MAME's (coco.cpp,
// BSD-3-Clause, Nathan Woods; master 86b2e68).
//
// - Player 1's pad is the right joystick, player 2's the left; each pad's
//   left stick.
// - With a valid stick, an axis is the stick's value >> 2 (0-63, centre 32),
//   unless a direction on that axis is held by a control that isn't a stick
//   axis (jaxis dpad: hat, buttons, keys): then 0 or 63, both together 32.
//   Directions that come from the stick itself never override it, so a
//   sweep stays continuous past their digital threshold.
// - Without a valid stick, an axis snaps from the pad's direction bits: 32
//   centred, 0 left/up, 63 right/down, opposites cancelling to 32.
// - Fire: A or B (one button per stick), right on PA0, left on PA1 (given to
//   coco_kbd, which owns those row lines).
// - The selector, {PIA0 CB2, PIA0 CA2}: 0 right X, 1 right Y, 2 left X,
//   3 left Y. PA7 = selected value >= the DAC (6 bits), registered.
// - The menu: while it is open both sticks are centred with no fire, and
//   each stays so after Resume until its own pad has every button up and,
//   with a valid stick, both its axes within 128 +/- 24 (a release band, not
//   a dead zone: play uses the raw value).
//
// Pad word: [0] up [1] down [2] left [3] right [4] A [5] B ...
// jaxis: {dpad[3:0] (up down left right), lv, rv, LX, LY, RX, RY}
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_joy (
	input             clk,
	input      [15:0] jpad1,     // right joystick
	input      [15:0] jpad2,     // left joystick
	input      [37:0] jaxis1,
	input      [37:0] jaxis2,
	input             menu_on,
	input      [1:0]  sel,       // {CB2, CA2}, as the core drives them (0 when set as inputs)
	input      [5:0]  dac,       // PIA1 PA7-PA2 as driven
	output reg        pa7 = 1'b0,
	output     [1:0]  fire       // [0] right (PA0), [1] left (PA1)
);
	localparam [7:0] BAND = 8'd24;       // menu release: each axis within 128 +/- BAND
	function centred(input [37:0] ja);   // no valid left stick, or it is in the band
		reg [7:0] x, y;
		begin
			x = ja[31:24]; y = ja[23:16];
			centred = !ja[33] || ((x >= 8'd128 - BAND) && (x <= 8'd128 + BAND) && (y >= 8'd128 - BAND) && (y <= 8'd128 + BAND));
		end
	endfunction

	reg h1 = 1'b0, h2 = 1'b0;            // held after the menu, per player
	always @(posedge clk) begin
		if (menu_on) h1 <= 1'b1; else if (jpad1 == 16'd0 && centred(jaxis1)) h1 <= 1'b0;
		if (menu_on) h2 <= 1'b1; else if (jpad2 == 16'd0 && centred(jaxis2)) h2 <= 1'b0;
	end

	function [5:0] snap(input lo, input hi);   // lo: left / up
		snap = (lo && !hi) ? 6'd0 : (hi && !lo) ? 6'd63 : 6'd32;
	endfunction
	// one axis: held -> 32; a valid stick -> its value, unless the dpad holds this axis;
	// no stick -> the snap from the pad's direction bits
	function [5:0] axis(input held, input valid, input [7:0] v, input dlo, input dhi, input plo, input phi);
		axis = held ? 6'd32 : valid ? ((dlo || dhi) ? snap(dlo, dhi) : v[7:2]) : snap(plo, phi);
	endfunction
	wire [5:0] rx = axis(h1, jaxis1[33], jaxis1[31:24], jaxis1[36], jaxis1[37], jpad1[2], jpad1[3]);
	wire [5:0] ry = axis(h1, jaxis1[33], jaxis1[23:16], jaxis1[34], jaxis1[35], jpad1[0], jpad1[1]);
	wire [5:0] lx = axis(h2, jaxis2[33], jaxis2[31:24], jaxis2[36], jaxis2[37], jpad2[2], jpad2[3]);
	wire [5:0] ly = axis(h2, jaxis2[33], jaxis2[23:16], jaxis2[34], jaxis2[35], jpad2[0], jpad2[1]);
	wire [5:0] v = sel == 2'd0 ? rx : sel == 2'd1 ? ry : sel == 2'd2 ? lx : ly;
	always @(posedge clk) pa7 <= v >= dac;
	assign fire = {!h2 && (jpad2[4] | jpad2[5]), !h1 && (jpad1[4] | jpad1[5])};
endmodule
