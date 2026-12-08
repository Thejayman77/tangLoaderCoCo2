`timescale 1ns / 1ps
// The 6809 on the SAM: src/coco_cpu_sam.v (mc6809i_en + coco_sam) with
// ../tangLoader's tl_sdram in single-access mode and its SDRAM model,
// running the test program from prog.py, checked against a golden
// machine: the original 6809 (upstream/mc6809/mc6809i.v, unchanged) on a
// plain memory model with the CoCo's address map (Figure 16, P1, the
// memory size) and the same ROM, I/O and starting RAM.
//
// The two must make the same bus cycles in the same order: address,
// direction, BS/BA, and the byte read or written, every cycle. The golden
// runs ahead and logs; the machine compares at each E fall. So every byte
// that comes through the SAM, the SDRAM and the data input must be right,
// across all rates and map types, interrupts and pauses.
//
// Interrupts follow one schedule on both sides, counted in bus cycles from
// reset: IRQ and FIRQ are raised at a scheduled cycle and dropped when the
// handler reads $FF02 / $FF03; NMI is a 3-cycle pulse.
//
// Resets: power-up; platform resets (rst); SDRAM controller resets (the
// SDRAM goes unready mid-run, which requires a machine reset). Each one
// restarts the comparison: the golden is reset too, and both must come out
// of reset the same way (the reset vector, then the program). RAM contents
// across a reset aren't guaranteed (the golden ran ahead, and a write the
// reset cut may be missing), so the golden's RAM is loaded from the SDRAM
// model each time it leaves reset.
//
// Devices: a mock at $FF00-$FF5F, decoded from bus_sel (4-6) and driven
// only by the strobes: a write stores bus_wdata, a read returns the stored
// byte plus the number of reads so far, then counts one more. The golden
// keeps its own copy, updated by its bus cycles, so a lost, extra or
// misaddressed strobe or wrong write data changes a later read. Each
// compared cycle must also carry exactly one strobe, at its E fall, of its
// direction, with its address and (for a write) its data; no strobe at any
// other time.
//
// Early sampling (the CPU takes its read data at Q's fall, d_q in
// coco_cpu_sam): $FF5E reads a value that flips (XOR $FF) from Q's fall to
// the E fall. The golden expects the value from before Q's fall; a CPU fed
// straight from the data mux would see the flipped one. Its read strobe
// must still come once, at the E fall (the read counter shows on the next
// read).
//
// Reset while paused: some pauses get a platform reset inside them; the
// reset must complete (in_reset falls) while run is still low.
//
// Also checked: the SAM's transaction equals the CPU's outputs at each E
// fall; no device strobe in reset; no port error, missed access or SDRAM
// model error; and coverage of every rate, both map types, P1, each
// interrupt, SWI, the program's passes, each kind of reset, device reads
// and writes.
//
// Plusargs: +seed=N +cyc=N (bus cycles compared) +mem=64|32|16 +rom=FILE

module tb;

reg clk = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz

integer seed = 1, seed0 = 1, n_cyc = 200000, memk = 64;
reg [15:0] ram_mask = 16'hFFFF;
reg [8*256-1:0] romfile = "rom.hex";

// ---- master edges -------------------------------------------------------------
integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 119472 >= 480625) begin acc <= acc + 119472 - 480625; m_en <= 1; end
	else begin acc <= acc + 119472; m_en <= 0; end
end

// ---- machine --------------------------------------------------------------------
reg         rst = 1, sd_rst = 1, run = 1;
reg         nIRQ = 1, nFIRQ = 1, nNMI = 1;
reg         vdg_long = 0;
wire [15:0] vid_addr;
reg  [7:0]  rom_q = 0, io_q = 0;
wire [15:0] bus_addr, sam_reg, cpu_addr;
wire [2:0]  bus_sel;
wire        bus_rnw, bus_valid, bus_wr, bus_rd;
wire [7:0]  bus_wdata, vid_q, cpu_dout;
wire        vid_valid, in_reset, e_fall, E, Q, err_miss, cpu_rnw, cpu_bs, cpu_ba;
wire [3:0]  tau;
wire        sd_req, sd_we, sd_ref, sd_rvalid, sd_ready, port_err;
wire [20:0] sd_addr;
wire [31:0] sd_wdata, sd_rdata;
wire [3:0]  sd_be;

coco_cpu_sam dut (
	.clk(clk), .m_en(m_en), .rst(rst), .clr_start(1'b0), .clearing(), .run(run), .ram_mask(ram_mask),
	.nIRQ(nIRQ), .nFIRQ(nFIRQ), .nNMI(nNMI), .nHALT(1'b1),
	.bus_addr(bus_addr), .bus_sel(bus_sel), .bus_rnw(bus_rnw), .bus_wdata(bus_wdata),
	.bus_valid(bus_valid), .bus_wr(bus_wr), .bus_rd(bus_rd), .rom_q(rom_q), .io_q(io_q),
	.vdg_long(vdg_long), .vid_addr(vid_addr), .vid_valid(vid_valid), .vid_q(vid_q),
	.vdg_da0(), .vdg_hs(), .vdg_fs(), .vdg_line(), .vdg_cyc(),
	.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr), .sd_wdata(sd_wdata),
	.sd_be(sd_be), .sd_ready(sd_ready), .sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata),
	.in_reset(in_reset), .e_fall(e_fall), .sam_reg(sam_reg), .tau(tau), .E(E), .Q(Q),
	.cpu_addr(cpu_addr), .cpu_rnw(cpu_rnw), .cpu_dout(cpu_dout), .cpu_bs(cpu_bs), .cpu_ba(cpu_ba),
	.err_miss(err_miss));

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

// ---- ROM and I/O, shared by both sides -----------------------------------------
reg [7:0] rom [0:32767];
function [14:0] rom_ix(input [15:0] a);
	rom_ix = (a[15:8] == 8'hFF) ? {2'b01, a[12:0]} : a[14:0];   // vectors: Color BASIC's last bytes
endfunction
// the mock device ($FF00-$FF5F): the machine's copy, driven by the strobes
reg [7:0] io_w [0:127], io_n [0:127];
integer n_iowr = 0, n_iord = 0, n_late = 0;
reg late = 0;                                // between Q's fall and the E fall
wire bus_io = bus_sel >= 3'd4 && bus_sel <= 3'd6;
always @(posedge clk) begin
	rom_q <= rom[rom_ix(bus_addr)];
	io_q  <= (io_w[bus_addr[6:0]] + io_n[bus_addr[6:0]]) ^
	         ((bus_addr == 16'hFF5E && (dut.q_fall || late)) ? 8'hFF : 8'h00);
	if (dut.q_fall) late <= 1; else if (e_fall) late <= 0;
	if (bus_wr && bus_io) begin io_w[bus_addr[6:0]] <= bus_wdata; n_iowr = n_iowr + 1; end
	if (bus_rd && bus_io) begin io_n[bus_addr[6:0]] <= io_n[bus_addr[6:0]] + 8'd1; n_iord = n_iord + 1; end
end

// ---- errors ---------------------------------------------------------------------
integer errors = 0;
task fail(input [8*120-1:0] msg);
	begin
		errors = errors + 1;
		if (errors <= 12) $display("ERROR at %0t: %0s", $time, msg);
	end
endtask
reg [8*160-1:0] msg;

// ---- interrupt schedule: the same on both sides ----------------------------------
// side 0: the machine, side 1: the golden. Stepped once per bus cycle with
// that cycle's index, address and direction.
integer gap [0:1023];
integer s_k_irq [0:1], s_k_firq [0:1], s_k_nmi [0:1];
integer s_irq_at [0:1], s_firq_at [0:1], s_nmi_at [0:1], s_nmi_hold [0:1];
reg     s_irq [0:1], s_firq [0:1], s_nmi [0:1];         // 1: asserted
task automatic sched_reset(input integer side);
	begin
		s_k_irq[side] = 0; s_k_firq[side] = 341; s_k_nmi[side] = 682;
		s_irq_at[side] = 3000 + gap[0]; s_firq_at[side] = 3000 + gap[341]; s_nmi_at[side] = 3000 + gap[682];
		s_irq[side] = 0; s_firq[side] = 0; s_nmi[side] = 0; s_nmi_hold[side] = 0;
	end
endtask
task automatic sched_step(input integer side, input integer idx, input [15:0] a, input rnw);
	begin
		if (s_irq[side] && rnw && a == 16'hFF02) begin
			s_irq[side] = 0; s_k_irq[side] = (s_k_irq[side] + 1) % 341;
			s_irq_at[side] = idx + gap[s_k_irq[side]];
		end else if (!s_irq[side] && idx >= s_irq_at[side]) s_irq[side] = 1;
		if (s_firq[side] && rnw && a == 16'hFF03) begin
			s_firq[side] = 0; s_k_firq[side] = 341 + (s_k_firq[side] - 341 + 1) % 341;
			s_firq_at[side] = idx + gap[s_k_firq[side]];
		end else if (!s_firq[side] && idx >= s_firq_at[side]) s_firq[side] = 1;
		if (s_nmi_hold[side] > 0) begin
			s_nmi_hold[side] = s_nmi_hold[side] - 1;
			if (s_nmi_hold[side] == 0) begin
				s_nmi[side] = 0; s_k_nmi[side] = 682 + (s_k_nmi[side] - 682 + 1) % 341;
				s_nmi_at[side] = idx + gap[s_k_nmi[side]];
			end
		end else if (idx >= s_nmi_at[side]) begin s_nmi[side] = 1; s_nmi_hold[side] = 3; end
	end
endtask

// ---- golden: the original 6809 on a plain memory model -----------------------------
reg         gE = 0, gQ = 0, g_nRESET = 0;
wire        g_nIRQ = ~s_irq[1], g_nFIRQ = ~s_firq[1], g_nNMI = ~s_nmi[1];
wire [15:0] gA;
wire [7:0]  gDO;
wire        gRnW, gBS, gBA;
reg  [7:0]  gD;
reg  [7:0]  gram [0:65535];
reg  [15:0] gsam = 0;
reg  [7:0]  gio_w [0:127], gio_n [0:127];    // the golden's copy of the mock device
function g_is_io(input [15:0] a);
	g_is_io = a >= 16'hFF00 && a < 16'hFF60;
endfunction
mc6809i gold (
	.D(gD), .DOut(gDO), .ADDR(gA), .RnW(gRnW), .E(gE), .Q(gQ), .BS(gBS), .BA(gBA),
	.nIRQ(g_nIRQ), .nFIRQ(g_nFIRQ), .nNMI(g_nNMI), .AVMA(), .BUSY(), .LIC(),
	.nHALT(1'b1), .nRESET(g_nRESET), .nDMABREQ(1'b1), .RegData());

// The original's NMI latch doesn't see reset; mc6809i_en's change 5 clears it
// in reset. The same rule for the golden.
always @(gold.rnRESET or gold.NMILatched)
	if (gold.rnRESET === 1'b0 && gold.NMILatched !== 1'b1) gold.NMILatched = 1'b1;

function g_is_ram(input [15:0] a, input [15:0] r);
	g_is_ram = r[15] ? (a < 16'hFF00) : (a < 16'h8000);
endfunction
function [15:0] g_ram_a(input [15:0] a, input [15:0] r);
	g_ram_a = (r[15] ? a : {r[10] & r[14], a[14:0]}) & ram_mask;
endfunction
// what the machine puts on the CPU's data input (coco_cpu_sam), by range
function [7:0] g_read(input [15:0] a, input rnw);
	if (!rnw)                    g_read = 8'hFF;
	else if (g_is_ram(a, gsam))  g_read = gram[g_ram_a(a, gsam)];
	else if (a >= 16'hFFE0)      g_read = rom[rom_ix(a)];
	else if (a >= 16'hFF60)      g_read = 8'hFF;
	else if (a >= 16'hFF00)      g_read = gio_w[a[6:0]] + gio_n[a[6:0]];
	else                         g_read = rom[rom_ix(a)];
endfunction

// golden log (a ring), indexed by bus cycle since reset
localparam RING = 1024;
reg  [15:0] gl_a  [0:RING-1];
reg  [7:0]  gl_d  [0:RING-1];
reg  [2:0]  gl_f  [0:RING-1];            // {rnw, bs, ba}
integer     g_idx = 0, o_idx = 0;
reg         g_reset_req = 1;
integer     g_cycles = 0;

reg [15:0] g_la;
reg        g_lrnw;
task g_cycle(input logging);
	begin
		#5 gQ = 1; #5 gE = 1; #5 gQ = 0; #4;
		gD = g_read(gA, gRnW);
		#1;
		g_la = gA; g_lrnw = gRnW;
		if (logging) begin
			gl_a[g_idx % RING] = gA;
			gl_d[g_idx % RING] = gRnW ? gD : gDO;
			gl_f[g_idx % RING] = {gRnW, gBS, gBA};
		end
		if (!gRnW && g_nRESET) begin
			if (g_is_ram(gA, gsam)) gram[g_ram_a(gA, gsam)] = gDO;
			if (gA[15:5] == 11'h7FE) gsam[gA[4:1]] = gA[0];
		end
		if (g_nRESET && g_is_io(gA)) begin
			if (gRnW) gio_n[gA[6:0]] = gio_n[gA[6:0]] + 8'd1;
			else      gio_w[gA[6:0]] = gDO;
		end
		gE = 0;
		#1;
		if (logging) begin
			sched_step(1, g_idx, g_la, g_lrnw);
			g_idx = g_idx + 1;
		end
		g_cycles = g_cycles + 1;
	end
endtask

integer gi;
initial begin
	#100;
	forever begin
		if (g_reset_req) begin
			g_nRESET = 0;
			sched_reset(1);
			repeat (3) g_cycle(0);
			wait (!in_reset);                // the machine has left reset
			// start from the machine's RAM as it is now: the golden ran
			// ahead before the reset, and a cut write may be missing
			for (gi = 0; gi < 65536; gi = gi + 1) gram[gi] = mem.mem[gi >> 2][(gi & 3) * 8 +: 8];
			for (gi = 0; gi < 128; gi = gi + 1) begin gio_w[gi] = io_w[gi]; gio_n[gi] = io_n[gi]; end
			gsam = 0; g_idx = 0; sched_reset(1);
			g_reset_req = 0;
			g_nRESET = 1;
		end
		wait (g_reset_req || g_idx < o_idx + RING / 2);
		if (!g_reset_req) g_cycle(1);
	end
end

// ---- the machine side: compare at each E fall -------------------------------------
integer trace_n = 0;
integer n_cmp = 0, n_rate [0:3], n_ty1 = 0, n_p1 = 0;
integer n_irq = 0, n_firq = 0, n_nmi = 0, n_swi = 0, n_rst_vec = 0, n_pass = 0;
integer n_por = 1, n_plat = 0, n_sdr = 0, n_pause = 0, n_prst = 0, max_pass = 0, pass_now = 0;
reg     was_reset = 1;
reg     lat_in_reset = 1;
reg [15:0] xreg = 0;
reg [15:0] last_wr = 0;
integer last_wr_idx = -10;
reg [7:0] o_d;
always @(posedge clk) begin
	if (dut.sam.lat == 3'd1) lat_in_reset <= in_reset;   // the transaction latched now
	if (sd_req && sd_we && dut.sam.sd_tag == 2'd0 && lat_in_reset)
		fail("RAM write for a transaction latched in reset");
	if (!in_reset && was_reset) xreg = 0;
	if (in_reset && !was_reset) begin     // a reset began: restart both sides
		g_reset_req = 1;
		o_idx = 0;
		sched_reset(0);
		nIRQ <= 1; nFIRQ <= 1; nNMI <= 1;
	end
	was_reset = in_reset;
	if (in_reset && (bus_wr || bus_rd)) fail("device strobe in reset");
	if ((bus_wr || bus_rd) && !e_fall) fail("device strobe away from an E fall");
	if (bus_wr && bus_rd) fail("both device strobes at once");
	if (e_fall && !in_reset) begin
		if (dut.sam.tr_addr !== cpu_addr || dut.sam.tr_rnw !== cpu_rnw)
			fail("SAM transaction differs from the CPU's outputs at the E fall");
		if (bus_wr !== !cpu_rnw || bus_rd !== cpu_rnw || bus_addr !== cpu_addr ||
		    (!cpu_rnw && bus_wdata !== cpu_dout))
			fail("device strobe missing or wrong (direction, address, write data)");
		o_d = cpu_rnw ? dut.d_q : cpu_dout;
		if (cpu_rnw && cpu_addr == 16'hFF5E) begin
			n_late = n_late + 1;
			if (dut.d_q !== (dut.d_in ^ 8'hFF)) fail("$FF5E: data didn't flip between Q's fall and E's fall");
		end else if (cpu_rnw && dut.d_q !== dut.d_in) fail("read data changed between Q's fall and E's fall");
		if (g_reset_req || g_idx <= o_idx) fail("golden behind");
		else if (gl_a[o_idx % RING] !== cpu_addr || gl_d[o_idx % RING] !== o_d ||
		         gl_f[o_idx % RING] !== {cpu_rnw, cpu_bs, cpu_ba}) begin
			$sformat(msg, "cycle %0d: machine %h %s %h bs/ba %b%b, golden %h %s %h bs/ba %b%b",
				o_idx, cpu_addr, cpu_rnw ? "rd" : "wr", o_d, cpu_bs, cpu_ba,
				gl_a[o_idx % RING], gl_f[o_idx % RING][2] ? "rd" : "wr", gl_d[o_idx % RING],
				gl_f[o_idx % RING][1], gl_f[o_idx % RING][0]);
			fail(msg);
		end
		if (trace_n > 0 && n_cmp < trace_n)
			$display("T %0d %0d %h %s %h ty%b r%b%b p%b irq%b firq%b nmi%b", n_cmp, o_idx, cpu_addr, cpu_rnw ? "rd" : "wr", o_d,
				sam_reg[15], sam_reg[12], sam_reg[11], sam_reg[10], nIRQ, nFIRQ, nNMI);
		// coverage
		n_cmp = n_cmp + 1;
		n_rate[sam_reg[12:11]] = n_rate[sam_reg[12:11]] + 1;
		if (sam_reg[15]) n_ty1 = n_ty1 + 1;
		if (sam_reg[10]) n_p1 = n_p1 + 1;
		if (cpu_rnw && cpu_addr == 16'hFFF8) n_irq = n_irq + 1;
		if (cpu_rnw && cpu_addr == 16'hFFF6) n_firq = n_firq + 1;
		if (cpu_rnw && cpu_addr == 16'hFFFC) n_nmi = n_nmi + 1;
		if (cpu_rnw && cpu_addr == 16'hFFFA) n_swi = n_swi + 1;
		if (cpu_rnw && cpu_addr == 16'hFFFE) n_rst_vec = n_rst_vec + 1;
		if (!cpu_rnw && cpu_addr == 16'h0009 && last_wr == 16'h0008 && last_wr_idx == o_idx - 1) begin   // STU $0008: a new pass
			n_pass = n_pass + 1; pass_now = pass_now + 1;
			if (pass_now > max_pass) max_pass = pass_now;
		end
		if (!cpu_rnw) begin last_wr = cpu_addr; last_wr_idx = o_idx; end
		// the SAM's control register, from the compared writes since reset
		if (sam_reg !== xreg) fail("SAM register differs from the writes since reset");
		if (!cpu_rnw && cpu_addr[15:5] == 11'h7FE) xreg[cpu_addr[4:1]] = cpu_addr[0];
		sched_step(0, o_idx, cpu_addr, cpu_rnw);
		nIRQ <= ~s_irq[0]; nFIRQ <= ~s_firq[0]; nNMI <= ~s_nmi[0];
		o_idx = o_idx + 1;
	end
	if (in_reset) pass_now = 0;
	if (port_err) fail("SDRAM port: request while busy");
	if (err_miss) fail("err_miss: a RAM cycle ended without its access");
end

// ---- stimulus: resets, pauses, video --------------------------------------------
integer clk_n = 0, r, k;
always @(posedge clk) begin
	clk_n = clk_n + 1;
	if (clk_n == 10) sd_rst <= 0;
	if (clk_n == 60) rst <= 0;
	if (clk_n > 100 && !rst && !sd_rst && !in_reset) begin
		r = $random(seed) & 32'h7fffffff;
		// half the resets wait for a write cycle in progress, so the CPU is
		// often cut just before more writes (stacking, 16-bit stores)
		if ((r % 6000000 == 0 || r % 6000000 == 1) && (r & 1)) begin
			#1 while (!(cpu_rnw == 0 && !e_fall && dut.sam.tr_valid)) @(posedge clk);
			#1;
		end
		if (r % 6000000 == 0) begin
			rst <= 1; n_plat = n_plat + 1;
			#1 repeat (1 + ($random(seed) & 32'h7fffffff) % 50) @(posedge clk);
			rst <= 0;
		end else if (r % 6000000 == 1) begin
			sd_rst <= 1; n_sdr = n_sdr + 1;
			#1 repeat (1 + ($random(seed) & 32'h7fffffff) % 20) @(posedge clk);
			sd_rst <= 0;
		end else if (r % 60000 == 2 && run) begin
			run <= 0; n_pause = n_pause + 1;
			#1 repeat (1 + ($random(seed) & 32'h7fffffff) % 2000) @(posedge clk);
			if ((($random(seed) & 32'h7fffffff) % 50) == 0) begin
				// a reset while paused: it must complete with run still low
				rst <= 1; n_plat = n_plat + 1; n_prst = n_prst + 1;
				#1 repeat (1 + ($random(seed) & 32'h7fffffff) % 50) @(posedge clk);
				rst <= 0;
				#1 k = 0;
				while (in_reset && k < 3000) begin @(posedge clk); #1 k = k + 1; end
				if (in_reset) fail("reset while paused: still in reset 3000 clocks later");
				repeat (1 + ($random(seed) & 32'h7fffffff) % 500) @(posedge clk);
			end
			run <= 1;
		end
	end
	// the video side runs on its own (the SAM's counter, in V/F from the program's
	// register writes); the cadence flips now and then
	if (m_en && tau == 4'hE && ($random(seed) & 32'hffff) == 0) vdg_long <= ~vdg_long;
end

// ---- report -----------------------------------------------------------------------
always @(posedge clk) if (n_cmp >= n_cyc) begin
	$display("seed %0d, %0dK: %0d bus cycles compared; program passes %0d (longest run %0d)",
		seed0, memk, n_cmp, n_pass, max_pass);
	$display("  rates: slow %0d, address-dependent %0d, fast %0d; map type 1 %0d, P1 %0d",
		n_rate[0], n_rate[1], n_rate[2] + n_rate[3], n_ty1, n_p1);
	$display("  vectors: reset %0d, IRQ %0d, FIRQ %0d, NMI %0d, SWI %0d",
		n_rst_vec, n_irq, n_firq, n_nmi, n_swi);
	$display("  resets: power-up %0d, platform %0d (%0d while paused), SDRAM %0d; pauses %0d; SDRAM model errors %0d",
		n_por, n_plat, n_prst, n_sdr, n_pause, mem.errors);
	$display("  device strobes: writes %0d, reads %0d; reads changing after Q's fall %0d", n_iowr, n_iord, n_late);
	if (mem.errors != 0) fail("SDRAM model: command timing broken");
	if (n_rate[0] == 0 || n_rate[1] == 0 || n_rate[2] + n_rate[3] == 0 || n_ty1 == 0 || n_p1 == 0 ||
	    n_irq == 0 || n_firq == 0 || n_nmi == 0 || n_swi == 0 || max_pass < 4 ||
	    n_plat == 0 || n_sdr == 0 || n_pause == 0 || n_prst == 0 || n_iowr == 0 || n_iord == 0 || n_late == 0 ||
	    n_rst_vec != n_por + n_plat + n_sdr)
		fail("coverage: something above didn't come up (or a reset vector fetch is missing)");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end

integer i;
reg [7:0] b;
initial begin
	if ($value$plusargs("seed=%d", seed)) ;
	seed0 = seed;
	if ($value$plusargs("cyc=%d", n_cyc)) ;
	if ($value$plusargs("mem=%d", memk)) ;
	if ($value$plusargs("rom=%s", romfile)) ;
	if ($value$plusargs("trace=%d", trace_n)) ;
	ram_mask = (memk == 16) ? 16'h3FFF : (memk == 32) ? 16'h7FFF : 16'hFFFF;
	$readmemh(romfile, rom);
	for (i = 0; i < 4; i = i + 1) n_rate[i] = 0;
	for (i = 0; i < 1024; i = i + 1) gap[i] = 200 + ($random(seed) & 32'h7fffffff) % 4000;
	sched_reset(0); sched_reset(1);
	// the same starting RAM on both sides
	for (i = 0; i < 128; i = i + 1) begin
		b = $random(seed); io_w[i] = b; gio_w[i] = b;
		b = $random(seed); io_n[i] = b; gio_n[i] = b;
	end
	for (i = 0; i < 65536; i = i + 1) begin
		b = $random(seed);
		gram[i] = b;
		if (i < 65536) mem.mem[i >> 2][(i & 3) * 8 +: 8] = b;
	end
end

endmodule
