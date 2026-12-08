`timescale 1ns / 1ps
// The renderer (src/video/coco_vdg.v; docs/VIDEO.md, "The renderer") with the
// real video timing, SAM address counter, coco_sam fetching through
// ../tangLoader's tl_sdram (single-access mode) and its SDRAM model.
//
// Each frame is set up at line 245 (after the window's last line, 240, and
// before the last vertical preload at line 248), runs one mode, and is
// compared at the end of line 241 against a model in this file:
//   - every window dot (320 x 240), as RGB: the renderer's index through
//     coco_palette.hex's MAME half (entries 128-207), against the model's
//     RGB from MAME's palette;
//   - the Vivid half (entries 0-79), once: XRoar 1.13.1's 16 measured
//     colors (docs/VIDEO.md, "Colors"), and the artifact colors by the same
//     formula between Vivid's ends (the index layout is the MAME half's);
//   - each window position written exactly once per frame;
//   - artifact colors computed here with MAME's formula and tables (real
//     arithmetic, MAME's numbers copied here independently of
//     tools/video/gen_tables.py), compared as RGB.
// The model gets each byte from the screen layout (F*512 + row * bytes +
// byte) and the RAM pattern, not from the fetch path.
//
// Frames (frame % 13): alphanumeric with semigraphics 4 (CSS 0); alphanumeric
// with INT/EXT (semigraphics 6 and stripes, CSS 1); CG1, RG1, CG2, RG2, CG3,
// RG3, CG6; RG6 with artifacts Off, Red, Blue; and RG6/Red (CSS 1) switched
// to CG6 (CSS 0) at byte 16 on lines 60-120, back while HS is low.
// The RAM pattern's bytes include bit 7 and bit 6 set and clear, so the
// alphanumeric frames have text, inverse text and semigraphics mixed.
// The artifact option is changed from Red to Blue at line 100 of frame 10,
// and frame 11's setup leaves it alone: frame 10 must stay Red throughout,
// frame 11 must be Blue.
// ring_valid: 1 after the first frame; a blank pulse in frame 3 clears it
// at once, frame 3 ends invalid, frame 4 valid again.
// The CPU side makes RAM reads and rate changes, so the V slot shares the
// SDRAM with CPU cycles at every rate.
//
// Plusargs: +seed=N +frames=N
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz

integer seed = 1, seed0 = 1, n_frames = 14;

// ---- master edges -----------------------------------------------------------------
integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 119472 >= 480625) begin acc <= acc + 119472 - 480625; m_en <= 1; end
	else begin acc <= acc + 119472; m_en <= 0; end
end

// ---- SAM, SDRAM -----------------------------------------------------------------------
reg         sd_rst = 1;
reg  [15:0] c_addr = 16'hFFFF;
reg         c_rnw = 1;
wire        e_fall, q_fall, e_rise, q_rise, E, Q, tr_valid, tr_rnw, tr_ram, vid_valid, err_miss;
wire [15:0] tr_addr, sam_reg;
wire [7:0]  tr_wdata, ram_q, vid_q;
wire [2:0]  sel;
wire [3:0]  tau;
wire        sd_req, sd_we, sd_ref, sd_ready, sd_rvalid, port_err;
wire [20:0] sd_addr; wire [31:0] sd_wdata, sd_rdata; wire [3:0] sd_be; wire [1:0] sd_tag;
wire [15:0] vaddr;

coco_sam sam (
	.clk(clk), .m_en(m_en), .sam_clr(1'b0), .run(1'b1), .sd_ready(sd_ready), .clr_start(1'b0), .clearing(),
	.cpu_addr(c_addr), .cpu_rnw(c_rnw), .cpu_dout(8'h00),
	.e_fall(e_fall), .q_fall(q_fall), .e_rise(e_rise), .q_rise(q_rise), .E(E), .Q(Q),
	.tr_valid(tr_valid), .tr_addr(tr_addr), .tr_rnw(tr_rnw), .tr_wdata(tr_wdata),
	.tr_ram(tr_ram), .sel(sel), .ram_q(ram_q), .sam_reg(sam_reg), .tau(tau),
	.ram_mask(16'hFFFF),
	.vid_req(1'b1), .vid_addr(vaddr), .vid_valid(vid_valid), .vid_q(vid_q),
	.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr),
	.sd_wdata(sd_wdata), .sd_be(sd_be), .sd_tag(sd_tag),
	.sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata), .err_miss(err_miss));

wire sclk, cke, cs_n, ras_n, cas_n, we_n; wire [10:0] sa; wire [1:0] sba; wire [3:0] dqm; wire [31:0] dq;
tl_sdram #(.RD_NEG(1), .SINGLE(1)) ctl (.clk(clk), .rst(sd_rst), .init_done(sd_ready),
	.wr_req(1'b0), .wr_addr(21'd0), .wr_data(32'd0), .wr_be(4'd0), .wr_ack(),
	.rd_req(1'b0), .rd_row(13'd0), .rd_ack(), .rd_valid(sd_rvalid), .rd_col(), .rd_data(sd_rdata), .rd_done(),
	.sa_req(sd_req), .sa_we(sd_we), .sa_ref(sd_ref), .sa_addr(sd_addr), .sa_wdata(sd_wdata),
	.sa_be(sd_be), .sa_err(port_err),
	.sdram_clk(sclk), .sdram_cke(cke), .sdram_cs_n(cs_n), .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_we_n(we_n),
	.sdram_addr(sa), .sdram_ba(sba), .sdram_dqm(dqm), .sdram_dq(dq));
sdram_model mem (.clk(sclk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
	.a(sa), .ba(sba), .dqm(dqm), .dq(dq));
function [7:0] pat(input [15:0] a);
	pat = a[7:0] ^ a[15:8] ^ 8'hA5 ^ {a[3:0], a[7:4]};
endfunction

// ---- timing, counter, renderer ------------------------------------------------------
reg        ag = 0, css = 0, blank = 0;
reg  [2:0] gm = 0;
reg  [1:0] art = 0;
reg  [2:0] v = 0;
reg  [6:0] f = 0;
wire       long_cycle = ag & (gm == 3'd0 || gm == 3'd1 || gm == 3'd3 || gm == 3'd5);
wire       da0, hs, fs, active;
wire [8:0] line;
wire [5:0] cyc;
coco_vtiming vt (.clk(clk), .m_en(m_en), .tau(tau), .long_cycle(long_cycle),
	.da0(da0), .hs(hs), .fs(fs), .line(line), .cyc(cyc), .active(active));
coco_vcounter vc (.clk(clk), .da0(da0), .hs(hs), .v(v), .f(f), .addr(vaddr));
wire       wr, ring_valid;
wire [8:0] wr_x;
wire [7:0] wr_y, wr_d;
coco_vdg vdg (.clk(clk), .m_en(m_en), .tau(tau), .da0(da0), .line(line), .cyc(cyc),
	.vid_valid(vid_valid), .vid_q(vid_q), .ag(ag), .gm(gm), .css(css), .art(art), .blank(blank),
	.wr(wr), .wr_x(wr_x), .wr_y(wr_y), .wr_d(wr_d), .ring_valid(ring_valid));

integer frame = 0, plan = 0;

// ---- errors ---------------------------------------------------------------------------
integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin
		errors = errors + 1;
		if (errors <= 15) $display("ERROR at %0t (frame %0d, plan %0d): %0s", $time, frame, plan, m);
	end
endtask

// ---- tables: MAME's palette and artifacter (mc6847.cpp, BSD-3-Clause, Nathan Woods) -----
reg [23:0] pal16 [0:15];
reg [23:0] pal_hex [0:255];              // the renderer's palettes (generated): Vivid 0-79, MAME 128-207
reg [23:0] viv16 [0:15];
reg [7:0]  font [0:1023];                // the font is the renderer's own (not under test)
real       afac [0:41];
integer    acorr [0:127];
integer    k_;
initial begin
	pal16[0] = 24'h30d200; pal16[1] = 24'hc1e500; pal16[2] = 24'h4c3ab4; pal16[3] = 24'h9a3236;
	pal16[4] = 24'hbfc8ad; pal16[5] = 24'h41af71; pal16[6] = 24'hc84ef0; pal16[7] = 24'hd47f00;
	pal16[8] = 24'h263016; pal16[9] = 24'h30d200; pal16[10] = 24'h263016; pal16[11] = 24'hbfc8ad;
	pal16[12] = 24'h007c00; pal16[13] = 24'h30d200; pal16[14] = 24'h6b2700; pal16[15] = 24'hffb700;
	viv16[0] = 24'h2ebc24; viv16[1] = 24'hffff97; viv16[2] = 24'h2c2581; viv16[3] = 24'h831a37;
	viv16[4] = 24'hffffff; viv16[5] = 24'h2ead73; viv16[6] = 24'hff5aff; viv16[7] = 24'hff703b;
	viv16[8] = 24'h000000; viv16[9] = 24'h2ebc24; viv16[10] = 24'h000000; viv16[11] = 24'hffffff;
	viv16[12] = 24'h001f00; viv16[13] = 24'h2ebc24; viv16[14] = 24'h440700; viv16[15] = 24'hff703b;
	afac[0]=0.157; afac[1]=0.000; afac[2]=0.157;   afac[3]=0.000; afac[4]=0.157; afac[5]=0.000;
	afac[6]=1.000; afac[7]=0.824; afac[8]=1.000;   afac[9]=0.824; afac[10]=1.000; afac[11]=0.824;
	afac[12]=0.706; afac[13]=0.236; afac[14]=0.118; afac[15]=0.000; afac[16]=0.197; afac[17]=0.471;
	afac[18]=1.000; afac[19]=0.550; afac[20]=0.393; afac[21]=0.275; afac[22]=0.785; afac[23]=1.000;
	afac[24]=0.000; afac[25]=0.500; afac[26]=1.000; afac[27]=1.000; afac[28]=0.500; afac[29]=0.000;
	afac[30]=1.000; afac[31]=0.942; afac[32]=0.785; afac[33]=0.393; afac[34]=0.942; afac[35]=1.000;
	afac[36]=0.236; afac[37]=0.000; afac[38]=0.000; afac[39]=0.000; afac[40]=0.000; afac[41]=0.236;
	for (k_ = 0; k_ < 128; k_ = k_ + 1) acorr[k_] = acorr_v(k_);
	$readmemh("../../src/video/coco_palette.hex", pal_hex);
	$readmemh("../../src/video/coco_font.hex", font);
end
function integer acorr_v(input integer i);
	reg [7:0] t [0:127];
	begin
		{t[0],t[1],t[2],t[3],t[4],t[5],t[6],t[7]} = {8'd0,8'd0,8'd0,8'd0,8'd0,8'd6,8'd0,8'd2};
		{t[8],t[9],t[10],t[11],t[12],t[13],t[14],t[15]} = {8'd5,8'd7,8'd5,8'd7,8'd1,8'd3,8'd1,8'd11};
		{t[16],t[17],t[18],t[19],t[20],t[21],t[22],t[23]} = {8'd8,8'd6,8'd8,8'd14,8'd8,8'd9,8'd8,8'd9};
		{t[24],t[25],t[26],t[27],t[28],t[29],t[30],t[31]} = {8'd4,8'd4,8'd4,8'd15,8'd12,8'd12,8'd12,8'd15};
		{t[32],t[33],t[34],t[35],t[36],t[37],t[38],t[39]} = {8'd5,8'd13,8'd5,8'd13,8'd13,8'd0,8'd13,8'd2};
		{t[40],t[41],t[42],t[43],t[44],t[45],t[46],t[47]} = {8'd10,8'd10,8'd10,8'd10,8'd10,8'd15,8'd10,8'd11};
		{t[48],t[49],t[50],t[51],t[52],t[53],t[54],t[55]} = {8'd3,8'd1,8'd3,8'd1,8'd15,8'd9,8'd15,8'd9};
		{t[56],t[57],t[58],t[59],t[60],t[61],t[62],t[63]} = {8'd11,8'd11,8'd11,8'd11,8'd15,8'd15,8'd15,8'd15};
		{t[64],t[65],t[66],t[67],t[68],t[69],t[70],t[71]} = {8'd14,8'd0,8'd14,8'd0,8'd14,8'd6,8'd14,8'd2};
		{t[72],t[73],t[74],t[75],t[76],t[77],t[78],t[79]} = {8'd0,8'd7,8'd0,8'd7,8'd1,8'd3,8'd1,8'd11};
		{t[80],t[81],t[82],t[83],t[84],t[85],t[86],t[87]} = {8'd9,8'd6,8'd9,8'd14,8'd9,8'd9,8'd9,8'd9};
		{t[88],t[89],t[90],t[91],t[92],t[93],t[94],t[95]} = {8'd15,8'd4,8'd15,8'd15,8'd12,8'd12,8'd12,8'd15};
		{t[96],t[97],t[98],t[99],t[100],t[101],t[102],t[103]} = {8'd2,8'd13,8'd2,8'd13,8'd2,8'd0,8'd2,8'd2};
		{t[104],t[105],t[106],t[107],t[108],t[109],t[110],t[111]} = {8'd10,8'd10,8'd10,8'd10,8'd10,8'd15,8'd10,8'd11};
		{t[112],t[113],t[114],t[115],t[116],t[117],t[118],t[119]} = {8'd12,8'd1,8'd12,8'd1,8'd12,8'd9,8'd12,8'd9};
		{t[120],t[121],t[122],t[123],t[124],t[125],t[126],t[127]} = {8'd15,8'd11,8'd15,8'd11,8'd15,8'd15,8'd15,8'd15};
		acorr_v = t[i];
	end
endfunction
function [7:0] mixc(input real fct, input [7:0] c0, input [7:0] c1);
	mixc = $rtoi(c0 * (1.0 - fct) + c1 * fct + 0.5);
endfunction
// MAME's colors[n] for update_colors(c0, c1) with m_artifacting & 1 == lowbit
function [23:0] acolor(input integer n, input [23:0] c0, input [23:0] c1, input integer lowbit);
	integer r;
	begin
		if (n == 0) acolor = c0;
		else if (n == 15) acolor = c1;
		else begin
			r = ((n - 1) ^ lowbit) * 3;
			acolor = {mixc(afac[r], c0[23:16], c1[23:16]), mixc(afac[r+1], c0[15:8], c1[15:8]),
			          mixc(afac[r+2], c0[7:0], c1[7:0])};
		end
	end
endfunction

// ---- frame plans --------------------------------------------------------------------
// {ag, gm, css, v, art, mid}
reg [6:0] cur_f = 0;
reg       p_ag; reg [2:0] p_gm; reg p_css; reg [2:0] p_v; reg [1:0] p_art; reg p_mid;
task plan_of(input integer p);
	begin
		p_mid = 0; p_art = 0;
		case (p)
			0:  begin p_ag = 0; p_gm = 3'd0; p_css = 0; p_v = 0; end
			1:  begin p_ag = 0; p_gm = 3'd1; p_css = 1; p_v = 0; end
			2:  begin p_ag = 1; p_gm = 3'd0; p_css = 0; p_v = 1; end
			3:  begin p_ag = 1; p_gm = 3'd1; p_css = 1; p_v = 1; end
			4:  begin p_ag = 1; p_gm = 3'd2; p_css = 0; p_v = 2; end
			5:  begin p_ag = 1; p_gm = 3'd3; p_css = 1; p_v = 3; end
			6:  begin p_ag = 1; p_gm = 3'd4; p_css = 1; p_v = 4; end
			7:  begin p_ag = 1; p_gm = 3'd5; p_css = 0; p_v = 5; end
			8:  begin p_ag = 1; p_gm = 3'd6; p_css = 0; p_v = 6; end
			9:  begin p_ag = 1; p_gm = 3'd7; p_css = 0; p_v = 6; p_art = 0; end
			10: begin p_ag = 1; p_gm = 3'd7; p_css = 1; p_v = 6; p_art = 1; end
			11: begin p_ag = 1; p_gm = 3'd7; p_css = 0; p_v = 6; p_art = 2; end
			default: begin p_ag = 1; p_gm = 3'd7; p_css = 1; p_v = 6; p_art = 1; p_mid = 1; end
		endcase
	end
endtask
// the mid-line case: mode B (CG6, CSS 0) from byte 16 on lines 60-120
localparam MID_L0 = 60, MID_L1 = 120;

reg     started = 0;                 // a window frame has begun (line 1)

// ---- capture ---------------------------------------------------------------------------
reg [7:0] img [0:239][0:319];
reg [1:0] wcnt [0:239][0:319];
integer   n_wr = 0;
always @(posedge clk) if (wr && started) begin
	if (wr_x >= 320 || wr_y >= 240) begin $sformat(msg, "write outside the window: %0d, %0d", wr_x, wr_y); fail(msg); end
	else begin
		img[wr_y][wr_x] = wr_d;
		if (wcnt[wr_y][wr_x] != 2'd3) wcnt[wr_y][wr_x] = wcnt[wr_y][wr_x] + 2'd1;
		if (wr_d >= 8'd80) begin $sformat(msg, "color index %0d out of the palette", wr_d); fail(msg); end
	end
	n_wr = n_wr + 1;
end

// ---- the model -------------------------------------------------------------------------
reg [23:0] m_rgb [0:455];
reg        m_css [0:455], m_rg6 [0:455];
reg [23:0] m_out [0:455];
reg [63:0] win_seen = 0;
integer    n_dots = 0, n_edge = 0, n_art = 0, n_mid = 0, n_frames_cmp = 0;
integer    x, y, d, ln, pl, j, kk, dpb, lpr, b, row, bits, pidx, as_, inv_, ix, er, col_, on_, val, lowbit;
reg  [7:0] by, pat8;
reg        mag, mcss, bag, bcss; reg [2:0] mgm;
reg [23:0] fg, c0, c1;
task model_line(input integer l);         // fills m_out[0..455] for CoCo line l
	begin
		for (d = 0; d < 456; d = d + 1) begin
			// the mode for this dot: border uses the pins live at that dot
			mag = p_ag; mgm = p_gm; mcss = p_css;
			bag = p_ag; bcss = p_css;
			if (p_mid && l >= MID_L0 && l <= MID_L1) begin
				if (d > 307 && d < 424) begin bag = 1; bcss = 0; end      // switched at byte 16, back in HS low
				if (d >= 52 && d <= 307 && (d - 52) / 8 >= 16) begin mag = 1; mgm = 3'd6; mcss = 0; end
			end
			m_rg6[d] = 0;
			if (l >= 25 && l <= 216 && d >= 52 && d <= 307) begin
				pl  = l - 25;
				dpb = (p_ag && (p_gm == 0 || p_gm == 1 || p_gm == 3 || p_gm == 5)) ? 16 : 8;
				j = (d - 52) / dpb; kk = (d - 52) % dpb;
				case (p_v) 0: lpr = 12; 1, 2: lpr = 3; 3, 4: lpr = 2; default: lpr = 1; endcase
				by = pat(cur_f * 512 + (pl / lpr) * (dpb == 16 ? 16 : 32) + j);
				m_css[d] = mcss;
				if (mag && !mgm[0]) begin                          // CG
					b = kk / (dpb / 4); bits = (by >> (6 - 2 * b)) & 3;
					pidx = mcss * 4 + bits;
				end else if (mag) begin                             // RG
					b = kk / (dpb / 8);
					pidx = ((by >> (7 - b)) & 1) ? (mcss ? 11 : 9) : (mcss ? 10 : 8);
					m_rg6[d] = (mgm == 3'd7);
				end else begin                                      // alphanumeric
					row = pl % 12; as_ = by[7]; inv_ = by[6]; col_ = kk / 4;
					if (!as_) begin
						pat8 = mgm[0] ? (by & 8'h7F) : font[(by & 63) * 16 + row];
						if (inv_) pat8 = ~pat8;
						pidx = pat8[7 - kk] ? (mcss ? 15 : 13) : (mcss ? 14 : 12);
					end else if (!mgm[0]) begin                     // SG4
						er = row / 6; on_ = (by >> (3 - (2 * er + col_))) & 1;
						pidx = on_ ? ((by >> 4) & 7) : 8;
					end else begin                                  // SG6
						er = row / 4; on_ = (by >> (5 - (2 * er + col_))) & 1;
						pidx = on_ ? (mcss * 4 + (by >> 6)) : 8;
					end
				end
			end else begin
				pidx = bag ? (bcss ? 4 : 0) : 8;
				m_css[d] = bcss;
			end
			m_rgb[d] = pal16[pidx];
			m_out[d] = m_rgb[d];
		end
		// artifacts: MAME's pairs, each sample with its own CSS
		if (p_art == 1 || p_art == 2) begin
			lowbit = (p_art == 1) ? 1 : 0;                    // Red = MAME Standard
			for (d = 0; d + 3 < 456; d = d + 2) if (m_rg6[d]) begin
				val = 0;
				for (ix = -2; ix <= 3; ix = ix + 1)
					val = (val << 1) | ((d + ix >= 0 && m_rgb[d + ix] == (m_css[d + ix] ? pal16[11] : pal16[9])) ? 1 : 0);
				win_seen[val] = 1'b1;
				c0 = pal16[m_css[d] ? 10 : 8]; c1 = pal16[m_css[d] ? 11 : 9];
				m_out[d]     = acolor(acorr[val * 2],     c0, c1, lowbit);
				m_out[d + 1] = acolor(acorr[val * 2 + 1], c0, c1, lowbit);
				n_art = n_art + 1;
			end
		end
	end
endtask

task compare_frame;
	begin
		for (y = 0; y < 240; y = y + 1) begin
			model_line(y + 1);
			for (x = 0; x < 320; x = x + 1) begin
				if (wcnt[y][x] != 2'd1) begin
					$sformat(msg, "window %0d, %0d written %0d times", x, y, wcnt[y][x]); fail(msg);
				end else if (pal_hex[128 + img[y][x]] !== m_out[x + 20]) begin
					$sformat(msg, "line %0d dot %0d (window %0d, %0d): index %0d = %h, expected %h",
						y + 1, x + 20, x, y, img[y][x], pal_hex[128 + img[y][x]], m_out[x + 20]);
					fail(msg);
				end
				if (x == 31 || x == 32 || x == 287 || x == 288) n_edge = n_edge + 1;
				if (p_mid && y + 1 >= MID_L0 && y + 1 <= MID_L1) n_mid = n_mid + 1;
				n_dots = n_dots + 1;
				wcnt[y][x] = 0;
			end
		end
		n_frames_cmp = n_frames_cmp + 1;
	end
endtask

// ---- the run -----------------------------------------------------------------------------
integer r;
integer blank_frame = 3;
integer n_artchg = 0;
reg     exp_valid = 0;
always @(posedge clk) begin
	// compare at the end of line 241 (the window's writes are done)
	if (m_en && line == 9'd1) started = 1;
	if (started && m_en && tau == 4'h6 && line == 9'd241 && cyc == 6'd50) begin
		compare_frame;
		if (ring_valid !== exp_valid) begin
			$sformat(msg, "ring_valid %b, expected %b", ring_valid, exp_valid); fail(msg);
		end
		frame = frame + 1;
	end
	// set up the next frame at line 245
	if (m_en && tau == 4'h6 && line == 9'd245 && cyc == 6'd10) begin
		plan = frame % 13;
		plan_of(plan);
		r = $random(seed);
		cur_f = (r & 32'h7fffffff) % 116;          // the picture stays inside 64K
		f <= cur_f; v <= p_v; ag <= p_ag; gm <= p_gm; css <= p_css;
		if (plan != 11) art <= p_art;               // frame 11's Blue comes from the change in frame 10
		exp_valid = (frame != blank_frame);
	end
	// the mid-line switch: in cycle 22 before its τB (byte 16's transition, dot 180), back in cycle 55 (HS low)
	if (p_mid && m_en && line >= MID_L0 && line <= MID_L1) begin
		if (cyc == 6'd22 && tau == 4'h5) begin ag <= 1; gm <= 3'd6; css <= 0; end
		if (cyc == 6'd55 && tau == 4'h0) begin ag <= p_ag; gm <= p_gm; css <= p_css; end
	end
	// the artifact option changed during frame 10's picture (Red to Blue): frame 10
	// keeps Red, frame 11 shows Blue
	if (plan == 10 && m_en && line == 9'd100 && cyc == 6'd30 && tau == 4'h0) begin
		art <= 2'd2; n_artchg = n_artchg + 1;
	end
	// a blank pulse in frame blank_frame
	if (frame == blank_frame && m_en && line == 9'd100 && cyc == 6'd5 && tau == 4'h0) begin
		blank <= 1;
	end
	if (blank && m_en && cyc == 6'd8) begin
		blank <= 0;
		if (ring_valid !== 1'b0) fail("ring_valid still 1 during blank");
	end
	// the CPU side: RAM reads and rate changes, set after each E fall
	if (e_fall) begin
		r = $random(seed);
		c_rnw <= 1;
		case (r & 32'hf)
			0: begin c_addr <= 16'hFFD7; c_rnw <= 0; end
			1: begin c_addr <= 16'hFFD9; c_rnw <= 0; end
			2: begin c_addr <= 16'hFFD8; c_rnw <= 0; end
			3: begin c_addr <= 16'hFFD6; c_rnw <= 0; end
			4, 5, 6, 7, 8, 9: c_addr <= $random(seed) & 16'h7FFF;
			default: c_addr <= 16'hA000 | ($random(seed) & 16'h1FFF);
		endcase
	end
	if (port_err) fail("SDRAM port error");
	if (err_miss) fail("err_miss");
end

integer i;
initial begin
	if ($value$plusargs("seed=%d", seed)) ;
	seed0 = seed;
	if ($value$plusargs("frames=%d", n_frames)) ;
	for (i = 0; i < 16384; i = i + 1)
		mem.mem[i] = {pat(4*i + 3), pat(4*i + 2), pat(4*i + 1), pat(4*i)};
	for (y = 0; y < 240; y = y + 1) for (x = 0; x < 320; x = x + 1) wcnt[y][x] = 0;
	// the first frame: plan 0, F 0, set before the first vertical preload
	plan_of(0); cur_f = 0;
	ag = p_ag; gm = p_gm; css = p_css; v = p_v; f = 0; art = p_art; exp_valid = 1;
	// the Vivid half: entry 16 + css*32 + phase*16 + n, phase 0 Red = MAME's low bit 1
	for (i = 0; i < 80; i = i + 1)
		if (pal_hex[i] !== (i < 16 ? viv16[i] :
		                    acolor((i - 16) % 16, viv16[(i - 16) / 32 ? 10 : 8], viv16[(i - 16) / 32 ? 11 : 9], ((i - 16) / 16) % 2 ? 0 : 1))) begin
			$sformat(msg, "Vivid palette entry %0d = %h", i, pal_hex[i]); fail(msg);
		end
	repeat (10) @(posedge clk);
	sd_rst <= 0;
	wait (frame == n_frames);
	$display("  artifact option changed mid-frame %0d time(s)", n_artchg);
	$display("seed %0d: %0d frames compared, %0d window dots (picture edges %0d, mid-line frame %0d); %0d artifact pairs, %0d of 64 windows seen; ring writes %0d; SDRAM model errors %0d",
		seed0, n_frames_cmp, n_dots, n_edge, n_mid, n_art, count64(win_seen), n_wr, mem.errors);
	if (mem.errors != 0) fail("SDRAM model errors");
	if (n_frames >= 13 && (n_mid == 0 || n_art == 0 || count64(win_seen) != 64 || n_artchg == 0))
		fail("coverage: the mid-line frame, artifacts, or all 64 windows didn't come up");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
function integer count64(input [63:0] w);
	integer q;
	begin count64 = 0; for (q = 0; q < 64; q = q + 1) count64 = count64 + w[q]; end
endfunction

endmodule
