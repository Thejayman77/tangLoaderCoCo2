// coco_vcounter: the SAM's video address counter, B0-B15 (MC6883 datasheet
// page 8 and Figure 5; docs/SAM_TIMING.md, "Video address counter and the
// video chip's timing"). Our own code. The divider structure follows Ciaran
// Anscomb's description of the real chip, used as a check only.
//
// It belongs to the video half: it never stops, through pause and hold.
// It runs on clk and steps on any clock where its inputs changed; DA0 and
// HS (from coco_vtiming) change only on master edges.
//
// Structure:
//   B0        DA0's level
//   B1-B3     count DA0's falling edges
//   X         /2 and /3, clocked by B3's falling edge; B4's input is B3,
//             /2 or /3 by mode (X = 1, 3, 1, 2, 1, 1, 1, 1 for modes 0-7)
//   B4        toggles on its input's falling edge
//   Y         /2, /3, and /4 after the /3 (/12), clocked by B4's falling
//             edge; B5's input is B4, /2, /3 or /12 by mode (Y = 12, 1, 3,
//             1, 2, 1, 1, 1)
//   B5-B15    advance on the selected Y output's falling edge
// The dividers run free between preloads. A mode change switches B4's and
// B5's inputs directly; a switch from a high source to a low one is a
// falling edge and counts.
//
// VP (vertical preload), when HS rises while DA0 is high: B9-B15 <- F0-F6,
// B1-B8 cleared, every divider phase reset (an assumption to verify), and
// the edge history set to the loaded state, so a preload makes no count.
// Nothing else happens on that clock.
//
// HR (horizontal reset), every clock while HS is low: a mask. Modes 0, 2,
// 4, 6 hold B1-B4 at 0, modes 1, 3, 5 hold B1-B3, mode 7 nothing. A held
// stage that was high makes a falling edge into the next stage (the carry
// behind the "48 bytes per line" mismatch); stages not held still count.
//
// The whole chain is worked out in one clock, so the address is settled on
// the clock after DA0 or HS changes.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_vcounter #(
	parameter DA0_START = 1'b1,      // coco_vtiming's starting levels
	parameter HS_START  = 1'b0
) (
	input         clk,
	input         da0,
	input         hs,                // the HS pin: low during horizontal sync
	input  [2:0]  v,                 // SAM V2-V0
	input  [6:0]  f,                 // SAM F6-F0
	output [15:0] addr
);
	reg  [2:0]  b13 = 0;             // B1-B3
	reg         b4  = 0;
	reg  [10:0] hi  = 0;             // B5-B15
	reg         xd2 = 0;
	reg  [1:0]  xd3 = 0;
	reg         yd2 = 0;
	reg  [1:0]  yd3 = 0, yd4 = 0;
	// edge history, starting equal to the sources' starting values
	reg         p_da0 = DA0_START, p_hs = HS_START, p_x = 0, p_y = 0;

	assign addr = {hi, b4, b13, da0};

	wire vp    = hs & ~p_hs & da0;
	wire hold3 = ~hs & (v != 3'd7);          // B1-B3 held
	wire hold4 = ~hs & ~v[0];                // B4 held too (modes 0, 2, 4, 6)

	// B1-B3
	wire        d0_fall = p_da0 & ~da0;
	wire [2:0]  b13_n   = hold3 ? 3'd0 : b13 + {2'd0, d0_fall};
	wire        b3_fall = b13[2] & ~b13_n[2];
	// X dividers
	wire        xd2_n = xd2 ^ b3_fall;
	wire [1:0]  xd3_n = b3_fall ? ((xd3 == 2'd2) ? 2'd0 : xd3 + 2'd1) : xd3;
	reg         x;
	always @* case (v)
		3'd1:    x = (xd3_n == 2'd2);          // /3
		3'd3:    x = xd2_n;                    // /2
		default: x = b13_n[2];                 // /1
	endcase
	// B4
	wire        b4_n    = hold4 ? 1'b0 : b4 ^ (p_x & ~x);
	wire        b4_fall = b4 & ~b4_n;
	// Y dividers
	wire        yd2_n = yd2 ^ b4_fall;
	wire [1:0]  yd3_n = b4_fall ? ((yd3 == 2'd2) ? 2'd0 : yd3 + 2'd1) : yd3;
	wire        y3_fall = (yd3 == 2'd2) & (yd3_n != 2'd2);
	wire [1:0]  yd4_n = yd4 + {1'b0, y3_fall};
	reg         y;
	always @* case (v)
		3'd0:    y = yd4_n[1];                 // /12
		3'd2:    y = (yd3_n == 2'd2);          // /3
		3'd4:    y = yd2_n;                    // /2
		default: y = b4_n;                     // /1
	endcase
	// B5-B15
	wire [10:0] hi_n = hi + {10'd0, p_y & ~y};

	always @(posedge clk) begin
		p_da0 <= da0;
		p_hs  <= hs;
		if (vp) begin
			b13 <= 0; b4 <= 0; hi <= {f, 4'd0};
			xd2 <= 0; xd3 <= 0; yd2 <= 0; yd3 <= 0; yd4 <= 0;
			p_x <= 0; p_y <= 0;                // the selected outputs of the loaded state
		end else begin
			b13 <= b13_n; b4 <= b4_n; hi <= hi_n;
			xd2 <= xd2_n; xd3 <= xd3_n; yd2 <= yd2_n; yd3 <= yd3_n; yd4 <= yd4_n;
			p_x <= x; p_y <= y;
		end
	end
endmodule
