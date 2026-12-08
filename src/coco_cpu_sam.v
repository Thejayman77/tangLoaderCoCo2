// coco_cpu_sam: the 6809 (mc6809i_en) on the SAM (coco_sam), with the
// machine's reset sequence and the CPU's data input. Our own code
// (docs/SAM_TIMING.md); the ROMs and devices sit outside, on the bus below.
//
// Reset (docs/SAM_TIMING.md, "Ready"): the machine is in reset while rst
// (platform reset) is high, the SDRAM isn't ready or the RAM clear is
// running (clr_start, coco_sam; docs/LOADING.md), and for RESET_E more
// E cycles after both clear. The CPU latches /RESET only at an E fall, and
// the SAM runs no cycles while the SDRAM is unready, so the CPU sees its
// reset only in those extra cycles. Until then it may still show the
// interrupted instruction's outputs, so while in reset:
//   - the SAM sees every transaction as a read (no RAM write, no register
//     write);
//   - the SAM's control register is held clear;
//   - no device strobe (bus_wr, bus_rd) goes out.
// A transaction already latched when the reset begins keeps its RAM access
// (if the SDRAM is still ready); RAM contents across a reset are not
// guaranteed anyway. Reset takes priority over run (pause): the SAM keeps
// running E cycles while in reset, still gated on SDRAM ready, so a reset
// requested while paused completes. The cycle started by the last reset
// edge (a $FFFF read, while the CPU is still in reset) runs to its end;
// then the machine stops until run returns, and the reset vector fetch
// follows.
//
// The CPU's data input, from the transaction's select:
//   RAM read            ram_q (held by the SAM)
//   S = 1, 2, 3         rom_q (Extended BASIC, Color BASIC with the
//                       vectors, cartridge)
//   S = 4, 5, 6         io_q (PIA0, PIA1, cartridge SCS)
//   S = 7 (and writes)  $FF
// It is registered (d_q) at Q's fall and held through the E fall, where the
// CPU takes it. Q falls 2 master edges (fast) or 4 (slow) before E, so the
// CPU's paths from d_q have at least 8 clocks (docs/SAM_TIMING.md,
// "Timing"), while a source that can change on any clock (a PIA's read
// data) reaches only d_q, in one clock. rom_q and io_q must be valid at Q's
// fall for bus_addr / bus_sel; RAM read data is in ram_q by then.
//
// Video: the SAM fetches in its V slot every machine cycle (vid_req held
// high), from its video address counter (src/sam/coco_vcounter.v), clocked
// by the video chip's timing (src/video/coco_vtiming.v; docs/SAM_TIMING.md,
// "Video address counter and the video chip's timing"). Both run on the
// master edges and tau and never stop: not in reset, not in pause, not while
// the SDRAM is unready (the V slot then fetches nothing and vid_valid stays
// low). V and F come from the SAM's register, so a reset shows mode 0 at
// $0000. vdg_long is the video chip's 16-byte cadence (CG1, RG1, RG2, RG3),
// decoded from its mode pins outside.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_cpu_sam #(
	parameter integer RESET_E = 8          // E cycles of CPU reset after rst / ready clear
) (
	input             clk,
	input             m_en,
	input             rst,                 // platform / machine reset
	input             clr_start,           // clear all 64 KB of RAM (one clock); in reset until done
	output            clearing,
	input             run,                 // 0: pause between CPU cycles
	input      [15:0] ram_mask,
	// interrupts and bus requests (active low)
	input             nIRQ,
	input             nFIRQ,
	input             nNMI,
	input             nHALT,
	// the bus for ROMs and devices: the current transaction
	output     [15:0] bus_addr,
	output     [2:0]  bus_sel,
	output            bus_rnw,
	output     [7:0]  bus_wdata,
	output            bus_valid,
	output            bus_wr,              // one clock at a device write's E fall
	output            bus_rd,              // one clock at a device read's E fall
	input      [7:0]  rom_q,
	input      [7:0]  io_q,
	// video
	input             vdg_long,            // the video chip is in a 16-byte mode
	output     [15:0] vid_addr,            // the SAM's video address counter
	output            vid_valid,           // one clock: vid_q holds the V slot's byte
	output     [7:0]  vid_q,
	output            vdg_da0,
	output            vdg_hs,              // the HS pin: low during horizontal sync
	output            vdg_fs,              // the FS pin: low from the end of the picture to the end of vertical sync
	output     [8:0]  vdg_line,
	output     [5:0]  vdg_cyc,
	// SDRAM port (tl_sdram, SINGLE = 1)
	output            sd_req,
	output            sd_we,
	output            sd_ref,
	output     [20:0] sd_addr,
	output     [31:0] sd_wdata,
	output     [3:0]  sd_be,
	input             sd_ready,
	input             sd_rvalid,
	input      [31:0] sd_rdata,
	// state, for the rest of the machine and for tests
	output            in_reset,
	output            e_fall,
	output     [15:0] sam_reg,
	output     [3:0]  tau,
	output            E,
	output            Q,
	output     [15:0] cpu_addr,
	output            cpu_rnw,
	output     [7:0]  cpu_dout,
	output            cpu_bs,
	output            cpu_ba,
	output            err_miss
);
	// ---- reset sequence ----
	wire machine_rst = rst | ~sd_ready | clr_start | clearing;
	reg  [3:0] hold = RESET_E[3:0];
	assign in_reset = machine_rst | (hold != 0);
	always @(posedge clk)
		if (machine_rst) hold <= RESET_E[3:0];
		else if (e_fall && hold != 0) hold <= hold - 4'd1;

	// ---- SAM ----
	wire        q_fall, e_rise, q_rise;
	wire        tr_valid, tr_rnw, tr_ram;
	wire [15:0] tr_addr;
	wire [7:0]  tr_wdata, ram_q;
	wire [2:0]  sel;
	coco_sam sam (
		.clk(clk), .m_en(m_en), .sam_clr(in_reset), .run(run | in_reset), .sd_ready(sd_ready),
		.clr_start(clr_start), .clearing(clearing),
		.cpu_addr(cpu_addr), .cpu_rnw(cpu_rnw | in_reset), .cpu_dout(cpu_dout),
		.e_fall(e_fall), .q_fall(q_fall), .e_rise(e_rise), .q_rise(q_rise), .E(E), .Q(Q),
		.tr_valid(tr_valid), .tr_addr(tr_addr), .tr_rnw(tr_rnw), .tr_wdata(tr_wdata),
		.tr_ram(tr_ram), .sel(sel), .ram_q(ram_q), .sam_reg(sam_reg), .tau(tau),
		.ram_mask(ram_mask),
		.vid_req(1'b1), .vid_addr(vid_addr), .vid_valid(vid_valid), .vid_q(vid_q),
		.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr),
		.sd_wdata(sd_wdata), .sd_be(sd_be), .sd_tag(),
		.sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata), .err_miss(err_miss));

	// ---- the video chip's timing and the SAM's video address counter ----
	coco_vtiming vt (.clk(clk), .m_en(m_en), .tau(tau), .long_cycle(vdg_long),
		.da0(vdg_da0), .hs(vdg_hs), .fs(vdg_fs), .line(vdg_line), .cyc(vdg_cyc), .active());
	coco_vcounter vc (.clk(clk), .da0(vdg_da0), .hs(vdg_hs), .v(sam_reg[2:0]), .f(sam_reg[9:3]),
		.addr(vid_addr));

	assign bus_addr  = tr_addr;
	assign bus_sel   = sel;
	assign bus_rnw   = tr_rnw;
	assign bus_wdata = tr_wdata;
	assign bus_valid = tr_valid;
	assign bus_wr    = e_fall & tr_valid & ~tr_rnw & ~in_reset;
	assign bus_rd    = e_fall & tr_valid &  tr_rnw & ~in_reset;

	// ---- the CPU's data input ----
	reg [7:0] d_in;
	reg [7:0] d_q = 8'hFF;
	always @(posedge clk) if (q_fall) d_q <= d_in;
	always @* begin
		if (tr_ram & tr_rnw)                     d_in = ram_q;
		else if (tr_rnw && sel >= 3'd1 && sel <= 3'd3) d_in = rom_q;
		else if (tr_rnw && sel >= 3'd4 && sel <= 3'd6) d_in = io_q;
		else                                     d_in = 8'hFF;
	end

	// ---- CPU ----
	mc6809i_en cpu (
		.D(d_q), .DOut(cpu_dout), .ADDR(cpu_addr), .RnW(cpu_rnw),
		.clk(clk), .e_fall(e_fall), .q_fall(q_fall),
		.BS(cpu_bs), .BA(cpu_ba), .nIRQ(nIRQ), .nFIRQ(nFIRQ), .nNMI(nNMI),
		.AVMA(), .BUSY(), .LIC(), .nHALT(nHALT), .nRESET(~in_reset),
		.nDMABREQ(1'b1), .RegData());
endmodule
