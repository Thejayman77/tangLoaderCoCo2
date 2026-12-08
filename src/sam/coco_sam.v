// coco_sam: the CoCo 2's SAM (MC6883) timing, decode and RAM access
// schedule, written for this core (docs/SAM_TIMING.md). Our own code, from
// the Motorola SN74LS783/MC6883 datasheet; the decode was checked against
// MAME's 6883sam.cpp (BSD-3-Clause, commit 6a8836165eec).
//
// Everything runs on clk (the 57.6 MHz pixel clock). m_en marks a master
// clock edge (14.318 MHz, from the top's ratio counter).
//
// - The machine cycle: tau counts master edges 0-15 (τ0-τF) and never stops.
// - CPU cycles: each starts at an E fall (or, after a pause, at a τF edge)
//   and ends at τ6, τE or τF. Its length follows from where it starts and
//   its rate: slow cycles end at the next τF at least 16 edges away (16, 17
//   or 25), fast ones at the next τ6/τE at least 8 away (8 or 15). E and Q
//   are placed back from the end (fast: Q rises 6, E 4, Q falls 2; slow: 12,
//   8, 4).
// - The transaction (address, direction, write data) is latched LAT clocks
//   after the cycle starts, when the CPU's outputs have settled, and held
//   until the cycle's E fall. The rate is chosen from that latch.
// - RAM slots, from the master edge that starts each slot:
//     CA  τF edge + 1    CPU, a RAM cycle ending within 8 edges (at τ6)
//     V   τF edge + 11   video byte, when vid_req
//     R   τF edge + 21   refresh, every REF_MC machine cycles
//     CB  τ7 edge + 1    CPU, a RAM cycle ending within 8 edges (τE or τF)
//   Each RAM cycle is served once, by the first slot within 8 edges of its
//   end. Read data is held in ram_q until the E fall.
// - The RAM clear (docs/LOADING.md, "What the core does"): clr_start begins
//   it, and clearing stays high until all 64 KB (16,384 words, whatever
//   ram_mask says) are written with zeros, one word in each CA and CB slot:
//   8,192 machine cycles, about 9.2 ms. While clearing, the CPU slots serve
//   no CPU cycle (the wiring holds the CPU in reset; a cycle it still makes
//   counts as lost, not missed). V and R slots are untouched. clearing
//   stays high for CLR_TAIL clocks after the last write is decided, past the
//   request's clock and the controller's 8 busy clocks, so the last write is
//   done before it drops. If the SDRAM goes unready at any time while
//   clearing (tail included), the clear starts over from word 0 once it is
//   ready again.
// - The control register ($FFC0-$FFDF) is written at the write cycle's E
//   fall, so a new rate applies from the next cycle.
//
// SDRAM port (the single-access interface tl_sdram is to gain; see
// docs/SAM_TIMING.md): nothing is sent until sd_ready (tl_sdram's
// init_done). While it is low no CPU cycle starts and no slot makes a
// request; a cycle already running when it falls finishes its E and Q but
// is written off: it makes no access, its read data is not delivered, and
// it doesn't count as a miss. Losing ready requires a machine reset (the
// wiring holds the CPU in reset while it is low); this only keeps the
// hardware orderly until then. sd_req is a one-clock request with sd_we / sd_ref,
// sd_addr {row, bank, col}, sd_wdata, sd_be. A read's word comes back as
// sd_rvalid / sd_rdata 6 clocks after the request. The port is busy 7
// clocks for a read, 8 for a write, 5 for a refresh; the slots never
// overlap those.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_sam #(
	parameter integer LAT    = 3,     // clocks from cycle start to the latch
	parameter integer REF_MC = 4      // machine cycles per refresh (4.47 us)
) (
	input             clk,
	input             m_en,           // master clock edge
	input             sam_clr,        // clears the control register (reset)
	input             run,            // 0: no new CPU cycle starts (pause)
	input             sd_ready,       // SDRAM initialized (tl_sdram init_done)
	input             clr_start,      // begin the RAM clear (one clock)
	output reg        clearing = 0,   // the RAM clear is running
	// CPU
	input      [15:0] cpu_addr,
	input             cpu_rnw,
	input      [7:0]  cpu_dout,
	output            e_fall,         // to mc6809i_en
	output            q_fall,
	output            e_rise,
	output            q_rise,
	output reg        E = 0,
	output reg        Q = 0,
	// the current transaction, for the rest of the machine
	output reg        tr_valid = 0,   // latched; until the E fall
	output reg [15:0] tr_addr = 0,
	output reg        tr_rnw = 1,
	output reg [7:0]  tr_wdata = 0,
	output reg        tr_ram = 0,     // addresses RAM
	output     [2:0]  sel,            // S: device select (Figure 16)
	output reg [7:0]  ram_q = 0,      // RAM read data, held until the E fall
	output reg [15:0] sam_reg = 0,    // V0-V2, F0-F6, P1, R0, R1, M0, M1, TY
	output reg [3:0]  tau = 0,
	// memory size: RAM byte addresses are masked by this
	input      [15:0] ram_mask,
	// video byte
	input             vid_req,
	input      [15:0] vid_addr,
	output reg        vid_valid = 0,
	output reg [7:0]  vid_q = 0,
	// SDRAM port
	output            sd_req,         // sd_req_r, dropped on a clock sd_ready is low
	output reg        sd_we = 0,
	output reg        sd_ref = 0,
	output reg [20:0] sd_addr = 0,
	output reg [31:0] sd_wdata = 0,
	output reg [3:0]  sd_be = 0,
	output reg [1:0]  sd_tag = 0,     // 0 CPU, 1 video, 2 refresh, 3 clear (for tests)
	input             sd_rvalid,
	input      [31:0] sd_rdata,
	// checks (simulation; stay 0)
	output reg        err_miss = 0    // a RAM cycle ended without its access
);
	// ---- control register bits ----
	wire       ty = sam_reg[15];
	wire       m1 = sam_reg[14];
	wire [1:0] rate = sam_reg[12:11];   // {R1, R0}
	wire       p1 = sam_reg[10];

	// ---- machine cycle ----
	wire [3:0] tau_n = tau + 4'd1;      // tau after this master edge
	always @(posedge clk) if (m_en) tau <= tau_n;

	// ---- CPU cycle ----
	reg        active = 0;
	reg  [4:0] k = 0;                   // master edges since the cycle started
	reg  [4:0] len = 31;                // cycle length in master edges
	reg        slow = 0;
	reg  [3:0] t0 = 0;                  // tau at the cycle's start
	reg  [2:0] lat = 0;                 // clocks to the latch

	wire [4:0] kn = k + 5'd1;
	wire edge_c = m_en & active;
	assign q_rise = edge_c & (kn == len - (slow ? 5'd12 : 5'd6));
	assign e_rise = edge_c & (kn == len - (slow ? 5'd8  : 5'd4));
	assign q_fall = edge_c & (kn == len - (slow ? 5'd4  : 5'd2));
	assign e_fall = edge_c & (kn == len);

	wire go           = run & sd_ready;
	wire start_resume = m_en & ~active & go & (tau_n == 4'hF);
	wire start_next   = e_fall & go;
	wire start        = start_resume | start_next;

	// decode of the CPU's settled outputs, at the latch
	function [0:0] is_ram(input [15:0] a, input t);
		is_ram = t ? (a <= 16'hFEFF) : ~a[15];
	endfunction
	function [0:0] is_slow(input [15:0] a, input [1:0] r);
		is_slow = (r == 2'b00) | ((r == 2'b01) & (~a[15] | (a[15:5] == 11'b1111_1111_000)));
	endfunction
	wire [15:0] ram_a_cpu = (ty ? cpu_addr : {p1 & m1, cpu_addr[14:0]}) & ram_mask;
	wire        lat_slow  = is_slow(cpu_addr, rate);
	// slow: next τF at least 16 edges on; fast: next τ6/τE at least 8 on
	wire [4:0]  len_slow  = {1'b1, 4'hF - t0};                    // 16, 17, 25
	wire [4:0]  len_fast  = {2'b01, 3'd6 - t0[2:0]};              // 8, 15

	reg  [15:0] rec_ram_a = 0;
	reg         rec_done = 0;
	reg         lost = 0;               // the SDRAM went unready during this cycle
	wire        lost_now = lost | ~sd_ready | clearing;

	always @(posedge clk) begin
		if (lat != 0) lat <= lat - 3'd1;
		if (edge_c) begin
			k <= kn;
			if (kn == len - (slow ? 5'd12 : 5'd6)) Q <= 1;
			if (kn == len - (slow ? 5'd8  : 5'd4)) E <= 1;
			if (kn == len - (slow ? 5'd4  : 5'd2)) Q <= 0;
		end
		if (e_fall) begin
			E <= 0;
			tr_valid <= 0;
			if (tr_valid & tr_ram & ~rec_done & ~lost_now) err_miss <= 1;
			active <= go;
		end
		if (active & (~sd_ready | clearing)) lost <= 1;   // a cycle during the clear is lost too
		if (start) begin
			active <= 1;
			lost <= 0;
			k <= 0;
			len <= 5'd31;                 // no event before the latch sets it
			t0 <= tau_n;
			lat <= LAT[2:0];
		end
		if (lat == 3'd1) begin            // the latch
			tr_valid  <= 1;
			tr_addr   <= cpu_addr;
			tr_rnw    <= cpu_rnw;
			tr_wdata  <= cpu_dout;
			tr_ram    <= is_ram(cpu_addr, ty);
			rec_ram_a <= ram_a_cpu;
			slow      <= lat_slow;
			len       <= lat_slow ? len_slow : len_fast;
		end
	end

	// ---- control register: written at the write cycle's E fall ----
	always @(posedge clk) begin
		if (sam_clr)
			sam_reg <= 0;
		else if (e_fall & tr_valid & ~tr_rnw & (tr_addr[15:5] == 11'b1111_1111_110))
			sam_reg[tr_addr[4:1]] <= tr_addr[0];
	end

	// ---- device select (Figure 16) ----
	function [2:0] dev_sel(input [15:0] a, input rnw, input t);
		if (a[15:8] == 8'hFF) begin
			if (a[7:5] == 3'b000)      dev_sel = 3'd4;   // FF00-FF1F
			else if (a[7:5] == 3'b001) dev_sel = 3'd5;   // FF20-FF3F
			else if (a[7:5] == 3'b010) dev_sel = 3'd6;   // FF40-FF5F
			else if (a[7:5] == 3'b111) dev_sel = 3'd2;   // FFE0-FFFF: vectors
			else                       dev_sel = 3'd7;   // FF60-FFDF
		end else if (t & rnw)          dev_sel = 3'd0;   // map 1: RAM read
		else if (~a[15])               dev_sel = rnw ? 3'd0 : 3'd7;
		else if (a[14])                dev_sel = 3'd3;   // C000-FEFF
		else if (a[13])                dev_sel = 3'd2;   // A000-BFFF
		else                           dev_sel = 3'd1;   // 8000-9FFF
	endfunction
	assign sel = dev_sel(tr_addr, tr_rnw, ty);

	// ---- slots ----
	reg [5:0] sl_f = 6'd63;             // clocks since the τF edge
	reg [5:0] sl_7 = 6'd63;             // clocks since the τ7 edge
	reg [2:0] mc_cnt = 0;               // machine cycles, for refresh
	reg       pend_cpu = 0, pend_vid = 0;
	reg [1:0] pend_lane = 0;
	reg [13:0] clr_w = 0;               // the next word to clear
	localparam [4:0] CLR_TAIL = 5'd16;  // clocks from the last write's decision to the end
	reg [4:0]  clr_tail = 0;            // counting down after the last write

	wire [4:0] remain = len - k;
	wire cpu_slot_ok = tr_valid & tr_ram & ~rec_done & ~lost_now & (remain <= 5'd8);
	wire slot_ca = (sl_f == 6'd1);
	wire slot_v  = (sl_f == 6'd11);
	wire slot_r  = (sl_f == 6'd21);
	wire slot_cb = (sl_7 == 6'd1);

	function [20:0] sd_word(input [15:0] a);
		sd_word = {7'd0, a[15:12], a[11:10], a[9:2]};   // row, bank, col
	endfunction

	// Ready gating at the port: the request is registered, so one decided on
	// the last ready clock would reach the port on the first unready one.
	// tl_sdram ignores anything on a clock its reset is asserted, so the
	// request is dropped here too, and read data is taken only while ready.
	// A request decided on an unready clock that lands on the first ready one
	// is sent: it is in its slot, one clock late. The CPU slot needs its own
	// gate (lost_now) so an interrupted cycle never makes its access.
	reg  sd_req_r = 0;
	assign sd_req = sd_req_r & sd_ready;

	always @(posedge clk) begin
		sd_req_r <= 0; sd_we <= 0; sd_ref <= 0;
		vid_valid <= 0;
		if (m_en & (tau_n == 4'hF)) begin
			sl_f <= 0;
			mc_cnt <= (mc_cnt == REF_MC - 1) ? 3'd0 : mc_cnt + 3'd1;
		end else if (sl_f != 6'd63) sl_f <= sl_f + 6'd1;
		if (m_en & (tau_n == 4'h7)) sl_7 <= 0;
		else if (sl_7 != 6'd63) sl_7 <= sl_7 + 6'd1;

		// read data, routed by the kind of the last request
		if (sd_rvalid & sd_ready) begin
			if (pend_cpu) ram_q <= sd_rdata[pend_lane * 8 +: 8];
			if (pend_vid) begin vid_q <= sd_rdata[pend_lane * 8 +: 8]; vid_valid <= 1; end
			pend_cpu <= 0; pend_vid <= 0;
		end

		// each request sets both pending flags, so a read lost to an SDRAM
		// reset can't leave a stale flag behind
		if ((slot_ca | slot_cb) & clearing & (clr_tail == 0)) begin
			sd_req_r <= 1;
			sd_tag   <= 2'd3;
			sd_we    <= 1;
			sd_addr  <= sd_word({clr_w, 2'b00});
			sd_wdata <= 32'd0;
			sd_be    <= 4'b1111;
			pend_cpu <= 0;
			pend_vid <= 0;
			clr_w    <= clr_w + 14'd1;
			if (clr_w == 14'h3FFF) clr_tail <= CLR_TAIL;
		end else if ((slot_ca | slot_cb) & cpu_slot_ok) begin
			sd_req_r <= 1;
			sd_tag   <= 2'd0;
			sd_we    <= ~tr_rnw;
			sd_addr  <= sd_word(rec_ram_a);
			sd_wdata <= {4{tr_wdata}};
			sd_be    <= 4'b0001 << rec_ram_a[1:0];
			rec_done <= 1;
			pend_cpu <= tr_rnw;
			pend_vid <= 0;
			pend_lane <= rec_ram_a[1:0];
		end else if (slot_v & vid_req) begin
			sd_req_r <= 1;
			sd_tag   <= 2'd1;
			sd_addr  <= sd_word(vid_addr & ram_mask);
			sd_be    <= 4'b0000;
			pend_cpu <= 0;
			pend_vid <= 1;
			pend_lane <= vid_addr[1:0];
		end else if (slot_r & (mc_cnt == 0)) begin
			sd_req_r <= 1;
			sd_tag   <= 2'd2;
			sd_ref   <= 1;
			pend_cpu <= 0;
			pend_vid <= 0;
		end
		if (lat == 3'd1) rec_done <= 0;   // the latch starts a new record
		// the clear: a start (or a restart, when a write may have been dropped
		// because the SDRAM went unready) wins over the slot's step above
		if (clr_start | (clearing & ~sd_ready)) begin clearing <= 1; clr_w <= 0; clr_tail <= 0; end
		else if (clr_tail != 0) begin
			clr_tail <= clr_tail - 5'd1;
			if (clr_tail == 5'd1) clearing <= 0;
		end
	end
endmodule
