`timescale 1ns / 1ps
// The picture at the DVI transmitter's inputs: coco_scaler, tl_osd and
// coco_dviout as the core wires them, on the screen's counters
// (docs/VIDEO.md, "Scaling and aspect"; coco_dviout's latency contract).
// Checked at pix / de / hs / vs only, counting from DE as a monitor does:
//   - DE high for exactly 1024 clocks a line, 600 lines a frame;
//   - the k-th DE pixel of DE line y is screen pixel (k, y): the scaler's
//     model inside the window (both edges: 8:7 and 4:3 borders, Stretch's
//     first and last pixels) and black outside it;
//   - HS low from k = 1184 to 1319 of the same count; VS high on lines
//     from x1184 of line 602 to x1184 of line 608, coincident with HS falling;
//   - the in-game menu: its window covers exactly x 256-767 and its rows,
//     each pixel the cell's foreground or background, and the dimmed
//     picture right beside it on every side.
// The scaler's model is sim/scaler's (written out again here).
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;
localparam H_TOT = 1502, V_TOT = 640;
reg [10:0] hx = 0; reg [9:0] vy = 0;
always @(posedge clk) begin
	hx <= hx == H_TOT - 1 ? 11'd0 : hx + 1'd1;
	if (hx == H_TOT - 1) vy <= vy == V_TOT - 1 ? 10'd0 : vy + 1'd1;
end
reg [3:0] opt = 0; reg valid = 1; reg menu_on = 0; reg psel = 0;
reg [7:0] ring [0:15359];
wire [13:0] raddr; reg [7:0] rq = 0;
always @(posedge clk) rq <= ring[raddr];
wire [23:0] rgb; wire rgb_on;
coco_scaler #(.H_TOT(H_TOT), .V_TOT(V_TOT)) sc (.clk(clk), .hx(hx), .vy(vy), .opt(opt), .pal_sel(psel), .valid(valid),
	.ring_addr(raddr), .ring_q(rq), .rgb(rgb), .rgb_on(rgb_on));
reg osd_wr = 0; reg [9:0] osd_wa = 0; reg [7:0] osd_wd = 0;
wire [10:0] osd_x; wire [9:0] osd_y; wire [15:0] osd_color; wire osd_nodim;
tl_osd osd (.wclk(clk), .wr(osd_wr), .waddr(osd_wa), .wdata(osd_wd),
	.creg_req(1'b0), .creg_we(1'b0), .creg_addr(16'd0), .creg_wdata(8'd0), .creg_ack(), .creg_rdata(),
	.pclk(clk), .x(osd_x), .y(osd_y), .color(osd_color), .nodim(osd_nodim));
wire [23:0] pix; wire de, hs, vs;
coco_dviout #(.SC_LAT(4)) dut (.clk(clk), .hx(hx), .vy(vy), .rgb(rgb), .rgb_on(rgb_on),
	.osd_x(osd_x), .osd_y(osd_y), .osd_color(osd_color), .osd_nodim(osd_nodim), .menu_on(menu_on),
	.pix(pix), .de(de), .hs(hs), .vs(vs));

reg [23:0] pal [0:255];   // Vivid at 0-79, MAME at 128-207
initial $readmemh(`COCO_PALETTE_HEX, pal);

integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin errors = errors + 1; if (errors <= 25) $display("ERROR: %0s", m); end
endtask

// ---- the scaler's model (as sim/scaler)
integer x0, xw, y0, yh, hn, hd, sharp, stretch, fill;
task mode_geom(input [3:0] o);
	begin
		fill = o[0] | o[2]; stretch = o[2]; sharp = o[1];
		x0 = stretch ? 0 : fill ? 112 : 192; xw = stretch ? 1024 : fill ? 800 : 640;
		y0 = fill ? 0 : 60; yh = fill ? 600 : 480;
		hn = stretch ? 5 : fill ? 2 : 1; hd = stretch ? 16 : fill ? 5 : 2;
	end
endtask
function [7:0] src(input integer r, input integer c); src = ring[(r % 48) * 320 + c]; endfunction
function integer mx(input [7:0] a, input [7:0] b, input integer h); mx = a * (4 - h) + b * h; endfunction
reg [23:0] want;
task model(input integer x, input integer y);   // screen pixel; black outside the window
	integer st, c, over, h, r, vmix, k, t, m, xr, yr;
	reg [23:0] a, b, cc, d;
	begin
		xr = x - x0; yr = y - y0;
		if (xr < 0 || xr >= xw || yr < 0 || yr >= yh) want = 0;
		else begin
			st = xr * hn; c = st / hd; over = st + hn - (c + 1) * hd;
			h = (sharp || over <= 0) ? 0 : (4 * over + hn / 2) / hn;
			if (h > 3) h = 3;
			if (!fill) begin r = yr / 2; vmix = 0; end
			else begin r = (yr / 5) * 2 + ((yr % 5) >= 3 ? 1 : 0); vmix = !sharp && (yr % 5) == 2; end
			a = pal[psel * 128 + src(r, c)]; b = pal[psel * 128 + src(r, c + (h ? 1 : 0))];
			cc = pal[psel * 128 + src(r + 1, c)]; d = pal[psel * 128 + src(r + 1, c + (h ? 1 : 0))];
			for (k = 0; k < 3; k = k + 1) begin
				t = mx(a[8 * k +: 8], b[8 * k +: 8], h); m = mx(cc[8 * k +: 8], d[8 * k +: 8], h);
				want[8 * k +: 8] = vmix ? (t + m) / 8 : t / 4;
			end
		end
	end
endtask

// ---- the menu window: tl_osd's defaults, cells all attr 0x1F
localparam OX0 = 256, OXW = 32 * 8 * 2, OY0 = 76, OYH = 14 * 16 * 2;
function [23:0] bgr5(input [14:0] c); bgr5 = {c[4:0], 3'd0, c[9:5], 3'd0, c[14:10], 3'd0}; endfunction
wire [23:0] fg = bgr5(15'h7FFF), bg = bgr5(15'h5400);   // VGA F and 1

// ---- one frame, watched at the DVI inputs
integer k, y, n_de, n_bad, n_lines, hs_at, hs_end, in_osd, n_osd;
reg de_q = 0, hs_q = 1, vs_q = 0;
integer vs_rise, vs_fall;
task frame(input [3:0] o, input menu, input [8*16-1:0] name);
	begin
		mode_geom(o);
		@(posedge clk); while (!(hx == 0 && vy == 610)) @(posedge clk);
		opt = o; menu_on = menu;
		for (k = 0; k < 15360; k = k + 1) ring[k] = $urandom % 80;
		// wait for the first DE line of the next frame: DE rising after VS
		while (!vs) @(posedge clk);
		while (vs) @(posedge clk);
		y = -1; k = 0; n_bad = 0; n_lines = 0; n_osd = 0; vs_rise = -1; vs_fall = -1;
		while (n_lines < 612) begin
			@(posedge clk); #1;
			if (de && !de_q) begin y = y + 1; k = 0; end
			if (!de && de_q) begin
				if (k != 1024) begin $sformat(msg, "%0s: DE line %0d was %0d clocks", name, y, k); fail(msg); end
			end
			// HS against the same count (this clock is position k from this line's DE start)
			if (!hs && hs_q && y >= 0 && k < H_TOT && k != 1184) begin $sformat(msg, "%0s: HS fell at %0d", name, k); fail(msg); end
			if (hs && !hs_q && y >= 0 && k < H_TOT && k != 1320) begin $sformat(msg, "%0s: HS rose at %0d", name, k); fail(msg); end
			if (de) begin
				model(k, y);
				in_osd = menu && k >= OX0 && k < OX0 + OXW && y >= OY0 && y < OY0 + OYH;
				if (in_osd) begin
					n_osd = n_osd + 1;
					if (pix !== fg && pix !== bg) begin
						n_bad = n_bad + 1;
						if (n_bad <= 3) begin $sformat(msg, "%0s: (%0d,%0d) in the menu window: %06h", name, k, y, pix); fail(msg); end
					end
				end else begin
					if (menu) want = {1'b0, want[23:17], 1'b0, want[15:9], 1'b0, want[7:1]};   // dimmed
					if (pix !== want) begin
						n_bad = n_bad + 1;
						if (n_bad <= 3) begin $sformat(msg, "%0s: DE pixel (%0d,%0d): %06h, want %06h", name, k, y, pix, want); fail(msg); end
					end
				end
				k = k + 1;
			end else if (y >= 0) k = k + 1;   // keep counting past DE, for HS
			if (!hs && hs_q && y >= 0) n_lines = n_lines + 1;
			if (vs != vs_q && (hs || !hs_q)) fail("VS edge is not aligned to HS leading edge");
			if (vs && !vs_q) vs_rise = n_lines;
			if (!vs && vs_q) vs_fall = n_lines;
			de_q = de; hs_q = hs; vs_q = vs;
		end
		if (y != 599) begin $sformat(msg, "%0s: %0d DE lines", name, y + 1); fail(msg); end
		// lines counted by HS falls from the first DE line: VS rises after line 602's fall
		if (vs_rise != 603 || vs_fall != 609) begin $sformat(msg, "%0s: VS from line %0d to %0d", name, vs_rise, vs_fall); fail(msg); end
		if (menu) $display("%0s: 600 DE lines of 1024, %0d wrong, %0d menu-window pixels", name, n_bad, n_osd);
		else $display("%0s: 600 DE lines of 1024, %0d wrong", name, n_bad);
		if (menu && n_osd != OXW * OYH) fail("menu window size");
	end
endtask

integer c;
initial begin
	// the menu's cells: char 'A', attr 0x1F
	for (c = 0; c < 32 * 14; c = c + 1) begin
		@(posedge clk); osd_wr <= 1; osd_wa <= c * 2; osd_wd <= 8'h41;
		@(posedge clk); osd_wa <= c * 2 + 1; osd_wd <= 8'h1F;
	end
	@(posedge clk); osd_wr <= 0;
	frame(4'b0000, 0, "8:7");
	frame(4'b0001, 0, "4:3");
	frame(4'b0100, 0, "Stretch");
	frame(4'b0110, 0, "Stretch sharp");
	frame(4'b0100, 1, "Stretch + menu");
	frame(4'b0000, 1, "8:7 + menu");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
