`timescale 1ns / 1ps
// coco_scaler (docs/VIDEO.md, "Scaling and aspect") on the screen's real
// counters, against a model computed from each screen pixel's position:
//   - the window: 8:7 640 x 480 at (192, 60), 4:3 800 x 600 at (112, 0),
//     Stretch 1024 x 600 at (0, 0); black outside it, and everywhere while
//     the ring isn't valid;
//   - across: screen pixel x covers source [x * n / d, (x + 1) * n / d)
//     (n / d = 1/2, 2/5, 5/16); it shows the column it starts in, mixed by
//     area with the next one when it straddles (smooth), in quarters
//     rounded; sharp never mixes;
//   - down: 8:7 row y / 2; 4:3 and Stretch rows r, r, r/r+1 (half and half,
//     smooth; r when sharp), r+1, r+1 for each five lines;
//   - the mix and rounding as the blend: (a * (4 - h) + b * h) / 4 per
//     channel, and with the row mix (top + bottom) / 8.
// The ring holds random palette indices (0-79); a static ring, so rows k
// and k + 48 are the same slot, refilled before each frame (after the last
// frame's fetches), so a row not fetched for this frame shows. Every pixel of
// a whole frame in each mode.
// The output's delay from hx is measured on the first mode and must be the
// same in all.
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;
localparam H_TOT = 1502, V_TOT = 640;
reg [10:0] hx = 0; reg [9:0] vy = 0;
always @(posedge clk) begin
	hx <= hx == H_TOT - 1 ? 11'd0 : hx + 1'd1;
	if (hx == H_TOT - 1) vy <= vy == V_TOT - 1 ? 10'd0 : vy + 1'd1;
end
reg [3:0] opt = 0; reg valid = 0;
reg psel = 0, psel_next = 0;   // the Colors option: set with opt, mid-blank
reg [7:0] ring [0:15359];
wire [13:0] raddr; reg [7:0] rq = 0;
always @(posedge clk) rq <= ring[raddr];
wire [23:0] rgb; wire rgb_on;
coco_scaler #(.H_TOT(H_TOT), .V_TOT(V_TOT)) dut (.clk(clk), .hx(hx), .vy(vy), .opt(opt), .pal_sel(psel), .valid(valid),
	.ring_addr(raddr), .ring_q(rq), .rgb(rgb), .rgb_on(rgb_on));

reg [23:0] pal [0:255];   // Vivid at 0-79, MAME at 128-207
initial $readmemh(`COCO_PALETTE_HEX, pal);

integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin errors = errors + 1; if (errors <= 25) $display("ERROR: %0s", m); end
endtask

// ---- the model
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
function [9:0] mx(input [7:0] a, input [7:0] b, input integer h); mx = a * (4 - h) + b * h; endfunction
reg [23:0] want;
task model(input integer x, input integer y);
	integer st, c, over, h, r, vmix, k, t, m;
	reg [23:0] a, b, cc, d;
	begin
		st = x * hn; c = st / hd; over = st + hn - (c + 1) * hd;
		h = (sharp || over <= 0) ? 0 : (4 * over + hn / 2) / hn;
		if (h > 3) h = 3;
		if (!fill) begin r = y / 2; vmix = 0; end
		else begin
			r = (y / 5) * 2 + ((y % 5) >= 3 ? 1 : 0);
			vmix = !sharp && (y % 5) == 2;
		end
		a = pal[psel * 128 + src(r, c)]; b = pal[psel * 128 + src(r, c + (h ? 1 : 0))];
		cc = pal[psel * 128 + src(r + 1, c)]; d = pal[psel * 128 + src(r + 1, c + (h ? 1 : 0))];
		for (k = 0; k < 3; k = k + 1) begin
			t = mx(a[8 * k +: 8], b[8 * k +: 8], h);
			m = mx(cc[8 * k +: 8], d[8 * k +: 8], h);
			want[8 * k +: 8] = vmix ? (t + 0 + m) / 8 : t / 4;   // integers: t + m needs 11 bits
		end
	end
endtask

// ---- one frame in a mode: every screen clock
integer lat = -1, n_pix, n_bad, n_out, n_modes = 0, i;
integer sx, sy, xr, yr;
task frame(input [3:0] o);
	begin
		mode_geom(o);
		@(posedge clk); while (!(hx == 0 && vy == 610)) @(posedge clk);   // set mid-blank, as the top latches at 600
		opt = o; psel = psel_next;
		for (i = 0; i < 15360; i = i + 1) ring[i] = $urandom % 80;     // fresh rows: a row left from the last frame shows
		while (!(hx == 0 && vy == 0)) @(posedge clk);                     // the frame
		n_pix = 0; n_bad = 0; n_out = 0;
		repeat (H_TOT * V_TOT) begin
			@(posedge clk); #1;
			// the screen position this output is for: lat clocks back
			sx = hx - lat; sy = vy;
			if (sx < 0) begin sx = sx + H_TOT; sy = sy - 1; end
			if (sy < 0) sy = sy + V_TOT;
			xr = sx - x0; yr = sy - y0;
			if (sx < H_TOT && xr >= 0 && xr < xw && yr >= 0 && yr < yh && sy < 600) begin
				if (!rgb_on) begin n_bad = n_bad + 1; if (n_bad <= 3) begin $sformat(msg, "mode %0d: (%0d,%0d) in the window but off", o, xr, yr); fail(msg); end end
				else begin
					model(xr, yr);
					if (rgb !== want) begin
						n_bad = n_bad + 1;
						if (n_bad <= 3) begin $sformat(msg, "mode %0d: pixel (%0d,%0d): %06h, want %06h", o, xr, yr, rgb, want); fail(msg); end
					end
				end
				n_pix = n_pix + 1;
			end else if (rgb_on) begin
				n_out = n_out + 1;
				if (n_out <= 3) begin $sformat(msg, "mode %0d: on outside the window at screen (%0d,%0d)", o, sx, sy); fail(msg); end
			end
		end
		$display("mode %0d (%0s%0s%0s): %0d window pixels, %0d wrong, %0d on outside", o,
			stretch ? "Stretch" : fill ? "4:3" : "8:7", sharp ? ", sharp" : "", psel ? ", MAME colors" : "", n_pix, n_bad, n_out);
		if (n_pix != xw * yh) fail("window size");
		n_modes = n_modes + 1;
	end
endtask

integer t_on, ok_found;
initial begin
	for (i = 0; i < 15360; i = i + 1) ring[i] = $urandom % 80;
	// not valid: nothing shows for a whole frame
	repeat (H_TOT * V_TOT + 10) begin @(posedge clk); if (rgb_on) fail("on while not valid"); end
	valid = 1;
	// the delay: where 8:7's first window pixel comes out (screen (192, 60))
	while (!(hx == 0 && vy == 0)) @(posedge clk);
	@(posedge clk); #1; while (!rgb_on) begin @(posedge clk); #1; end
	#1; lat = (hx + H_TOT - 192) % H_TOT;
	if (vy != 60) begin $sformat(msg, "first pixel on line %0d", vy); fail(msg); end
	$display("output delay %0d clocks from hx", lat);
	if (lat != dut.LAT) begin $sformat(msg, "delay %0d, the module says LAT = %0d", lat, dut.LAT); fail(msg); end
	frame(4'b0000); frame(4'b0010);           // 8:7 smooth, sharp
	frame(4'b0001); frame(4'b0011);           // 4:3
	frame(4'b0100); frame(4'b0110);           // Stretch
	psel_next = 1;                             // Colors=MAME: the second palette, blended too
	frame(4'b0001); frame(4'b0000);
	psel_next = 0; frame(4'b0001);             // and back
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
