// coco_vtiming: the video chip's timing as the SAM's video address counter
// sees it: DA0, HS and FS (docs/SAM_TIMING.md, "Video address counter and
// the video chip's timing"). Our own code. Not the renderer: no pixels, no
// character generator.
//
// Locked to the SAM's machine cycle: it takes the same master-edge enable
// and coco_sam's tau, which never stops. A "τX edge" is the clock with m_en
// and tau + 1 == X. A line is 57 machine cycles (228 VDG clocks), a frame
// 262 lines. Line numbers as MAME: 25-216 active, FS low from the HS fall
// of line 216 to the HS fall of line 248.
//
//   HS rises    τ3 of cycle 0            (VDG clock 0)
//   DA0         τB of cycles 6-46 on active lines: every cycle (32-byte
//               modes, 41 transitions) or the even cycles (16-byte modes,
//               long_cycle, 21 transitions)
//   HS falls    τ3 of cycle 53           (VDG clock 212); DA0 returns to 0,
//               or goes straight to its floating level (high) while FS is
//               low
//   FS          falls with HS's fall on line 216, rises with it on line 248
//
// The first transition (VDG clock 26) and HS's width (16 VDG clocks) are
// selected v1 timings, not established ones (docs/SAM_TIMING.md).
//
// It starts inside the FS-low band (START_LINE, START_CYC: the state just
// before the first τ3 edge), so the counter is preloaded before the first
// active line. The outputs start at that state's levels: HS low, FS low,
// DA0 high.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_vtiming #(
	parameter integer START_LINE = 216,
	parameter integer START_CYC  = 56
) (
	input            clk,
	input            m_en,
	input      [3:0] tau,
	input            long_cycle,           // the video chip is in a 16-byte mode
	output reg       da0 = 1'b1,
	output reg       hs  = 1'b0,           // the HS pin: low during horizontal sync
	output reg       fs  = 1'b0,           // the FS pin: low from the end of the active area
	output reg [8:0] line = START_LINE[8:0],
	output reg [5:0] cyc  = START_CYC[5:0],
	output           active                // an active (picture) line
);
	wire [3:0] tau_n = tau + 4'd1;
	wire e3 = m_en & (tau_n == 4'h3);
	wire eB = m_en & (tau_n == 4'hB);

	wire       wrap   = (cyc == 6'd56);
	wire [5:0] cyc_n  = wrap ? 6'd0 : cyc + 6'd1;
	wire [8:0] line_n = wrap ? ((line == 9'd261) ? 9'd0 : line + 9'd1) : line;

	assign active = (line >= 9'd25) && (line <= 9'd216);

	// the FS level after this τ3 edge's HS fall
	wire fs_n = (line_n == 9'd216) ? 1'b0 : (line_n == 9'd248) ? 1'b1 : fs;

	always @(posedge clk) begin
		if (e3) begin
			cyc  <= cyc_n;
			line <= line_n;
			if (cyc_n == 6'd0) hs <= 1'b1;
			if (cyc_n == 6'd53) begin
				hs  <= 1'b0;
				fs  <= fs_n;
				da0 <= ~fs_n;                  // floating high while FS is low, else back to 0
			end
		end
		if (eB && active && fs && cyc >= 6'd6 && cyc <= 6'd46 && (!long_cycle || !cyc[0]))
			da0 <= ~da0;
	end
endmodule
