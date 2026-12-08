`timescale 1ns / 1ps
// The SAM's video address counter (src/sam/coco_vcounter.v) driven by the
// video timing (src/video/coco_vtiming.v), with coco_sam fetching through
// ../tangLoader's tl_sdram (single-access mode) and its SDRAM model.
// docs/SAM_TIMING.md, "Video address counter and the video chip's timing".
//
// Checks:
//   1. The counter against a model in this file, every clock. The model is
//      written as events, stage by stage, from the design text.
//   2. Addresses from the screen layouts, not from either model. At each
//      DA0 transition on an active line, the address presented is
//      base(line) + byte, for the displayed bytes:
//        matched modes 0-6: F*512 + (line / lines per row) * row bytes
//          (0: 32 B, 12 lines; 1: 16, 3; 2: 32, 3; 3: 16, 2; 4: 32, 2;
//           5: 16, 1; 6: 32, 1)
//        SAM mode 5 with a 32-byte video mode: F*512 + 48 * line
//        mode 7: F*512 + 2 + 42 * line (32-byte) or 22 * line (16-byte)
//      These run on "clean" frames: the mode and F set inside the previous
//      frame's FS-low band (line 230) and not changed since. So each clean
//      frame also starts at F*512 (mode 7: + 2).
//   3. The fetch deadline: every DA0 transition on an active line consumes
//      the byte for the address presented before it. That byte must have
//      come back through the V slot and the SDRAM, for that address, after
//      the address was presented, with the right data. Covers the first
//      displayed byte and both cadences.
// Dirty frames change V2-V0, F and the cadence at random E-fall-like edges
// (τ6, τE, τF), including mid-line and while HS is low, up to line 228;
// only check 1 runs on them.
// The CPU side makes RAM reads and rate changes (slow, address-dependent,
// fast), so the V slot shares the SDRAM with CPU slots.
//
// Plusargs: +seed=N +frames=N
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz

integer seed = 1, seed0 = 1, n_frames = 26;

// ---- master edges --------------------------------------------------------------
integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 119472 >= 480625) begin acc <= acc + 119472 - 480625; m_en <= 1; end
	else begin acc <= acc + 119472; m_en <= 0; end
end

// ---- SAM, SDRAM -------------------------------------------------------------------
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
	pat = a[7:0] ^ a[15:8] ^ 8'hA5;
endfunction

// ---- video timing and the counter ---------------------------------------------------
reg        long_cycle = 0;
reg  [2:0] v = 0;
reg  [6:0] f = 0;
wire       da0, hs, fs, active;
wire [8:0] line;
wire [5:0] cyc;
coco_vtiming vt (.clk(clk), .m_en(m_en), .tau(tau), .long_cycle(long_cycle),
	.da0(da0), .hs(hs), .fs(fs), .line(line), .cyc(cyc), .active(active));
coco_vcounter vc (.clk(clk), .da0(da0), .hs(hs), .v(v), .f(f), .addr(vaddr));

// ---- errors -------------------------------------------------------------------------
integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin
		errors = errors + 1;
		if (errors <= 12) $display("ERROR at %0t (line %0d cyc %0d, v %0d, f %0d, long %0d): %0s",
			$time, line, cyc, v, f, long_cycle, m);
	end
endtask

// ---- 0. the timing checker, by counted master edges ----------------------------------
// Independent of coco_vtiming: it counts master edges from one anchor, the first
// τ3 edge (line 217, cycle 0, since the sequencer starts at line 216 cycle 56), and
// from then on uses only its own count. A line is 912 master edges (57 machine
// cycles, 228 video-chip clocks), a frame 262 lines. Positions within a line, in
// master edges from HS rising: HS falls at 848 (cycle 53, 16 clocks low); DA0
// transitions at 16c + 8 (cycle c's τB) for c = 6-46, even c only in 16-byte
// modes, on lines 25-216 while FS is high. At HS falling DA0 goes to ~FS; FS
// falls there on line 216 and rises there on line 248.
// (a) builds the expected HS, FS, DA0, line and cycle and compares them with the
//     sequencer's outputs every clock;
// (b) measures the sequencer's own edges: HS rise to rise, HS low width, FS
//     fall to fall, FS low width, and DA0 transitions per line by cadence.
integer tp = -1, tl = 217;              // master edge in the line (0 = HS rising), line
reg     x_hs = 0, x_fs = 0, x_da0 = 1;
integer me = 0;                         // master edges since start
integer t_hsr = -1, t_hsf = -1, t_fsf = -1, t_fsr = -1;
integer l_tr = 0, l_lc = 0, l_lcchg = 0, l_line = -1;
integer n_tlines = 0, n_tl32 = 0, n_tl16 = 0, n_tblank = 0, n_tfs = 0, n_hsw = 0;
reg     q_hs = 0, q_fs = 0, q_da0 = 1, q_long = 0;
integer t_exp;
always @(posedge clk) begin
	// (a) compare (the sequencer's outputs here are from the previous edge, as are ours)
	if (hs !== x_hs || fs !== x_fs || da0 !== x_da0) begin
		$sformat(msg, "timing: at master edge %0d of line %0d: hs %b fs %b da0 %b, expected %b %b %b",
			tp, tl, hs, fs, da0, x_hs, x_fs, x_da0);
		fail(msg);
	end
	if (tp >= 0 && (line !== tl[8:0] || cyc !== tp / 16)) begin
		$sformat(msg, "timing: line/cycle %0d/%0d, expected %0d/%0d", line, cyc, tl, tp / 16);
		fail(msg);
	end
	// (b) the sequencer's own edges, in master edges
	if (hs & ~q_hs) begin
		if (t_hsr >= 0 && me - t_hsr != 912) begin
			$sformat(msg, "timing: HS rise to rise %0d master edges, expected 912", me - t_hsr); fail(msg);
		end
		// the line that just ended: DA0 transitions, if its cadence held
		if (l_line >= 0 && !l_lcchg) begin
			t_exp = (l_line >= 25 && l_line <= 215) ? (l_lc ? 22 : 42) :
			        (l_line == 216) ? (l_lc ? 21 : 41) : (l_line == 248) ? 1 : 0;
			if (l_tr != t_exp) begin
				$sformat(msg, "timing: line %0d (%0s) had %0d DA0 transitions, expected %0d",
					l_line, l_lc ? "16-byte" : "32-byte", l_tr, t_exp); fail(msg);
			end
			n_tlines = n_tlines + 1;
			if (l_line >= 25 && l_line <= 216) begin if (l_lc) n_tl16 = n_tl16 + 1; else n_tl32 = n_tl32 + 1; end
			else if (l_tr != 0) n_tblank = n_tblank + 1;
		end
		t_hsr = me; l_tr = 0; l_lc = long_cycle; l_lcchg = 0; l_line = tl;
	end
	if (~hs & q_hs) begin
		t_hsf = me; n_hsw = n_hsw + 1;
		if (me - t_hsr != 848) begin
			$sformat(msg, "timing: HS rise to fall %0d master edges, expected 848 (low for 16 clocks)", me - t_hsr); fail(msg);
		end
	end
	if (~fs & q_fs) begin
		if (me != t_hsf) fail("timing: FS fell away from HS falling");
		if (t_fsf >= 0 && me - t_fsf != 262 * 912) begin
			$sformat(msg, "timing: FS fall to fall %0d master edges, expected 262 lines", me - t_fsf); fail(msg);
		end
		if (l_line != 216) begin $sformat(msg, "timing: FS fell on line %0d, expected 216", l_line); fail(msg); end
		t_fsf = me; n_tfs = n_tfs + 1;
	end
	if (fs & ~q_fs) begin
		if (me != t_hsf) fail("timing: FS rose away from HS falling");
		if (t_fsf >= 0 && me - t_fsf != 32 * 912) begin
			$sformat(msg, "timing: FS low %0d master edges, expected 32 lines", me - t_fsf); fail(msg);
		end
		if (l_line != 248) begin $sformat(msg, "timing: FS rose on line %0d, expected 248", l_line); fail(msg); end
	end
	if (da0 !== q_da0) l_tr = l_tr + 1;
	if (long_cycle !== q_long) l_lcchg = 1;
	q_hs = hs; q_fs = fs; q_da0 = da0; q_long = long_cycle;
	// (a) step our own timing on a master edge
	if (m_en) begin
		me = me + 1;
		if (tp < 0) begin
			if (tau + 4'd1 == 4'h3) begin tp = 0; tl = 217; end
		end else begin
			tp = tp + 1;
			if (tp == 912) begin tp = 0; tl = (tl == 261) ? 0 : tl + 1; end
		end
		if (tp >= 0 && tp % 16 == 0 && tau + 4'd1 != 4'h3) fail("timing: a machine cycle start is off the SAM's τ3 edge");
		if (tp == 0) x_hs = 1;
		if (tp == 848) begin
			x_hs = 0;
			if (tl == 216) x_fs = 0; else if (tl == 248) x_fs = 1;
			x_da0 = ~x_fs;
		end
		if (tp >= 0 && tp % 16 == 8 && tp / 16 >= 6 && tp / 16 <= 46 && tl >= 25 && tl <= 216 && x_fs &&
		    (!long_cycle || (tp / 16) % 2 == 0))
			x_da0 = ~x_da0;
	end
end

// ---- 1. the model, by events --------------------------------------------------------
integer mB13 = 0, mB4 = 0, mHi = 0, mX2 = 0, mX3 = 0, mY2 = 0, mY3 = 0, mY4 = 0;
integer mPd0 = 1, mPhs = 0, mPx = 0, mPy = 0;
integer held3, held4, xo, yo;
function integer xsel(input integer mode, input integer b13, input integer x2, input integer x3);
	xsel = (mode == 1) ? (x3 == 2) : (mode == 3) ? x2 : (b13 >= 4);
endfunction
function integer ysel(input integer mode, input integer b4, input integer y2, input integer y3, input integer y4);
	ysel = (mode == 0) ? (y4 >= 2) : (mode == 2) ? (y3 == 2) : (mode == 4) ? y2 : b4;
endfunction
task m_clock_y;             // B4 fell
	begin
		mY2 = 1 - mY2;
		if (mY3 == 2) begin mY3 = 0; mY4 = (mY4 + 1) % 4; end
		else mY3 = mY3 + 1;
	end
endtask
task m_clock_x;             // B3 fell
	begin
		mX2 = 1 - mX2;
		mX3 = (mX3 + 1) % 3;
	end
endtask
task m_step(input integer d0, input integer h, input integer mode, input integer ff);
	begin
		if (h && !mPhs && d0) begin                        // VP
			mB13 = 0; mB4 = 0; mHi = ff * 16;
			mX2 = 0; mX3 = 0; mY2 = 0; mY3 = 0; mY4 = 0; mPx = 0; mPy = 0;
		end else begin
			held3 = !h && mode != 7;
			held4 = !h && (mode % 2) == 0;
			// B1-B3
			if (held3) begin
				if (mB13 >= 4) m_clock_x;
				mB13 = 0;
			end else if (mPd0 && !d0) begin
				if (mB13 == 7) begin mB13 = 0; m_clock_x; end
				else mB13 = mB13 + 1;
			end
			// B4
			xo = xsel(mode, mB13, mX2, mX3);
			if (held4) begin
				if (mB4) m_clock_y;
				mB4 = 0;
			end else if (mPx && !xo) begin
				if (mB4) begin mB4 = 0; m_clock_y; end
				else mB4 = 1;
			end
			mPx = xo;
			// B5-B15
			yo = ysel(mode, mB4, mY2, mY3, mY4);
			if (mPy && !yo) mHi = (mHi + 1) % 2048;
			mPy = yo;
		end
		mPd0 = d0; mPhs = h;
	end
endtask
function [15:0] m_addr(input integer d0);
	m_addr = mHi * 32 + mB4 * 16 + mB13 * 2 + d0;
endfunction

// ---- stimulus: configs per frame, mode changes, the CPU side --------------------------
// frame plan (index = frame % 12): 0-6 matched modes, 7 the 48-byte
// mismatch, 8-9 mode 7 (32-byte, 16-byte), 10-11 dirty
integer frame = 0, plan = 0, plan_next = 0;
reg     clean = 0, clean_next = 0, dirty = 0;
integer r;
function [0:0] plan_long(input integer p);
	plan_long = (p == 1 || p == 3 || p == 5 || p == 9);
endfunction
function [2:0] plan_v(input integer p);
	plan_v = (p <= 6) ? p[2:0] : (p == 7) ? 3'd5 : 3'd7;
endfunction
always @(posedge clk) begin
	if (m_en && tau == 4'h2 && cyc == 6'd56 && line == 9'd261) begin   // a new frame starts (τ3 edge next)
		frame = frame + 1;
		clean = clean_next;
		dirty = (plan_next >= 10);
		plan = plan_next;
	end
	// line 230, inside FS low: set up the next frame
	if (m_en && tau == 4'h6 && line == 9'd230 && cyc == 6'd10) begin
		plan_next = (frame + 1) % 12;
		r = $random(seed);
		f <= r[6:0];
		long_cycle <= plan_long(plan_next);
		v <= plan_v(plan_next);
		clean_next = (plan_next < 10);
	end
	// dirty frames: random mode / F / cadence changes at E-fall-like edges
	if (dirty && m_en && (tau == 4'h5 || tau == 4'hD || tau == 4'hE) && line < 9'd228) begin   // stop before the next frame's setup
		r = $random(seed);
		if ((r & 32'h7ff) == 0) v <= $random(seed);
		if ((r & 32'hfff) == 1) f <= $random(seed);
		if ((r & 32'h1fff) == 2) long_cycle <= ~long_cycle;
		// while HS is low, more often
		if (!hs && (r & 32'h3f) == 3) v <= $random(seed);
	end
	// the CPU side: RAM reads and rate changes, set after each E fall
	if (e_fall) begin
		r = $random(seed);
		c_rnw <= 1;
		case (r & 32'hf)
			0: begin c_addr <= 16'hFFD7; c_rnw <= 0; end      // R0 set: address-dependent
			1: begin c_addr <= 16'hFFD9; c_rnw <= 0; end      // R1 set: fast
			2: begin c_addr <= 16'hFFD8; c_rnw <= 0; end      // R1 clear
			3: begin c_addr <= 16'hFFD6; c_rnw <= 0; end      // R0 clear
			4, 5, 6, 7, 8, 9: c_addr <= $random(seed) & 16'h7FFF;   // RAM reads
			default: c_addr <= 16'hA000 | ($random(seed) & 16'h1FFF); // ROM
		endcase
	end
end

// ---- checks -----------------------------------------------------------------------------
reg  [15:0] q_addr = 0;              // the V slot's request in flight
reg         q_pend = 0;
reg  [15:0] got_addr = 16'hFFFF;     // the last byte back from the V slot
reg  [7:0]  got_data = 0;
time        got_t = 0, pres_t = 0;
reg  [15:0] prev_vaddr = 0;
integer     tr_k = 0;                // DA0 transitions so far on this line
integer     n_trans = 0, n_first = 0, n_long = 0, n_short = 0, n_spec = 0, n_carry = 0;
integer     n_frame_start = 0, n_m7 = 0, n_dirty = 0, n_fast = 0, n_hold_mode = 0;
integer     a_line, base, exp_a, bytes;
reg  [2:0]  v_q;

always @(posedge clk) begin
	// model step, then compare (the counter's registers now hold the step
	// for last clock's inputs)
	if (vaddr !== m_addr(da0)) begin
		$sformat(msg, "counter %h, model %h", vaddr, m_addr(da0));
		fail(msg);
	end
	m_step(da0, hs, v, f);
	// HS low with a mode change: count it (coverage)
	v_q <= v;
	if (!hs && v != v_q) n_hold_mode = n_hold_mode + 1;
	if (sam_reg[12]) n_fast = n_fast + 1;
	if (dirty) n_dirty = n_dirty + 1;

	// when the presented address changed
	if (vaddr != prev_vaddr) pres_t = $time;
	prev_vaddr <= vaddr;

	// the V slot: request and return
	if (sam.slot_v && sd_ready) begin q_addr <= vaddr; q_pend <= 1; end
	if (vid_valid) begin
		if (!q_pend) fail("video byte with no request");
		got_addr <= q_addr; got_data <= vid_q; got_t <= $time; q_pend <= 0;
		if (vid_q !== pat(q_addr)) begin
			$sformat(msg, "video byte for %h is %h, expected %h", q_addr, vid_q, pat(q_addr));
			fail(msg);
		end
	end

	// a DA0 transition on an active line consumes the byte presented before it
	if (m_en && tau == 4'hA && active && fs && cyc >= 6 && cyc <= 46 && (!long_cycle || !cyc[0])) begin
		if (cyc == 6) tr_k = 0;
		// 3. the deadline (from the first full frame, SDRAM ready long since)
		// (not on dirty frames: a mode change there can move the address
		// between the fetch and the transition, which is real behavior)
		if (frame >= 2 && !dirty) begin
			n_trans = n_trans + 1;
			if (cyc == 6) n_first = n_first + 1;
			if (long_cycle) n_long = n_long + 1; else n_short = n_short + 1;
			if (got_addr !== vaddr || got_t <= pres_t) begin
				$sformat(msg, "deadline: presented %h since %0t, last byte back for %h at %0t",
					vaddr, pres_t, got_addr, got_t);
				fail(msg);
			end
		end
		// 2. the layouts, on clean frames
		if (clean && frame >= 2) begin
			a_line = line - 25;
			bytes  = long_cycle ? 16 : 32;
			case (plan)
				0: base = (a_line / 12) * 32;
				1: base = (a_line / 3) * 16;
				2: base = (a_line / 3) * 32;
				3: base = (a_line / 2) * 16;
				4: base = (a_line / 2) * 32;
				5: base = a_line * 16;
				6: base = a_line * 32;
				7: base = a_line * 48;
				8: base = 2 + a_line * 42;
				default: base = 2 + a_line * 22;
			endcase
			exp_a = (f * 512 + base + tr_k) % 65536;
			if (tr_k < bytes) begin
				n_spec = n_spec + 1;
				if (plan == 7) n_carry = n_carry + 1;
				if (plan >= 8) n_m7 = n_m7 + 1;
				if (a_line == 0 && tr_k == 0) n_frame_start = n_frame_start + 1;
				if (vaddr !== exp_a[15:0]) begin
					$sformat(msg, "layout (plan %0d): line %0d byte %0d presented %h, expected %h",
						plan, a_line, tr_k, vaddr, exp_a[15:0]);
					fail(msg);
				end
			end
		end
		tr_k = tr_k + 1;
	end
	if (port_err) fail("SDRAM port error");
	if (err_miss) fail("err_miss");
end

// ---- run ------------------------------------------------------------------------------
integer i;
initial begin
	if ($value$plusargs("seed=%d", seed)) ;
	seed0 = seed;
	if ($value$plusargs("frames=%d", n_frames)) ;
	for (i = 0; i < 16384; i = i + 1)
		mem.mem[i] = {pat(4*i + 3), pat(4*i + 2), pat(4*i + 1), pat(4*i)};
	// the first frame: plan 0
	repeat (10) @(posedge clk);
	sd_rst <= 0;
	wait (frame == n_frames);
	$display("seed %0d: %0d frames; %0d DA0 transitions checked against the fetch deadline (first bytes %0d, 16-byte %0d, 32-byte %0d)",
		seed0, frame, n_trans, n_first, n_long, n_short);
	$display("  layout checks %0d (48-byte mismatch %0d, mode 7 %0d, frame starts %0d); dirty-frame clocks %0d, mode changes during HS low %0d, fast-rate clocks %0d; SDRAM model errors %0d",
		n_spec, n_carry, n_m7, n_frame_start, n_dirty, n_hold_mode, n_fast, mem.errors);
	$display("  timing: %0d lines' DA0 counts checked (32-byte picture %0d, 16-byte picture %0d, blanking with transitions %0d), %0d HS widths, %0d frames by FS; waveform compared every clock",
		n_tlines, n_tl32, n_tl16, n_tblank, n_hsw, n_tfs);
	if (mem.errors != 0) fail("SDRAM model errors");
	if (n_first == 0 || n_long == 0 || n_short == 0 || n_carry == 0 || n_m7 == 0 || n_frame_start < 8 ||
	    n_dirty == 0 || n_hold_mode == 0 || n_fast == 0 ||
	    n_tl32 == 0 || n_tl16 == 0 || n_tblank == 0 || n_tfs < 2)
		fail("coverage: something above didn't come up");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end

endmodule
