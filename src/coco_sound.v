// coco_sound: the CoCo 2's sound into tl_audio_out (docs/SOUND_JOYSTICK.md).
// Our own code. The behavior is MAME's (coco.cpp, coco12.cpp, BSD-3-Clause,
// Nathan Woods; master 86b2e68). The path into the platform is the Atari
// core's (tangLoaderAtari2600 src/a26_audio.v).
//
// The mix, every pixel clock (0-126):
//   the 6-bit DAC through the selector, when sound is enabled (PIA1 CB2) and
//   the selector ({PIA0 CB2, CA2}) is 0. Selector 1 (cassette in), 2
//   (cartridge sound) and 3 (ground) are silent in v1;
//   plus the 1-bit sound (PIA1 PB1) at the same weight (63), always.
//
// Into the platform: a box filter over each output sample's period (about
// 1229 pixel clocks at 46.875 kHz); tl_audio_out asks for each sample with
// frame_start (clk48), the request crosses as a toggle, the pixel-clock side
// latches the scaled sum into `held` and toggles back, and clk48 copies
// `held` only after seeing that toggle through two flip-flops, so the 16 bits
// never change while they are copied.
//
// Scaling: acc * 25 / 128, so a full mix (126 x 1229) is 30,245. The scale
// is fixed, but windows vary by a few clocks (the request crosses clocks),
// so a steady mix can wobble by up to ~24 counts; the DC blocker doesn't
// remove that (docs/SOUND_JOYSTICK.md, "Known residual ripple").
//
// DC blocker (clk48, once per sample): a first-order high-pass, as the TV's
// AC coupling. m follows x with a coefficient of 1/2048 (about 3.6 Hz at
// 46.875 kHz), kept with 16 fraction bits; the output is x - m. As x stays
// within 0..30,300, m does too, and the output within -30,300..30,300.
//
// While the machine is paused its outputs stand still: the filter keeps
// producing that level and the DC blocker takes it to silence.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_sound (
	input             clk,            // pixel clock
	input      [5:0]  dac,            // PIA1 PA7-PA2 as driven
	input             snden,          // PIA1 CB2 as driven (0 when set as an input)
	input      [1:0]  sel,            // {PIA0 CB2, CA2} as driven
	input             sbs,            // PIA1 PB1 as driven
	input             clk48,
	input             frame_start,    // tl_audio_out asks for the next sample (clk48)
	output reg [15:0] sample = 0      // signed, clk48
);
	// pixel clock side
	reg  [6:0]  mix = 0;
	reg  [17:0] acc = 0;              // up to 126 x 1231 = 155,106
	reg  [15:0] held = 0;
	reg  [2:0]  req_s = 0; reg ack_t = 0;
	reg         req48 = 0;            // clk48 side, declared here for the synchroniser
	wire [22:0] scaled = ({5'd0, acc} * 23'd25) >> 7;
	always @(posedge clk) begin
		mix <= ((snden && sel == 2'd0) ? {1'b0, dac} : 7'd0) + (sbs ? 7'd63 : 7'd0);
		req_s <= {req_s[1:0], req48};
		if (req_s[2] != req_s[1]) begin
			held <= scaled[15:0];
			acc <= {11'd0, mix};
			ack_t <= ~ack_t;
		end else acc <= acc + {11'd0, mix};
	end

	// clk48 side: the new sample x, then the DC blocker
	reg [2:0]  ack_s = 0;
	reg signed [32:0] m = 0;          // x's slow average, 16 fraction bits
	wire signed [32:0] x16 = {1'b0, held, 16'd0};
	wire signed [16:0] y = $signed({1'b0, held}) - $signed(m[32:16]);
	always @(posedge clk48) begin
		if (frame_start) req48 <= ~req48;
		ack_s <= {ack_s[1:0], ack_t};
		if (ack_s[2] != ack_s[1]) begin
			sample <= y > 17'sd32767 ? 16'h7FFF : y < -17'sd32768 ? 16'h8000 : y[15:0];
			m <= m + ((x16 - m) >>> 11);
		end
	end
endmodule
