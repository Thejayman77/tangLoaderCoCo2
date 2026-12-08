// coco_vdg: the video chip's picture side (docs/VIDEO.md, "The renderer").
// Our own code. From the SAM's fetched bytes, DA0 and the mode pins to one
// color index per dot, written into the ring (window dots 20-339, lines
// 1-240, as window x 0-319, y 0-239).
//
// Dots: one every 2 master edges, dot 0 at HS rising, 456 a line. A dot's
// number comes from coco_vtiming's cycle and coco_sam's tau, which never
// stop: after a master edge, the line's master-edge count is cyc * 16 +
// (tau - 3), and the even counts are the dots. So each dot is handled on
// the clock after its master edge (dev), when tau, cyc, line and DA0 hold
// that edge's values.
//
// Per dot, in stages one clock apart (a dot is at least 8 clocks):
//   s0 (dev)  a DA0 change latches the last fetched byte and the mode pins
//             (A/G, GM2-GM0, CSS); k counts dots since that change
//   s1        the font row is read (BSRAM)
//   s2        the dot's color, by the latched mode (table in docs/VIDEO.md);
//             outside the picture (dots 52-307 of lines 25-216) the border
//             color from the live pins; pushed into a 6-dot history
//   s3, s4    when the dot just pushed is odd (y), the pair (y-3, y-2) has
//             its whole window (dots y-5 to y) and is written to the ring,
//             one dot per clock, recolored if it is an RG6 picture pair and
//             artifacts are on
// So the ring is written 3 dots (about 0.42 us) plus 4 clocks after the
// video chip makes each dot. That delay counts in the ring phase.
//
// Artifact colors (RG6 only): MAME's NTSC method (mc6847.h, process_artifacts;
// BSD-3-Clause, Nathan Woods), with its tables generated into
// coco_artifact.hex and coco_palette.hex by tools/video/gen_tables.py. A dot
// counts as set in the window when its color has the same RGB as the RG6
// foreground of that dot's own CSS: palette 0, 9 or 13 (green) for CSS 0,
// 4 or 11 (buff) for CSS 1.
//
// The artifact option is latched at line 0, dot 0: after the window's last
// line (240) and before its first (1), so each window frame uses one setting
// and a change shows from the next frame (docs/VIDEO.md). CSS and the mode
// pins, which software drives, stay live.
//
// ring_valid: 1 once a whole window frame (lines 1-240) has been written
// with blank low throughout; blank clears it at once. The screen side
// latches it at its own frame start and shows black while it is 0.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

`ifndef COCO_FONT_HEX
`define COCO_FONT_HEX "coco_font.hex"
`endif
`ifndef COCO_ARTIFACT_HEX
`define COCO_ARTIFACT_HEX "coco_artifact.hex"
`endif

module coco_vdg (
	input            clk,
	input            m_en,
	input      [3:0] tau,                // coco_sam's tau
	input            da0,                // from coco_vtiming
	input      [8:0] line,
	input      [5:0] cyc,
	input            vid_valid,          // the SAM's V-slot byte
	input      [7:0] vid_q,
	input            ag,                 // mode pins: PIA1 PB7
	input      [2:0] gm,                 // PB6-PB4 (GM0 is also INT/EXT)
	input            css,                // PB3
	input      [1:0] art,                // artifacts: 0 Off, 1 Red, 2 Blue (3 Off); latched per frame
	input            blank,              // hold: what the ring holds isn't the machine's
	output reg       wr = 1'b0,          // a ring write
	output reg [8:0] wr_x = 0,
	output reg [7:0] wr_y = 0,
	output reg [7:0] wr_d = 0,           // color index: 0-15 palette, 16-79 artifact colors
	output reg       ring_valid = 1'b0
);
	reg [7:0] font [0:1023];
	reg [7:0] atab [0:63];
	initial begin
		$readmemh(`COCO_FONT_HEX, font);
		$readmemh(`COCO_ARTIFACT_HEX, atab);
	end

	// ---- s0: the dot event ----
	reg        m_en_d = 1'b0;
	always @(posedge clk) m_en_d <= m_en;
	wire       dev  = m_en_d & tau[0];                  // tau odd: an even master-edge count
	wire [3:0] tph  = tau - 4'd3;
	wire [8:0] dot  = {cyc, tph[3:1]};

	reg  [7:0] vbyte = 8'h00;                           // the last fetched byte
	always @(posedge clk) if (vid_valid) vbyte <= vid_q;

	reg        p_da0 = 1'b0;
	reg  [7:0] lb = 8'h00;                              // the latched byte
	reg  [4:0] lm = 5'd0;                               // its mode: {A/G, GM2-GM0, CSS}
	reg  [4:0] k = 5'd31;                               // dots since the latch (saturates)
	reg  [8:0] d_dot = 0;
	reg  [8:0] d_line = 0;
	reg  [1:0] bm = 2'd0;                               // live {A/G, CSS}, for the border
	reg  [3:0] row = 4'd0;                              // text row: (line - 25) mod 12
	reg        s1 = 1'b0, s2 = 1'b0, s3 = 1'b0, s4 = 1'b0;
	reg        track = 1'b0;
	reg  [1:0] art_f = 2'd0;                            // the artifact option for this frame
	always @(posedge clk) begin
		s1 <= dev;
		if (dev) begin
			p_da0 <= da0;
			if (da0 != p_da0) begin lb <= vbyte; lm <= {ag, gm, css}; k <= 5'd0; end
			else if (k != 5'd31) k <= k + 5'd1;
			d_dot <= dot; d_line <= line; bm <= {ag, css};
			if (dot == 9'd0) begin
				if (line == 9'd0) art_f <= art;
				row <= (line == 9'd25 || row == 4'd11) ? 4'd0 : row + 4'd1;
				if (line == 9'd1)   track <= ~blank;
				if (line == 9'd241) ring_valid <= track & ~blank;
			end
		end
		if (blank) begin track <= 1'b0; ring_valid <= 1'b0; end
	end

	// ---- s1: the font row ----
	reg [7:0] font_q = 8'h00;
	always @(posedge clk) if (s1) font_q <= font[{lb[5:0], row}];

	// ---- s2: the dot's color ----
	wire       m_ag  = lm[4];
	wire [2:0] m_gm  = lm[3:1];
	wire       m_css = lm[0];
	wire       m_long = m_ag & (m_gm == 3'd0 || m_gm == 3'd1 || m_gm == 3'd3 || m_gm == 3'd5);
	wire       pic   = d_line >= 9'd25 && d_line <= 9'd216 && d_dot >= 9'd52 && d_dot <= 9'd307;
	// graphics
	wire [4:0] cg_p  = m_long ? {2'd0, k[4:2]} : {1'b0, k[4:1]};     // 4 pixels a byte
	wire [1:0] cg_b  = cg_p == 5'd0 ? lb[7:6] : cg_p == 5'd1 ? lb[5:4] :
	                   cg_p == 5'd2 ? lb[3:2] : cg_p == 5'd3 ? lb[1:0] : 2'd0;
	wire [4:0] rg_p  = m_long ? {1'b0, k[4:1]} : k;                  // 8 pixels a byte
	wire       rg_b  = rg_p < 5'd8 ? lb[3'd7 - rg_p[2:0]] : 1'b0;
	// alphanumeric and semigraphics
	wire       a_s   = lb[7];
	wire       inv   = lb[6];
	wire       intext = m_gm[0];
	wire [7:0] apat  = (intext ? {1'b0, lb[6:0]} : font_q) ^ {8{inv}};
	wire       a_b   = apat[3'd7 - k[2:0]];
	wire       col   = k[2];
	wire       sg4_on = lb[{1'b0, 2'd3 - {row >= 4'd6, col}}];          // top: 3 2, bottom: 1 0
	wire [1:0] sg6_r = row < 4'd4 ? 2'd0 : row < 4'd8 ? 2'd1 : 2'd2;
	wire       sg6_on = lb[3'd5 - {sg6_r, 1'b0} - {2'd0, col}];        // 5 4, 3 2, 1 0
	reg  [3:0] c;
	always @* begin
		if (!pic)                     c = bm[1] ? {1'b0, bm[0], 2'b00} : 4'd8;      // border: 0 / 4, or 8
		else if (m_ag && !m_gm[0])    c = {1'b0, m_css, cg_b};                      // CG
		else if (m_ag)                c = {2'b10, m_css, rg_b};                     // RG: 8/9, 10/11
		else if (k >= 5'd8)           c = a_s ? 4'd8 : (m_css ? 4'd14 : 4'd12);      // past the byte: off
		else if (!a_s)                c = a_b ? (m_css ? 4'd15 : 4'd13) : (m_css ? 4'd14 : 4'd12);
		else if (!intext)             c = sg4_on ? {1'b0, lb[6:4]} : 4'd8;          // semigraphics 4
		else                          c = sg6_on ? {1'b0, m_css, lb[7:6]} : 4'd8;   // semigraphics 6
	end
	wire       c_css = pic ? m_css : bm[0];
	wire       c_rg6 = pic & m_ag & (m_gm == 3'd7);

	// the 6-dot history: [0] is the newest
	reg [3:0] h_c [0:5];
	reg       h_css [0:5], h_rg6 [0:5];
	reg [8:0] h_dot [0:5];
	reg [8:0] h_line [0:5];
	integer i;
	initial for (i = 0; i < 6; i = i + 1) begin h_c[i] = 0; h_css[i] = 0; h_rg6[i] = 0; h_dot[i] = 0; h_line[i] = 0; end
	always @(posedge clk) begin
		s3 <= s2;
		if (s2) begin
			for (i = 5; i > 0; i = i - 1) begin
				h_c[i] <= h_c[i-1]; h_css[i] <= h_css[i-1]; h_rg6[i] <= h_rg6[i-1];
				h_dot[i] <= h_dot[i-1]; h_line[i] <= h_line[i-1];
			end
			h_c[0] <= c; h_css[0] <= c_css; h_rg6[0] <= c_rg6; h_dot[0] <= d_dot; h_line[0] <= d_line;
		end
	end
	always @(posedge clk) s2 <= s1;

	// ---- s3, s4: the pair (h[3], h[2]) and its window h[5]..h[0] ----
	function set_(input [3:0] cc, input cs);
		set_ = cs ? (cc == 4'd4 || cc == 4'd11) : (cc == 4'd0 || cc == 4'd9 || cc == 4'd13);
	endfunction
	wire [5:0] win = {set_(h_c[5], h_css[5]), set_(h_c[4], h_css[4]), set_(h_c[3], h_css[3]),
	                  set_(h_c[2], h_css[2]), set_(h_c[1], h_css[1]), set_(h_c[0], h_css[0])};
	wire       art_on = art_f == 2'd1 || art_f == 2'd2;
	wire       phase  = art_f == 2'd2;
	wire [7:0] an     = atab[win];
	wire       recol  = art_on & h_rg6[3];
	wire [7:0] base   = 8'd16 + {2'd0, h_css[3], phase, 4'd0};
	reg  [7:0] p1_d = 0;                                // the pair's second dot, for s4
	reg  [8:0] p1_dot = 0, p1_line = 0;
	function inwin(input [8:0] d, input [8:0] l);
		inwin = d >= 9'd20 && d <= 9'd339 && l >= 9'd1 && l <= 9'd240;
	endfunction
	always @(posedge clk) begin
		s4 <= 1'b0;
		wr <= 1'b0;
		if (s3 && h_dot[0][0]) begin                    // the newest dot is odd: write the pair
			wr   <= inwin(h_dot[3], h_line[3]);
			wr_x <= h_dot[3] - 9'd20; wr_y <= h_line[3][7:0] - 8'd1;
			wr_d <= recol ? base + {4'd0, an[7:4]} : {4'd0, h_c[3]};
			p1_d <= recol ? base + {4'd0, an[3:0]} : {4'd0, h_c[2]};
			p1_dot <= h_dot[2]; p1_line <= h_line[2];
			s4 <= 1'b1;
		end
		if (s4) begin
			wr   <= inwin(p1_dot, p1_line);
			wr_x <= p1_dot - 9'd20; wr_y <= p1_line[7:0] - 8'd1;
			wr_d <= p1_d;
		end
	end
endmodule
