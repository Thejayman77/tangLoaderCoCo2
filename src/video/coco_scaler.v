// coco_scaler: the screen side of the picture (docs/VIDEO.md, "Scaling and
// aspect"): the 320 x 240 window from the ring of lines onto the 1024 x 600
// screen, with two-row line buffers, four samples a clock and the
// area-weighted blend (as the Atari core's a26_blend). Our own code.
//
// Sizes (picture option bits; the menu's names):
//   8:7      (neither) 2x across and down, 640 x 480 from (192, 60)
//   4:3      (bit 0)   2.5x, 800 x 600 from (112, 0)
//   Stretch  (bit 2)   3.2x across, 2.5x down, 1024 x 600 from (0, 0)
//   Sharp    (bit 1)   no blending: each screen pixel shows the column and
//                      row it starts in
// Smooth: a screen pixel that straddles two source columns mixes them by
// area, in quarters (the next column's share, rounded); at 2.5x down the
// middle line of each five mixes rows r and r + 1 half and half. At 2x
// nothing straddles, so 8:7 is the same smooth or sharp.
//
// The ring: window row k is in slot k mod 48, 320 bytes each, read through
// ring_addr / ring_q (the top registers ring[ring_addr] into ring_q, one
// clock). Each screen line copies one row into the line buffers at x = 1030:
// two rows ahead of the one shown, and on the two lines before the window,
// rows 0 and 1.
//
// Output: rgb / rgb_on for screen pixel (x, y) when hx == x + LAT (4);
// coco_dviout lines the menu window and DE/HS/VS up with it (sim/dviout).
// Black outside the window and until valid.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_scaler #(
	parameter integer H_TOT = 1502,
	parameter integer V_TOT = 640
) (
	input             clk,
	input      [10:0] hx,             // screen position
	input      [9:0]  vy,
	input      [3:0]  opt,            // picture options, latched at the screen's vertical blank
	input             pal_sel,        // Colors core option: 0 Vivid, 1 MAME (latched there too)
	input             valid,          // the ring holds a whole frame
	output     [13:0] ring_addr,
	input      [7:0]  ring_q,
	output reg [23:0] rgb = 0,
	output reg        rgb_on = 0
);
	localparam integer LAT = 4;         // the contract above; sim/scaler and sim/dviout check it
	wire fill = opt[0] | opt[2], stretch = opt[2], sharp = opt[1];
	wire [10:0] x0 = stretch ? 11'd0 : fill ? 11'd112 : 11'd192;
	wire [10:0] xw = stretch ? 11'd1024 : fill ? 11'd800 : 11'd640;
	wire [9:0]  y0 = fill ? 10'd0 : 10'd60;
	wire [9:0]  yh = fill ? 10'd600 : 10'd480;
	// source row per screen line, and the half-row flag (2.5x: lines 0,1 = r, 2 = r/r+1, 3,4 = r+1)
	reg [7:0] srow = 0; reg [2:0] ph5 = 0; reg sv = 0; reg in_y = 0;
	// stepped 4 clocks before the line ends: Stretch (x0 = 0) primes the next
	// line's column 0 on its last clocks, which must already see the new row
	always @(posedge clk) if (hx == H_TOT - 4) begin
		if (vy + 1'd1 == y0 || (vy == V_TOT - 1 && y0 == 0)) begin srow <= 0; ph5 <= 0; in_y <= 1; sv <= 0; end
		else if (in_y) begin
			if (fill) begin
				ph5 <= ph5 == 3'd4 ? 3'd0 : ph5 + 1'd1;
				sv  <= ph5 == 3'd1;
				if (ph5 == 3'd2 || ph5 == 3'd4) srow <= srow + 1'd1;
			end else begin ph5 <= {2'd0, ~ph5[0]}; sv <= 0; if (ph5[0]) srow <= srow + 1'd1; end
			if (vy + 1'd1 == y0 + yh) in_y <= 0;
		end
	end
	// line buffers: four rows of 320, two copies (row r and row r+1 read together),
	// filled from the ring one row ahead
	reg [7:0] lb_a [0:2047]; reg [7:0] lb_c [0:2047];        // four rows of 512 (320 used)
	integer li;
	initial for (li = 0; li < 1024; li = li + 1) begin   // two a pass: Gowin allows 2000 loop passes
		lb_a[li] = 8'd0; lb_c[li] = 8'd0; lb_a[li + 1024] = 8'd0; lb_c[li + 1024] = 8'd0;
	end   // column 320 (the last column's next, weight 0) is defined
	reg [8:0] cx = 0; reg [7:0] crow_s = 0; reg copying = 0; reg [10:0] lb_w = 0; reg cp_v = 0;
	reg [13:0] rbase = 0;
	// the row to fetch on this line: two ahead of the one shown, and on the two
	// lines before the window rows 0 and 1, which the frame starts with
	wire [10:0] vy2 = vy + 11'd2, vy1 = vy + 11'd1, y0w = {1'b0, y0}, vtot = V_TOT;
	wire        pre0 = vy2 == y0w || vy2 == y0w + vtot, pre1 = vy1 == y0w || vy1 == y0w + vtot;
	wire [7:0]  crow_n = pre0 ? 8'd0 : pre1 ? 8'd1 : srow + 8'd2;
	always @(posedge clk) begin
		cp_v <= 0;
		if (!copying && hx == 11'd1030) begin
			copying <= 1; cx <= 0; crow_s <= crow_n;
			rbase <= (crow_n % 8'd48) * 14'd320;
		end else if (copying) begin
			cp_v <= 1; lb_w <= {crow_s[1:0], 9'd0} + cx;   // ring_q: ring[ring_addr], read by the top
			cx <= cx + 1'd1;
			if (cx == 9'd319) copying <= 0;
		end
		if (cp_v) begin lb_a[lb_w] <= ring_q; lb_c[lb_w] <= ring_q; end
	end
	// horizontal: source column and next-column share (quarters), by a DDA
	reg [8:0] scol = 0; reg [7:0] hacc = 0; reg [1:0] sh4 = 0; reg in_x = 0;
	// the next two screen x positions, wrapped (Stretch starts at x0 = 0)
	wire [10:0] hx1 = hx == H_TOT - 1 ? 11'd0 : hx + 11'd1;
	wire [10:0] hx2 = hx >= H_TOT - 2 ? hx + 11'd2 - H_TOT : hx + 11'd2;
	function [1:0] share4(input [7:0] over, input [7:0] w);   // round(4 * over / w), at most 3
		reg [9:0] q;
		begin q = ({over, 2'b00} + {2'b00, w[7:1]}) / w; share4 = q > 10'd3 ? 2'd3 : q[1:0]; end
	endfunction
	wire [7:0] hnum = stretch ? 8'd5 : fill ? 8'd2 : 8'd1, hden = stretch ? 8'd16 : fill ? 8'd5 : 8'd2;
	always @(posedge clk) begin
		if (hx2 == x0) scol <= 9'h1FF;            // primes qb with column 0, so the first pixel's qa is right
		else if (hx1 == x0) begin scol <= 0; hacc <= 0; in_x <= 1; end
		else if (in_x) begin
			if (hacc + hnum >= hden) begin hacc <= hacc + hnum - hden; scol <= scol + 1'd1; end
			else hacc <= hacc + hnum;
			// the next column's share, by area: the part of this screen pixel
			// [hacc, hacc + hnum) past the column's end (hden), in quarters of the pixel
			sh4 <= sharp || hacc + hnum <= hden ? 2'd0 : share4(hacc + hnum - hden, hnum);
			if (hx1 == x0 + xw) in_x <= 0;
		end
	end
	wire [8:0] scol_n = scol + 9'd1;                         // the next column, 9 bits (1FF + 1 = 0)
	reg [7:0] qa = 0, qb = 0, qc = 0, qd = 0; reg [8:0] scol_q = 0; reg [1:0] h_q = 0; reg v_q = 0, on_q = 0, on_q2 = 0;
	always @(posedge clk) begin
		scol_q <= scol; h_q <= sh4; v_q <= sv && !sharp; on_q <= in_x && in_y; on_q2 <= on_q;
		qb <= lb_a[{srow[1:0], scol_n}];
		qd <= lb_c[{srow[1:0] + 2'd1, scol_n}];
		if (scol != scol_q) begin qa <= qb; qc <= qd; end
	end
	// qa/qb (and qc/qd) hold pixel p's columns one clock after its DDA step,
	// like sh4 and on_q: the blend stage takes all of them from there
	wire [1:0] sh_p = sh4; wire on_p = on_q;
	// blend: four palette reads (LUTs) and the area mix (as a26_blend)
	// two palettes (tools/video/gen_tables.py): Vivid at 0-79, MAME at 128-207
	reg [23:0] pal [0:255] /* synthesis syn_romstyle = "distributed_rom" */;
	initial $readmemh(`COCO_PALETTE_HEX, pal);
	reg [23:0] ra = 0, rb = 0, rc = 0, rd = 0; reg [1:0] h1 = 0; reg v1 = 0, on1 = 0;
	always @(posedge clk) begin
		ra <= pal[{pal_sel, qa[6:0]}]; rb <= pal[{pal_sel, qb[6:0]}]; rc <= pal[{pal_sel, qc[6:0]}]; rd <= pal[{pal_sel, qd[6:0]}];
		h1 <= sh_p; v1 <= v_q; on1 <= on_p;
	end
	function [9:0] mix(input [7:0] x, input [7:0] y, input [1:0] h); mix = x * (3'd4 - h) + y * h; endfunction
	reg [10:0] mr = 0, mg = 0, mb = 0; reg v2 = 0, on2 = 0; reg [9:0] tr = 0, tg = 0, tb = 0;
	always @(posedge clk) begin
		tr <= mix(ra[23:16], rb[23:16], h1); tg <= mix(ra[15:8], rb[15:8], h1); tb <= mix(ra[7:0], rb[7:0], h1);
		mr <= mix(rc[23:16], rd[23:16], h1); mg <= mix(rc[15:8], rd[15:8], h1); mb <= mix(rc[7:0], rd[7:0], h1);
		v2 <= v1; on2 <= on1;
	end
	always @(posedge clk) begin
		rgb <= v2 ? {8'((tr + mr) >> 3), 8'((tg + mg) >> 3), 8'((tb + mb) >> 3)} : {tr[9:2], tg[9:2], tb[9:2]};
		rgb_on <= on2 & valid;                                   // black until the ring is valid
	end
	assign ring_addr = rbase + cx;
endmodule
