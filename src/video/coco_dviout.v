// coco_dviout: the last stage before the DVI transmitter: the scaler's
// picture, the in-game menu window (tl_osd) over it, and DE/HS/VS, all on one
// latency contract. Our own code.
//
// The contract, from the screen counter (hx, vy):
//   - coco_scaler: rgb/rgb_on for screen pixel (x, y) when hx == x + SC_LAT;
//   - tl_osd: color two clocks after its coordinate, so it gets the counter
//     delayed SC_LAT - 2 (osd_x/osd_y) and its color meets rgb;
//   - the DVI inputs (pix, de, hs, vs): pixel (x, y) when hx == x + PIX_LAT,
//     PIX_LAT = SC_LAT + 1 (pix is registered once more), and DE/HS/VS are the
//     counter's own decodes delayed PIX_LAT.
// Screen: 1024 x 600 visible, HS low for x 1184-1319, VS high for lines
// 602-608, changing with the leading edge of horizontal sync.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_dviout #(
	parameter integer SC_LAT = 4
) (
	input             clk,
	input      [10:0] hx,
	input      [9:0]  vy,
	input      [23:0] rgb,            // coco_scaler, SC_LAT after hx
	input             rgb_on,
	output     [10:0] osd_x,          // to tl_osd
	output     [9:0]  osd_y,
	input      [15:0] osd_color,      // from tl_osd: [15] opaque, BGR5
	input             osd_nodim,
	input             menu_on,
	output reg [23:0] pix = 0,        // to the DVI transmitter
	output            de,
	output            hs,
	output            vs
);
	localparam integer PIX_LAT = SC_LAT + 1;
	localparam integer OSD_D = SC_LAT - 2;     // the OSD's coordinate delay (its color: 2 more)
	// the counter, delayed: d[k] is hx / vy k + 1 clocks back
	reg [10:0] hx_d [0:7]; reg [9:0] vy_d [0:7];
	integer i;
	always @(posedge clk) begin
		hx_d[0] <= hx; vy_d[0] <= vy;
		for (i = 1; i < 8; i = i + 1) begin hx_d[i] <= hx_d[i-1]; vy_d[i] <= vy_d[i-1]; end
	end
	assign osd_x = OSD_D == 0 ? hx : hx_d[OSD_D - 1];
	assign osd_y = OSD_D == 0 ? vy : vy_d[OSD_D - 1];
	reg [7:0] de_d = 0, hs_d = 0, vs_d = 0;
	always @(posedge clk) begin
		de_d <= {de_d[6:0], hx < 1024 && vy < 600};
		hs_d <= {hs_d[6:0], !(hx >= 1184 && hx < 1320)};
		vs_d <= {vs_d[6:0], (vy > 602 || (vy == 602 && hx >= 1184)) && (vy < 608 || (vy == 608 && hx < 1184))};
	end
	assign de = de_d[PIX_LAT - 1], hs = hs_d[PIX_LAT - 1], vs = vs_d[PIX_LAT - 1];
	wire [23:0] dim = {1'b0, rgb[23:17], 1'b0, rgb[15:9], 1'b0, rgb[7:1]};
	wire [23:0] pic = rgb_on ? (menu_on && !osd_nodim ? dim : rgb) : 24'd0;
	always @(posedge clk)
		pix <= menu_on && osd_color[15] ? {osd_color[4:0], 3'd0, osd_color[9:5], 3'd0, osd_color[14:10], 3'd0} : pic;
endmodule
