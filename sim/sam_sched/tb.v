`timescale 1ns / 1ps
// Targeted test of src/sam/coco_sam.v: the SAM's cycle timing and RAM
// access schedule (docs/SAM_TIMING.md, "Verify").
//
// A synthetic bus master stands in for the 6809, so every rate, map type
// and transition comes up often. Like the CPU, it changes its outputs at
// the E fall and shows a garbage address for two clocks before the real
// one, which catches a latch taken too early. The checker keeps its own
// model of the machine cycle, the control register and the decode, and finds
// each cycle's length by search, not by the scheduler's formulas.
//
// sdram_port is a model of the single-access port tl_sdram is to gain:
// busy 7 clocks for a read, 8 for a write, 5 for a refresh; a read's word
// returns 6 clocks after the request. A request while busy is an error.
//
// SDRAM initialization: the port starts unready for a random time (as long
// as tl_sdram's 200 us wait and beyond), and goes unready again at random
// moments (a re-initialization), mid-cycle included. While it is unready the
// port drops any read in flight, and a request is an error.
//
// With -DREAL_SDRAM the port is the real controller instead:
// ../tangLoader's tl_sdram in single-access mode (SINGLE = 1) with its SDRAM
// model, which checks command timing. Ready is then tl_sdram's init_done,
// and the re-initializations are resets of the controller (each one its
// full 200 us initialization). sa_err stands in for the port model's
// request-while-busy check.
//
// Checks:
//   - E and Q edges on the master edges the timing table gives; nothing else
//   - each RAM cycle: exactly one CPU access, right address, direction, lane
//     and data; read data correct at the E fall; writes reach the port
//   - no CPU access in non-RAM cycles
//   - the video byte: correct, and back before the next τF edge
//   - refresh at least every 7.8 us (450 clocks), through pause and resets
//   - control register writes land at the write cycle's E fall and take
//     effect from the next cycle
//   - a pause ends at a τF edge
//   - nothing reaches the port, and no CPU cycle starts, while the SDRAM is
//     unready; a cycle it interrupts makes at most the access it already
//     made and isn't flagged as a miss; refresh restarts within 450 clocks
//     of ready; every run includes initialization periods
//
// Plusargs: +seed=N +mc=N (machine cycles) +mem=64|32|16

module tb;

reg clk = 0;
always #8.6806 clk = ~clk;          // 57.6 MHz (the SDRAM model checks real time)

integer seed = 1, seed0 = 1, n_mc = 200000, memk = 64;
reg [15:0] ram_mask = 16'hFFFF;

// ---- master edges: 57.6 MHz to 14.318181 MHz, the ratio counter ----------
integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 119472 >= 480625) begin acc <= acc + 119472 - 480625; m_en <= 1; end
	else begin acc <= acc + 119472; m_en <= 0; end
end

// ---- DUT ------------------------------------------------------------------
reg         sam_clr = 1, run = 1, rdy_m = 0;
wire        rdy;                       // SDRAM ready
reg         sd_rst = 1;                // REAL_SDRAM: the controller's reset
reg  [15:0] m_addr = 16'hFFFF;
reg         m_rnw = 1;
reg  [7:0]  m_dout = 0;
reg         vid_req = 0;
reg  [15:0] vid_addr = 0;
wire        e_fall, q_fall, e_rise, q_rise, E, Q;
wire        tr_valid, tr_rnw, tr_ram, vid_valid, err_miss;
wire [15:0] tr_addr, sam_reg;
wire [7:0]  tr_wdata, ram_q, vid_q;
wire [2:0]  sel;
wire [3:0]  tau;
wire        sd_req, sd_we, sd_ref, sd_rvalid;
wire [20:0] sd_addr;
wire [31:0] sd_wdata, sd_rdata;
wire [3:0]  sd_be;
wire [1:0]  sd_tag;

coco_sam dut (
	.clk(clk), .m_en(m_en), .sam_clr(sam_clr), .run(run), .sd_ready(rdy), .clr_start(1'b0), .clearing(),
	.cpu_addr(m_addr), .cpu_rnw(m_rnw), .cpu_dout(m_dout),
	.e_fall(e_fall), .q_fall(q_fall), .e_rise(e_rise), .q_rise(q_rise), .E(E), .Q(Q),
	.tr_valid(tr_valid), .tr_addr(tr_addr), .tr_rnw(tr_rnw), .tr_wdata(tr_wdata),
	.tr_ram(tr_ram), .sel(sel), .ram_q(ram_q), .sam_reg(sam_reg), .tau(tau),
	.ram_mask(ram_mask),
	.vid_req(vid_req), .vid_addr(vid_addr), .vid_valid(vid_valid), .vid_q(vid_q),
	.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr),
	.sd_wdata(sd_wdata), .sd_be(sd_be), .sd_tag(sd_tag),
	.sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata), .err_miss(err_miss));

`ifdef REAL_SDRAM
wire sclk, cke, cs_n, ras_n, cas_n, we_n; wire [10:0] sa; wire [1:0] sba; wire [3:0] dqm; wire [31:0] dq;
wire port_err;
tl_sdram #(.RD_NEG(`RD_NEG), .SINGLE(1)) ctl (.clk(clk), .rst(sd_rst), .init_done(rdy),
	.wr_req(1'b0), .wr_addr(21'd0), .wr_data(32'd0), .wr_be(4'd0), .wr_ack(),
	.rd_req(1'b0), .rd_row(13'd0), .rd_ack(), .rd_valid(sd_rvalid), .rd_col(), .rd_data(sd_rdata), .rd_done(),
	.sa_req(sd_req), .sa_we(sd_we), .sa_ref(sd_ref), .sa_addr(sd_addr), .sa_wdata(sd_wdata),
	.sa_be(sd_be), .sa_err(port_err),
	.sdram_clk(sclk), .sdram_cke(cke), .sdram_cs_n(cs_n), .sdram_ras_n(ras_n), .sdram_cas_n(cas_n), .sdram_we_n(we_n),
	.sdram_addr(sa), .sdram_ba(sba), .sdram_dqm(dqm), .sdram_dq(dq));
sdram_model mem (.clk(sclk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
	.a(sa), .ba(sba), .dqm(dqm), .dq(dq));
`else
assign rdy = rdy_m;
wire port_err;
sdram_port port (
	.clk(clk), .ready(rdy), .req(sd_req), .we(sd_we), .ref_(sd_ref), .addr(sd_addr),
	.wdata(sd_wdata), .be(sd_be), .rvalid(sd_rvalid), .rdata(sd_rdata), .err(port_err));
`endif

// ---- errors -------------------------------------------------------------------
integer errors = 0;
task fail(input [8*120-1:0] msg);
	begin
		errors = errors + 1;
		if (errors <= 12) $display("ERROR at %0t: %0s", $time, msg);
	end
endtask

// ---- checker's model ----------------------------------------------------------
reg  [3:0]  ctau = 0;                  // checker's τ
reg  [15:0] creg = 0;                  // checker's control register
reg  [7:0]  shadow [0:65535];          // RAM as the CPU should see it

// the master's transaction, as the checker knows it
reg  [15:0] x_addr = 16'hFFFF;
reg         x_rnw = 1;
reg  [7:0]  x_data = 0;

// cycle in progress, per the checker
reg         c_active = 0;
integer     c_k = 0, c_len = 0, c_t0 = 0;
reg         c_slow = 0, c_ram = 0;
reg  [15:0] c_rama = 0;
reg  [1:0]  c_rate = 0;
integer     c_access = 0;              // CPU accesses seen this cycle
reg         c_pend = 0;                // checker: cycle started, not yet timed
reg         c_lost = 0;                // the SDRAM went unready during this cycle

function integer find_len(input integer t0, input slow);
	integer L;
	begin
		L = slow ? 16 : 8;
		while (slow ? (((t0 + L) % 16) != 15) : (((t0 + L) % 8) != 6)) L = L + 1;
		find_len = L;
	end
endfunction

function c_is_ram(input [15:0] a, input [15:0] r);
	c_is_ram = r[15] ? (a < 16'hFF00) : (a < 16'h8000);
endfunction
function [15:0] c_ram_addr(input [15:0] a, input [15:0] r, input [15:0] mask);
	c_ram_addr = (r[15] ? a : {r[10] & r[14], a[14:0]}) & mask;
endfunction
// device select, from Figure 16 written as address ranges (independent of
// the bit tests in coco_sam's dev_sel)
function [2:0] c_sel(input [15:0] a, input rnw, input t);
	if      (a >= 16'hFFE0) c_sel = 2;                 // vectors, from the BASIC ROM
	else if (a >= 16'hFF60) c_sel = 7;                 // FF60-FFDF
	else if (a >= 16'hFF40) c_sel = 6;                 // cartridge SCS
	else if (a >= 16'hFF20) c_sel = 5;                 // PIA1
	else if (a >= 16'hFF00) c_sel = 4;                 // PIA0
	else if (a <  16'h8000) c_sel = rnw ? 0 : 7;       // RAM read; writes select nothing
	else if (t && rnw)      c_sel = 0;                 // map type 1: RAM read
	else if (a >= 16'hC000) c_sel = 3;                 // cartridge ROM
	else if (a >= 16'hA000) c_sel = 2;                 // Color BASIC
	else                    c_sel = 1;                 // Extended BASIC
endfunction
// addresses at every decode boundary, mixed into the traffic
reg [15:0] bounds [0:20];
initial begin
	bounds[0]=16'h0000; bounds[1]=16'h7FFF; bounds[2]=16'h8000; bounds[3]=16'h9FFF;
	bounds[4]=16'hA000; bounds[5]=16'hBFFF; bounds[6]=16'hC000; bounds[7]=16'hFEFF;
	bounds[8]=16'hFF00; bounds[9]=16'hFF1F; bounds[10]=16'hFF20; bounds[11]=16'hFF3F;
	bounds[12]=16'hFF40; bounds[13]=16'hFF5F; bounds[14]=16'hFF60; bounds[15]=16'hFFBF;
	bounds[16]=16'hFFC0; bounds[17]=16'hFFDF; bounds[18]=16'hFFE0; bounds[19]=16'hFFFE;
	bounds[20]=16'hFFFF;
end
// how often each (map type, direction, select) came up, for the coverage check
integer sel_seen [0:31];
integer si, sj, n_sel;
initial for (si = 0; si < 32; si = si + 1) sel_seen[si] = 0;
function c_is_slow(input [15:0] a, input [15:0] r);
	c_is_slow = (r[12:11] == 2'b00) ||
	            (r[12:11] == 2'b01 && (a < 16'h8000 || (a >= 16'hFF00 && a <= 16'hFF1F)));
endfunction

// ---- the master: a new transaction at each E fall -----------------------------
integer r;
reg [15:0] n_addr;
reg        n_rnw;
task new_transaction;
	begin
		r = $random(seed) & 32'h7fffffff;
		case (r % 20)
			0, 1, 2, 3, 4, 5, 6: n_addr = $random(seed) & 16'h7FFF;            // low RAM
			7, 8, 9, 10:         n_addr = 16'h8000 + (($random(seed) & 32'h7fffffff) % 16'h7F00);
			11:                  n_addr = 16'hFF00 | ($random(seed) & 16'h1F);  // PIA0
			12:                  n_addr = bounds[($random(seed) & 32'h7fffffff) % 21];  // boundaries
			13, 14:              n_addr = 16'hFFC0 | ($random(seed) & 16'h1F);  // SAM register
			default:             n_addr = 16'hFFFF;                             // dead cycle
		endcase
		r = $random(seed) & 32'h7fffffff;
		n_rnw = (n_addr == 16'hFFFF) ? 1'b1 : ((n_addr[15:5] == 11'h7FE) ? (r % 4 == 0) : (r % 3 != 0));
		x_addr <= n_addr;
		x_rnw  <= n_rnw;
		x_data <= $random(seed);
	end
endtask

// outputs change at the E fall: garbage for two clocks, then the transaction
integer settle = 0;
always @(posedge clk) begin
	if (e_fall) begin
		new_transaction;
		m_addr <= $random(seed); m_rnw <= $random(seed); m_dout <= $random(seed);
		settle <= 2;
	end else if (settle != 0) begin
		settle <= settle - 1;
		if (settle == 1) begin m_addr <= x_addr; m_rnw <= x_rnw; m_dout <= x_data; end
	end
end

// ---- video requests and pause, per machine cycle -------------------------------
integer pause_left = 0;
integer mc = 0;
reg     vid_pending = 0;
reg [7:0] vid_expect = 0;
reg       sam_clr_pulse = 0;
always @(posedge clk) begin
	if (m_en && ctau == 4'hE) begin    // this edge is τF
		mc = mc + 1;
		if (vid_pending) fail("video byte not back before the next τF edge");
		r = $random(seed) & 32'h7fffffff;
		vid_req <= (r % 10) != 0;
		vid_addr <= $random(seed);
		r = $random(seed) & 32'h7fffffff;
		if (pause_left > 0) begin
			pause_left = pause_left - 1;
			if (pause_left == 0) run <= 1;
		end else if (r % 3001 == 0) begin
			run <= 0; pause_left = 1 + (($random(seed) & 32'h7fffffff) % 200);
		end
		r = $random(seed) & 32'h7fffffff;
		sam_clr <= (mc < 3) || (r % 20011 == 0);
	end
end

// ---- SDRAM ready: unready at power-up and in random re-initializations ----------
integer rdy_left = 0, n_init = 0, n_lost = 0, n_lost_ram = 0, n_cut_wr = 0;
`ifdef REAL_SDRAM
// the controller's reset: held at power-up, then pulsed now and then; ready
// (init_done) follows after the controller's own initialization
always @(posedge clk) begin
	if (rdy_left > 0) begin
		rdy_left = rdy_left - 1;
		if (rdy_left == 0) sd_rst <= 0;
	end else if (rdy && (($random(seed) & 32'h7fffffff) % 150000 == 0)) begin
		sd_rst <= 1; n_init = n_init + 1;
		rdy_left = 1 + (($random(seed) & 32'h7fffffff) % 20);
	end
end
`else
always @(posedge clk) begin
	if (rdy_left > 0) begin
		rdy_left = rdy_left - 1;
		if (rdy_left == 0) rdy_m <= 1;
	end else if (rdy && (($random(seed) & 32'h7fffffff) % 150000 == 0)) begin
		rdy_m <= 0; n_init = n_init + 1;
		// a quarter are short, so ready can come back within the same cycle
		// (tl_sdram's own initialization never does, but the contract holds)
		if ((($random(seed) & 32'h7fffffff) % 4) == 0)
			rdy_left = 1 + (($random(seed) & 32'h7fffffff) % 100);
		else
			rdy_left = 1 + (($random(seed) & 32'h7fffffff) % 12000);
	end
end
`endif

// ---- checker: timing ---------------------------------------------------------
integer lens [0:31];
integer n_ram25 = 0, n_cycles = 0, n_ram = 0, n_ca = 0, n_cb = 0, n_resume = 0, n_ad_ram_fast = 0;
integer trans [0:3];                    // slow->slow, slow->fast, fast->slow, fast->fast
reg     last_slow = 0;
integer i;
reg [8*120-1:0] msg;

always @(posedge clk) begin
	// the control register changes only at a write cycle's E fall (or reset)
	if (sam_reg !== creg) fail("control register differs from the checker's");
	// τ
	if (m_en) ctau <= ctau + 1;

	// a cycle's E/Q events
	if (m_en && c_active) begin
		c_k = c_k + 1;
		if (c_pend) fail("master edge before the cycle's length was known");
		if (q_rise !== (c_k == c_len - (c_slow ? 12 : 6))) fail("Q rise on the wrong edge");
		if (e_rise !== (c_k == c_len - (c_slow ? 8 : 4)))  fail("E rise on the wrong edge");
		if (q_fall !== (c_k == c_len - (c_slow ? 4 : 2)))  fail("Q fall on the wrong edge");
		if (e_fall !== (c_k == c_len)) begin
			$sformat(msg, "E fall: dut %b, expected at k=%0d len=%0d (k=%0d)", e_fall, c_len, c_len, c_k);
			fail(msg);
		end
	end else if (q_rise | e_rise | q_fall | e_fall)
		fail("E/Q event with no cycle in progress");

	// the end of a cycle
	if (m_en && c_active && c_k == c_len) begin
		n_cycles = n_cycles + 1;
		lens[c_len] = lens[c_len] + 1;
		if (c_lost) begin
			n_lost = n_lost + 1;
			if (c_ram) n_lost_ram = n_lost_ram + 1;
			if (c_access > (c_ram ? 1 : 0)) fail("too many accesses in a cycle the SDRAM reset interrupted");
`ifdef REAL_SDRAM
			// a write accepted up to 2 clocks before the controller's reset
			// may never reach the SDRAM (the WRITE goes out at k+2): its byte
			// is unknown, so take it from the memory
			if (c_ram && !x_rnw && c_access == 1) begin
				if (shadow[c_rama] !== mem.mem[c_rama[15:2]][c_rama[1:0]*8 +: 8]) n_cut_wr = n_cut_wr + 1;
				shadow[c_rama] = mem.mem[c_rama[15:2]][c_rama[1:0]*8 +: 8];
			end
`endif
		end else if (c_ram) begin
			n_ram = n_ram + 1;
			if (c_len == 25) n_ram25 = n_ram25 + 1;
			if (c_access != 1) begin
				$sformat(msg, "RAM cycle at %h made %0d accesses", x_addr, c_access); fail(msg);
			end
			if (x_rnw && ram_q !== shadow[c_rama]) begin
				$sformat(msg, "read %h (RAM %h): got %h, expected %h", x_addr, c_rama, ram_q, shadow[c_rama]);
				fail(msg);
			end
		end else if (c_access != 0) fail("access in a cycle that doesn't address RAM");
		if (!tr_valid) fail("transaction not valid at the E fall");
		if (tr_addr !== x_addr || tr_rnw !== x_rnw || (!x_rnw && tr_wdata !== x_data))
			fail("latched transaction differs from the master's");
		if (tr_ram !== c_ram) fail("tr_ram differs from the checker's decode");
		if (sel !== c_sel(x_addr, x_rnw, creg[15])) begin
			$sformat(msg, "sel %0d for %h %s in map type %0d, expected %0d", sel, x_addr,
			         x_rnw ? "read" : "write", creg[15], c_sel(x_addr, x_rnw, creg[15]));
			fail(msg);
		end
		sel_seen[{creg[15], x_rnw, c_sel(x_addr, x_rnw, creg[15])}] = sel_seen[{creg[15], x_rnw, c_sel(x_addr, x_rnw, creg[15])}] + 1;
		// control register write
		if (!x_rnw && x_addr[15:5] == 11'h7FE) creg[x_addr[4:1]] = x_addr[0];
		c_active = run && rdy;
	end

	// a cycle's start: at the E fall, or at a τF edge after a pause
	// the rate and length are known once the master's outputs settle; the
	// checker takes them from its own record of the transaction and register
	if (c_pend && settle == 0) begin
	c_pend = 0;
	c_rate = creg[12:11];
	c_slow = c_is_slow(x_addr, creg);
	c_len = find_len(c_t0, c_slow);
	c_ram = c_is_ram(x_addr, creg);
	c_rama = c_ram_addr(x_addr, creg, ram_mask);
	trans[{last_slow, c_slow}] = trans[{last_slow, c_slow}] + 1;
	last_slow = c_slow;
	if (c_ram && !c_slow && creg[12:11] == 2'b01) n_ad_ram_fast = n_ad_ram_fast + 1;
	end

	if ((m_en && c_active && c_k == c_len) ||
	    (m_en && !c_active && run && rdy && ctau == 4'hE)) begin
		if (!c_active) begin c_active = 1; n_resume = n_resume + 1; end
		c_k = 0;
		c_t0 = (ctau + 1) % 16;
		c_pend = 1;
		c_access = 0;
		c_lost = 0;
	end
	if (c_active && !rdy) c_lost = 1;
	if (sam_clr) creg = 0;
end

// ---- checker: port traffic --------------------------------------------------------
integer last_ref = 0, max_ref_gap = 0, clk_n = 0;
reg [1:0] lane;
reg [20:0] exp_word;
always @(posedge clk) begin
	clk_n = clk_n + 1;
	if (!rdy) begin
		if (sd_req) fail("request while the SDRAM is unready");
		last_ref = clk_n;               // refresh is owed again from ready
	end
	if (sd_req && sd_tag == 2'd2) begin
		if (!sd_ref) fail("refresh tag without sd_ref");
		if (clk_n - last_ref > max_ref_gap) max_ref_gap = clk_n - last_ref;
		last_ref = clk_n;
	end
	if (clk_n - last_ref > 450) begin fail("no refresh for 7.8 us"); last_ref = clk_n; end
	if (sd_req && sd_tag == 2'd0) begin
		c_access = c_access + 1;
		if (!c_ram) fail("CPU access in a non-RAM cycle");
		if (c_lost) fail("CPU access after the SDRAM went unready");
		if (c_len - c_k > 8) fail("CPU access more than 8 edges before the cycle's end");
		if (ctau == 4'hF) n_ca = n_ca + 1; else n_cb = n_cb + 1;
		exp_word = {7'd0, c_rama[15:2]};
		lane = c_rama[1:0];
		if (sd_addr !== exp_word) fail("CPU access to the wrong word");
		if (sd_we !== !x_rnw) fail("CPU access in the wrong direction");
		if (!x_rnw) begin
			if (sd_be !== (4'b0001 << lane) || sd_wdata[lane*8 +: 8] !== x_data)
				fail("CPU write with the wrong lane or data");
			shadow[c_rama] = x_data;
		end
	end
	if (sd_req && sd_tag == 2'd1) begin
		if (!vid_req) fail("video access without a request");
		vid_pending = 1;
		vid_expect = shadow[vid_addr & ram_mask];
	end
	if (vid_valid) begin
		if (!vid_pending) fail("video byte with nothing pending");
		if (vid_q !== vid_expect) fail("video byte wrong");
		vid_pending = 0;
	end
	// a byte still in flight is dropped (one received on the last ready clock
	// is delivered on the next, and was taken above)
	if (!rdy) vid_pending = 0;
	if (port_err) fail("port: request while busy");
	if (err_miss) fail("err_miss: a RAM cycle ended without its access");
end

// ---- report -----------------------------------------------------------------------
always @(posedge clk) if (mc >= n_mc) begin
	$display("seed %0d, %0dK: %0d machine cycles, %0d CPU cycles (%0d RAM: %0d in CA, %0d in CB), %0d resumes after a pause",
		seed0, memk, mc, n_cycles, n_ram, n_ca, n_cb, n_resume);
	$display("  lengths: 8:%0d 15:%0d 16:%0d 17:%0d 25:%0d; transitions s>s %0d s>f %0d f>s %0d f>f %0d; fast RAM cycles in A.D. mode %0d; RAM cycles of 25 %0d; longest refresh gap %0d clocks",
		lens[8], lens[15], lens[16], lens[17], lens[25], trans[2'b11], trans[2'b10], trans[2'b01], trans[2'b00],
		n_ad_ram_fast, n_ram25, max_ref_gap);
	$display("  SDRAM initializations %0d (power-up included); cycles interrupted %0d (%0d RAM)",
		n_init, n_lost, n_lost_ram);
	if (n_init < 2 || n_lost_ram == 0) fail("too few SDRAM initializations to test the gating");
	// every select the boundary addresses give, in both map types and both
	// directions (the dead cycle $FFFF is never a write), must have come up
	n_sel = 0;
	for (si = 0; si < 21; si = si + 1)
		for (sj = 0; sj < 4; sj = sj + 1)
			if (!(sj[0] == 0 && bounds[si] == 16'hFFFF) &&
			    sel_seen[{sj[1], sj[0], c_sel(bounds[si], sj[0], sj[1])}] == 0) begin
				$sformat(msg, "select never checked: %h %s in map type %0d", bounds[si],
				         sj[0] ? "read" : "write", sj[1]);
				fail(msg);
			end
	for (si = 0; si < 32; si = si + 1) if (sel_seen[si] != 0) n_sel = n_sel + 1;
	$display("  device select: %0d (map type, direction, select) combinations checked", n_sel);
`ifdef REAL_SDRAM
	$display("  real tl_sdram (RD_NEG=%0d): SDRAM model errors %0d, refreshes seen by the model %0d, writes cut by a reset %0d", `RD_NEG, mem.errors, mem.refs, n_cut_wr);
	if (mem.errors != 0) fail("SDRAM model: command timing broken");
`endif
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end

initial begin
	if ($value$plusargs("seed=%d", seed)) ;
	seed0 = seed;
`ifdef REAL_SDRAM
	rdy_left = 1 + (($random(seed) & 32'h7fffffff) % 200);      // power-up reset
`else
	rdy_left = 200 + (($random(seed) & 32'h7fffffff) % 12000);   // power-up
`endif
	n_init = 1;
	if ($value$plusargs("mc=%d", n_mc)) ;
	if ($value$plusargs("mem=%d", memk)) ;
	ram_mask = (memk == 16) ? 16'h3FFF : (memk == 32) ? 16'h7FFF : 16'hFFFF;
	for (i = 0; i < 32; i = i + 1) lens[i] = 0;
	for (i = 0; i < 4; i = i + 1) trans[i] = 0;
	for (i = 0; i < 65536; i = i + 1) shadow[i] = $random(seed);
	for (i = 0; i < 16384; i = i + 1)
`ifdef REAL_SDRAM
		mem.mem[i] = {shadow[i*4+3], shadow[i*4+2], shadow[i*4+1], shadow[i*4]};
`else
		port.mem[i] = {shadow[i*4+3], shadow[i*4+2], shadow[i*4+1], shadow[i*4]};
`endif
end

endmodule


// Model of the single-access SDRAM port (docs/SAM_TIMING.md).
module sdram_port (
	input             clk,
	input             ready,
	input             req,
	input             we,
	input             ref_,
	input      [20:0] addr,
	input      [31:0] wdata,
	input      [3:0]  be,
	output reg        rvalid = 0,
	output reg [31:0] rdata = 0,
	output reg        err = 0
);
	reg [31:0] mem [0:16383];
	integer busy = 0, j;
	reg [5:0]  rpipe = 0;
	reg [31:0] rbuf [0:5];
	always @(posedge clk) begin
		err <= 0;
		if (busy > 0) busy = busy - 1;
		rvalid <= rpipe[5];
		rdata  <= rbuf[5];
		rpipe  <= {rpipe[4:0], 1'b0};
		for (j = 5; j > 0; j = j - 1) rbuf[j] <= rbuf[j-1];
		if (!ready) begin                   // re-initializing: reads in flight are lost
			busy = 0;
			rpipe <= 0;
			rvalid <= 0;
		end
		if (req) begin
			if (busy > 0) err <= 1;
			if (ref_) busy = 5;
			else if (we) begin
				busy = 8;
				for (j = 0; j < 4; j = j + 1)
					if (be[j]) mem[addr[13:0]][j*8 +: 8] = wdata[j*8 +: 8];
			end else begin
				busy = 7;
				rpipe[0] <= 1;
				rbuf[0]  <= mem[addr[13:0]];
			end
		end
	end
endmodule
