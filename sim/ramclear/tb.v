`timescale 1ns / 1ps
// The RAM clear at a launch (docs/LOADING.md, "What the core does"):
// coco_cpu_sam with ../tangLoader's tl_sdram and its SDRAM model. A small
// program keeps writing $5A over $0000-$7FFF, and the model's memory starts
// out (and is refilled before each case) with random words. Each case
// starts a clear the way the core does at hold, and checks:
// - the CPU is in reset from the start of the clear until it ends (and
//   RESET_E E cycles more): no device strobe, no CPU RAM access (every
//   request while clearing is a clear write);
// - every one of the 16,384 words (all 64 KB, whatever the memory size) is
//   zero when the clear ends, before the CPU runs again;
// - each word is written exactly once per pass, with all four bytes;
// - the clear takes about 9.2 ms (8,192 machine cycles);
// - refresh keeps going (gap under 450 clocks) and video keeps fetching;
// - no missed access, port error or SDRAM model error.
// Cases: release after the clear ends (64K); release long before it ends
// (16K: the clear is still all 64 KB); an SDRAM reset in the middle (the
// clear starts over and still ends with everything zero); and two directed
// SDRAM resets at the last word: just before the controller accepts its
// write (the request is dropped), and after it accepts it but before the
// write is done. In both the last word is set nonzero in the model (as if
// lost), and the clear must still be running, start over and end with
// everything zero.
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz
integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 119472 >= 480625) begin acc <= acc + 119472 - 480625; m_en <= 1; end
	else begin acc <= acc + 119472; m_en <= 0; end
end

reg         rst = 1, sd_rst = 1, clr_start = 0;
reg  [15:0] ram_mask = 16'hFFFF;
reg  [7:0]  rom_q = 8'hFF;
wire [15:0] bus_addr, sam_reg, vid_addr;
wire [2:0]  bus_sel;
wire        bus_rnw, bus_valid, bus_wr, bus_rd, vid_valid, in_reset, e_fall, clearing, err_miss;
wire [7:0]  bus_wdata, vid_q;
wire        sd_req, sd_we, sd_ref, sd_rvalid, sd_ready, port_err;
wire [20:0] sd_addr;
wire [31:0] sd_wdata, sd_rdata;
wire [3:0]  sd_be;
coco_cpu_sam dut (
	.clk(clk), .m_en(m_en), .rst(rst), .clr_start(clr_start), .clearing(clearing), .run(1'b1), .ram_mask(ram_mask),
	.nIRQ(1'b1), .nFIRQ(1'b1), .nNMI(1'b1), .nHALT(1'b1),
	.bus_addr(bus_addr), .bus_sel(bus_sel), .bus_rnw(bus_rnw), .bus_wdata(bus_wdata),
	.bus_valid(bus_valid), .bus_wr(bus_wr), .bus_rd(bus_rd), .rom_q(rom_q), .io_q(8'hFF),
	.vdg_long(1'b0), .vid_addr(vid_addr), .vid_valid(vid_valid), .vid_q(vid_q),
	.vdg_da0(), .vdg_hs(), .vdg_fs(), .vdg_line(), .vdg_cyc(),
	.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr), .sd_wdata(sd_wdata),
	.sd_be(sd_be), .sd_ready(sd_ready), .sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata),
	.in_reset(in_reset), .e_fall(e_fall), .sam_reg(sam_reg), .tau(), .E(), .Q(),
	.cpu_addr(), .cpu_rnw(), .cpu_dout(), .cpu_bs(), .cpu_ba(), .err_miss(err_miss));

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
// the model's word {row[7:0], bank, col} is RAM byte address [15:2] (coco_sam's sd_word)

// ---- the program, at $A000 (vectors from Color BASIC's last bytes):
//   A000 LDX #$0000 / A003 LDA #$5A / A005 STA ,X+ / A007 CMPX #$8000
//   A00A BNE A005 / A00C BRA A000
reg [7:0] rom [0:8191];
integer i;
initial begin
	for (i = 0; i < 8192; i = i + 1) rom[i] = 8'h12;          // NOP
	{rom[0], rom[1], rom[2], rom[3], rom[4]} = 40'h8E_0000_865A;
	{rom[5], rom[6], rom[7], rom[8], rom[9]} = 40'hA780_8C80_00;
	{rom[10], rom[11], rom[12], rom[13]}     = 32'h26F9_20F2;
	rom[8190] = 8'hA0; rom[8191] = 8'h00;
end
always @(posedge clk) rom_q <= rom[bus_addr[12:0]];

integer errors = 0;
reg [8*160-1:0] msg;
task fail(input [8*160-1:0] m);
	begin errors = errors + 1; if (errors <= 20) $display("ERROR at %0t: %0s", $time, m); end
endtask

// ---- watching every clock
integer n_clr = 0, n_cpu_wr = 0, n_vid = 0, n_strobe_clr = 0;
integer last_ref = 0, max_gap = 0, t = 0;
reg [15:0] seen [0:16383];                // writes per word in the current pass
reg clearing_q = 0;
always @(posedge clk) begin
	t = t + 1;
	clearing_q <= clearing;
	if (sd_req && sd_ref) begin
		if (sd_ready && last_ref != 0 && t - last_ref > max_gap) max_gap = t - last_ref;
		last_ref = t;
	end
	if (!sd_ready) last_ref = 0;
	if (sd_req && !sd_ref && sd_we && dut.sam.sd_tag == 2'd0) n_cpu_wr = n_cpu_wr + 1;
	if (sd_req && dut.sam.sd_tag == 2'd1) n_vid = n_vid + 1;
	if ((clearing || clearing_q) && sd_req && !sd_ref) begin   // the last word's request lands a clock after
		if (dut.sam.sd_tag == 2'd3) begin
			if (!sd_we || sd_be != 4'hF || sd_wdata != 0 || sd_addr[20:14] != 0) begin
				$sformat(msg, "clear write we %b be %h data %h addr %h", sd_we, sd_be, sd_wdata, sd_addr); fail(msg);
			end
			seen[sd_addr[13:0]] = seen[sd_addr[13:0]] + 1;
			n_clr = n_clr + 1;
		end else if (dut.sam.sd_tag == 2'd0) begin
			$sformat(msg, "CPU RAM access %h while clearing", sd_addr); fail(msg);
		end
	end
	if (clearing && !in_reset) fail("CPU out of reset while clearing");
	if ((clearing || clr_start) && (bus_wr || bus_rd)) n_strobe_clr = n_strobe_clr + 1;
	if (port_err) fail("SDRAM port: request while busy");
	if (err_miss) fail("err_miss");
end

task fill_random;
	integer w;
	begin for (w = 0; w < 16384; w = w + 1) begin mem.mem[w] = $random | 32'h0101_0101; seen[w] = 0; end end
endtask
task check_zero(input [8*40-1:0] name);
	integer w, nz, once;
	begin
		nz = 0; once = 0;
		for (w = 0; w < 16384; w = w + 1) begin
			if (mem.mem[w] !== 32'd0) nz = nz + 1;
			if (seen[w] >= 1) once = once + 1;
		end
		if (nz != 0) begin $sformat(msg, "%0s: %0d words not zero", name, nz); fail(msg); end
		if (once != 16384) begin $sformat(msg, "%0s: %0d words written by the clear", name, once); fail(msg); end
		if (nz == 0 && once == 16384) $display("%0s: all 16384 words zero, each written", name);
	end
endtask
// the last word's write: decided on the clock sd_req_r rises with word 0x3FFF
reg arm = 0, fired = 0;
integer w2;
integer arm_delay = 0;
always @(posedge clk) if (arm) begin
	#1;
	if (dut.sam.sd_req_r && dut.sam.sd_tag == 2'd3 && dut.sam.sd_addr == 21'h003FFF) begin
		arm = 0;
		repeat (arm_delay) @(posedge clk);
		#1 sd_rst = 1;
		if (!clearing) fail("clearing already low at the last word's reset");
		repeat (100) @(posedge clk); #1 sd_rst = 0;
		mem.mem[16383] = 32'hDEAD_BEEF;
		for (w2 = 0; w2 < 16384; w2 = w2 + 1) seen[w2] = 0;
		fired = 1;
	end
end
task last_word_reset(input integer d, input [8*40-1:0] name);
	begin
		fill_random; rst = 1; repeat (20) @(posedge clk);
		fired = 0; arm_delay = d; arm = 1;
		start_clear;
		wait (fired); wait (!clearing); repeat (60) @(posedge clk);
		check_zero(name);
		rst = 0; repeat (20000) @(posedge clk);
	end
endtask
task start_clear;
	begin @(posedge clk); clr_start <= 1; @(posedge clk); clr_start <= 0; wait (clearing); end
endtask

integer t0, w, wr_before;
initial begin
	fill_random;
	repeat (200) @(posedge clk); sd_rst = 0;
	wait (sd_ready); repeat (100) @(posedge clk); rst = 0;
	repeat (100000) @(posedge clk);
	if (n_cpu_wr < 50) begin $sformat(msg, "program made only %0d RAM writes", n_cpu_wr); fail(msg); end

	// 1. as at hold: reset first, then the clear; released after it ends
	rst = 1; repeat (50) @(posedge clk);
	for (w = 0; w < 16384; w = w + 1) seen[w] = 0;
	n_clr = 0; t0 = t; start_clear;
	wait (!clearing); repeat (60) @(posedge clk);
	$display("clear 1: %0d writes in %0.2f ms; refresh gap %0d clocks", n_clr, (t - t0) / 57600.0, max_gap);
	if ((t - t0) / 57600.0 < 8.5 || (t - t0) / 57600.0 > 10.0) fail("clear 1 took the wrong time");
	if (n_clr != 16384) fail("clear 1: not 16384 writes");
	check_zero("clear 1");
	if (!in_reset) fail("released by itself");
	rst = 0; repeat (100000) @(posedge clk);

	// 2. 16K memory size, released right after the start: the CPU still waits,
	//    and the clear is still all 64 KB
	ram_mask = 16'h3FFF; fill_random; wr_before = n_cpu_wr;
	rst = 1; repeat (20) @(posedge clk);
	start_clear; repeat (2000) @(posedge clk); rst = 0;
	wait (!clearing); repeat (60) @(posedge clk);
	if (!in_reset) fail("clear 2: out of reset 60 clocks after the clear (RESET_E)");
	check_zero("clear 2");
	repeat (100000) @(posedge clk);
	if (n_cpu_wr - wr_before < 50) fail("clear 2: the program didn't run again");

	// 3. an SDRAM reset halfway: the clear starts over
	ram_mask = 16'hFFFF; fill_random;
	rst = 1; repeat (20) @(posedge clk);
	start_clear; repeat (300000) @(posedge clk);
	if (!clearing) fail("clear 3 ended before the SDRAM reset");
	sd_rst = 1; repeat (100) @(posedge clk); sd_rst = 0;
	for (w = 0; w < 16384; w = w + 1) begin seen[w] = 0; mem.mem[w] = 32'hDEAD_BEEF; end   // as if the reset lost them
	wait (!clearing); repeat (60) @(posedge clk);
	check_zero("clear 3");
	rst = 0; repeat (50000) @(posedge clk);

	// 4, 5. an SDRAM reset at the last word: before acceptance, then mid-write
	last_word_reset(0, "clear 4 (reset before acceptance)");
	last_word_reset(3, "clear 5 (reset mid-write)");

	$display("CPU RAM writes %0d, video fetches %0d, device strobes during clears %0d, largest refresh gap %0d, SDRAM model errors %0d",
		n_cpu_wr, n_vid, n_strobe_clr, max_gap, mem.errors);
	if (n_strobe_clr != 0) fail("device strobes during a clear");
	if (max_gap >= 450) fail("refresh gap too long");
	if (n_vid < 10000) fail("video stopped");
	if (mem.errors != 0) fail("SDRAM model errors");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
