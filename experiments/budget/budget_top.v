// Memory/logic budget build for the tangLoader CoCo 2 core (docs/MEMORY_BUDGET.md,
// "Measuring it"). NOT the core: measurement scaffolding, wired end to end so
// synthesis keeps everything a real core has. Never flashed.
//
// Real parts:
//   - the platform fabric from ../tangLoader: shell, USB, hotkeys, volume +
//     I2S, core options, in-game menu window, DVI, SDRAM controller;
//   - upstream/mc6809 (the CPU) and two upstream/pia6520;
//   - BASIC + Extended BASIC ROM (16 KB) and cartridge (16 KB) in BSRAM,
//     written by the shell stream, with the cartridge's $FF rule;
//   - RAM (64 KB) in SDRAM, through the slot schedule (V / C / R per
//     8-master-clock window) and the clear at hold;
//   - the 48-line picture ring (8-bit dots), the scaler's line buffers, and
//     a four-sample blend, on the 1538 x 625 mode.
//
// Stand-ins, not the design:
//   - SAM and video chip: counters for the video timing and address, a dot
//     shifter, a 768-byte character ROM with arbitrary contents
//     (chr_standin.hex), a two-dot artifact table. The real parts are added
//     to the figure when they exist;
//   - tl_sdram is used as it is today: RD_WORDS = 1 reads column 0 of the
//     addressed row, and refresh is its own. The single-word read and
//     external refresh (MEMORY_BUDGET.md) are platform changes not made
//     yet; they add little logic and no block RAM;
//   - E and Q are made here as plain signals and clock the unmodified CPU
//     (it clocks on their edges); the core runs it from enables instead;
//   - sound: the 6-bit DAC level through a two-flop synchronizer (the core
//     uses the Atari's box filter and toggle handshake).
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module budget_top (
	input        sys_clk,
	output [5:0] led,
	output       i2s_bclk, i2s_lrclk, i2s_din, pa_en,
	output       sd_clk, inout sd_cmd, input sd_dat0, output sd_dat1, sd_dat2, sd_dat3,
	inout        usb_dp, usb_dn,
	input        tck_pad_i, tms_pad_i, tdi_pad_i, output tdo_pad_o,
	output       tmds_clk_p, tmds_clk_n, output [2:0] tmds_d_p, tmds_d_n,
	output        O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_cas_n, O_sdram_ras_n, O_sdram_wen_n,
	inout  [31:0] IO_sdram_dq,
	output [10:0] O_sdram_addr,
	output [1:0]  O_sdram_ba,
	output [3:0]  O_sdram_dqm
);
	localparam H_TOT = 1538, V_TOT = 625;

	// ---- clocks (the Atari core's): 288 MHz serial, 57.6 MHz pixel, 48 MHz USB/I2S
	wire hclk5, clk48, vlock, pclk;
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(2), .DYN_FBDIV_SEL("false"), .FBDIV_SEL(31),
		.DYN_ODIV_SEL("false"), .ODIV_SEL(2), .PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
		.DYN_SDIV_SEL(6), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) pll_video (
		.CLKIN(sys_clk), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
		.PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0), .CLKOUT(hclk5), .LOCK(vlock), .CLKOUTP(), .CLKOUTD(clk48), .CLKOUTD3()
	);
	CLKDIV #(.DIV_MODE("5"), .GSREN("false")) div5 (.CLKOUT(pclk), .HCLKIN(hclk5), .RESETN(vlock), .CALIB(1'b0));
	reg [7:0] rcnt = 0;
	always @(posedge pclk) if (!(&rcnt)) rcnt <= rcnt + 1'd1;
	wire rst = ~&rcnt;
	reg [2:0] r48 = 3'b111;
	always @(posedge clk48) r48 <= {r48[1:0], rst};

	// ---- shell
	wire        rom_wr; wire [23:0] rom_addr; wire [7:0] rom_data; wire [23:0] core_ctrl;
	wire        creg_req, creg_we; wire [15:0] creg_addr; wire [7:0] creg_wdata; wire creg_ack; wire [7:0] creg_rdata;
	wire        menu_req; wire [15:0] pad1, pad2; reg [15:0] core_status = 0;
	tl_shell #(.CORE_ID(8'h04), .FILT(4), .CLK_KHZ(57600)) shell (
		.clk(pclk), .tck_pad_i(tck_pad_i), .tms_pad_i(tms_pad_i), .tdi_pad_i(tdi_pad_i), .tdo_pad_o(tdo_pad_o),
		.sd_clk(sd_clk), .sd_mosi(sd_cmd), .sd_cs_n(sd_dat3), .sd_miso(sd_dat0),
		.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data), .rom_ready(1'b1),
		.core_ctrl(core_ctrl), .core_status(core_status), .core_info({pad2, pad1}), .menu_req(menu_req),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(creg_ack), .creg_rdata(creg_rdata));
	assign sd_dat1 = 1'b1, sd_dat2 = 1'b1;
	wire hold = core_ctrl[0], pause = core_ctrl[1], menu_on = core_ctrl[2];

	// ---- platform register blocks
	wire usb_ack, aud_ack, osd_ack, co_ack; wire [7:0] usb_rd, aud_rd, osd_rd, co_rd;
	tl_usb_port usb (.clk(pclk), .clk48(clk48), .rst48(r48[2]), .usb_dp(usb_dp), .usb_dn(usb_dn),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(usb_ack), .creg_rdata(usb_rd), .pad1(pad1), .pad2(pad2));
	tl_hotkeys #(.CLK_HZ(57600000)) hk (.clk(pclk), .pad1(pad1), .pad2(pad2), .menu_req(menu_req));
	wire [4:0] level; wire mute;
	tl_audio_ctl actl (.clk(pclk), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(aud_ack), .creg_rdata(aud_rd), .vol_up(1'b0), .vol_down(1'b0), .level(level), .mute(mute));
	wire [63:0] opt;
	tl_coreopt #(.NOPT(2), .DESC("TO1\nMemory=64K,32K,16K\nArtifacts=Red,Blue,Off\n")) copt (
		.clk(pclk), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(co_ack), .creg_rdata(co_rd), .opt(opt));

	// ---- this core's registers: 0xB00 picture, 0xB04-0xB07 media length,
	// 0xB20-0xB3F message, 0xF00-0xFBF system-ROM descriptor (docs/LOADING.md)
	localparam integer SR_N = 87;
	localparam [8*SR_N-1:0] SR_TEXT = "SR1\nROMS/COCO2/SYSTEM/BAS12.ROM=8192@200000\nROMS/COCO2/SYSTEM/EXTBAS11.ROM=8192@210000\n";
	localparam integer MS_N = 22;
	localparam [8*MS_N-1:0] MS_TEXT = "System ROMs not loaded";
	reg  [31:0] media_len = 0; reg len_written = 0;
	reg  [3:0]  vid_opt = 0, vid_opt_f = 0;        // vid_opt_f: latched at the screen's vertical blank
	reg  [1:0]  rom_loaded = 0;                     // [0] BAS12 [1] EXTBAS11: last byte arrived
	reg         cant = 0, running = 0;
	reg my_ack = 0; reg [7:0] my_rd = 0;
	wire [15:0] a = creg_addr;
	reg hold_q = 0;
	always @(posedge pclk) begin
		my_ack <= 0;
		hold_q <= hold;
		if (creg_req && (a == 16'h0B00 || a[15:2] == 14'h02C1 || a[15:5] == 11'h059 || (a >= 16'h0F00 && a < 16'h0FC0))) begin
			my_ack <= 1; my_rd <= 0;
			if (a == 16'h0B00) begin my_rd <= {4'd0, vid_opt}; if (creg_we) vid_opt <= creg_wdata[3:0]; end
			else if (a[15:2] == 14'h02C1) begin
				my_rd <= media_len[8 * a[1:0] +: 8];
				if (creg_we && hold) begin media_len[8 * a[1:0] +: 8] <= creg_wdata; if (a[1:0] == 2'd3) len_written <= 1; end
			end
			else if (a[15:5] == 11'h059) my_rd <= cant && a[4:0] < MS_N ? MS_TEXT[8 * (MS_N - 1 - a[4:0]) +: 8] : 8'd0;
			else my_rd <= (a - 16'h0F00) < SR_N ? SR_TEXT[8 * (SR_N - 1 - (a - 16'h0F00)) +: 8] : 8'd0;
		end
		if (hold && !hold_q) begin media_len <= 0; len_written <= 0; rom_loaded <= 0; cant <= 0; running <= 0; end
		if (rom_wr && rom_addr == 24'h201FFF) rom_loaded[0] <= 1;
		if (rom_wr && rom_addr == 24'h211FFF) rom_loaded[1] <= 1;
		if (!hold && hold_q) begin
			cant <= rom_loaded != 2'b11 || !len_written || media_len > 32'd16384;
			running <= rom_loaded == 2'b11 && len_written && media_len <= 32'd16384;
		end
		core_status <= {14'd0, cant, running};
	end

	// ---- master clock: 238,944 edges per 961,250 pixel clocks (docs/VIDEO.md "Clocks")
	reg [19:0] mph = 0; reg me = 0;
	always @(posedge pclk) begin
		if (mph + 20'd119472 >= 20'd480625) begin mph <= mph + 20'd119472 - 20'd480625; me <= 1; end
		else begin mph <= mph + 20'd119472; me <= 0; end
	end

	// ---- SAM stand-in: E/Q from master edges, fast mode (R1), TY, F (video base)
	reg [3:0] mc = 0;                               // master edges within a slow E cycle
	reg       sam_r1 = 0, sam_ty = 0;
	reg [6:0] sam_f = 7'h02;                        // display offset in 512-byte pages ($0400)
	reg [2:0] sam_v = 0;
	reg       cpu_e = 0, cpu_q = 0;                 // clock the unmodified CPU (stand-in)
	wire      run = !pause;
	always @(posedge pclk) if (me) begin
		mc <= mc + 1'd1;
		if (run) begin
			if (sam_r1) begin cpu_q <= mc[2:0] == 3'd0 ? 1'b1 : mc[2:0] == 3'd4 ? 1'b0 : cpu_q;
			                  cpu_e <= mc[2:0] == 3'd2 ? 1'b1 : mc[2:0] == 3'd6 ? 1'b0 : cpu_e; end
			else begin        cpu_q <= mc == 4'd0 ? 1'b1 : mc == 4'd8 ? 1'b0 : cpu_q;
			                  cpu_e <= mc == 4'd4 ? 1'b1 : mc == 4'd12 ? 1'b0 : cpu_e; end
		end
	end
	// window: 8 master edges; wc counts pixel clocks within it
	reg [5:0] wc = 0; reg wodd = 0;
	always @(posedge pclk) begin
		if (me && mc[2:0] == 3'd7) begin wc <= 0; wodd <= mc[3]; end
		else if (wc != 6'd63) wc <= wc + 1'd1;
	end
	// a CPU cycle starts where E falls
	reg e_q = 0; always @(posedge pclk) e_q <= cpu_e;
	wire cyc_start = e_q && !cpu_e;

	// ---- the CPU
	wire [7:0] cpu_do; wire [15:0] cpu_a; wire cpu_rnw;
	reg  [7:0] cpu_di = 0;
	wire pia0_irq, pia1_irq;
	reg  [7:0] clr_cnt_hi = 0; reg clearing = 0;
	wire cpu_rst_n = !(hold || clearing);
	mc6809i cpu (.D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw), .E(cpu_e), .Q(cpu_q), .BS(), .BA(),
		.nIRQ(!pia0_irq), .nFIRQ(!pia1_irq), .nNMI(1'b1), .AVMA(), .BUSY(), .LIC(), .nHALT(1'b1),
		.nRESET(cpu_rst_n), .nDMABREQ(1'b1), .RegData());

	// address decode (CoCo 2 map; TY = 1: all RAM up to $FEFF)
	wire io    = cpu_a[15:8] == 8'hFF;
	wire is_ram = sam_ty ? !io : !cpu_a[15];
	wire is_rom = !sam_ty && cpu_a[15:14] == 2'b10;               // $8000-$BFFF
	wire is_cart = !sam_ty && cpu_a[15:14] == 2'b11 && !io;       // $C000-$FEFF
	wire is_vec = io && cpu_a[7:4] == 4'hF;                       // vectors from BASIC's top
	wire is_pia0 = io && cpu_a[7:5] == 3'b000, is_pia1 = io && cpu_a[7:5] == 3'b001;
	wire is_sam = io && cpu_a[7:5] == 3'b110;                     // $FFC0-$FFDF
	reg  strobe = 0;                                              // one pixel clock at each cycle's end
	always @(posedge pclk) strobe <= cyc_start && run;
	always @(posedge pclk) if (strobe && !cpu_rnw && is_sam) case (cpu_a[4:1])
		4'h0, 4'h1, 4'h2: sam_v[cpu_a[2:1]] <= cpu_a[0];
		4'h3, 4'h4, 4'h5, 4'h6, 4'h7, 4'h8, 4'h9: sam_f[cpu_a[4:1] - 4'h3] <= cpu_a[0];
		4'hC: sam_r1 <= cpu_a[0];
		4'hF: sam_ty <= cpu_a[0];
		default: ;
	endcase

	// ---- ROM (16 KB) and cartridge (16 KB) in BSRAM, written by the stream
	reg [7:0] rom [0:16383];
	reg [7:0] cart [0:16383];
	always @(posedge pclk) begin
		if (rom_wr && rom_addr[23:13] == 11'h100) rom[{1'b1, rom_addr[12:0]}] <= rom_data;   // 0x200000: BASIC at $A000
		if (rom_wr && rom_addr[23:13] == 11'h108) rom[{1'b0, rom_addr[12:0]}] <= rom_data;   // 0x210000: Extended at $8000
		if (rom_wr && rom_addr[23:14] == 0 && {8'd0, rom_addr} < media_len) cart[rom_addr[13:0]] <= rom_data;
	end
	reg [7:0] rom_q = 0, cart_q = 0;
	wire [13:0] rom_ra = is_vec ? {1'b1, 9'h1FF, cpu_a[3:0]} : cpu_a[13:0];
	// cartridge: offset o -> o mod P, $FF at or past the length (docs/LOADING.md)
	wire [13:0] cmask = media_len <= 2048 ? 14'h07FF : media_len <= 4096 ? 14'h0FFF : media_len <= 8192 ? 14'h1FFF : 14'h3FFF;
	wire [13:0] coff = cpu_a[13:0] & cmask;
	reg  cart_pad = 0;
	always @(posedge pclk) begin rom_q <= rom[rom_ra]; cart_q <= cart[coff]; cart_pad <= {18'd0, coff} >= media_len; end

	// ---- PIAs
	wire [7:0] pia0_do, pia1_do, p0a_out, p0b_out, p1a_out, p1b_out;
	wire vdg_hs, vdg_fs;
	reg  [7:0] kb_rows = 8'hFF;                                   // stand-in keyboard: pads on the column lines
	always @(posedge pclk) kb_rows <= ~((p0b_out == 8'hFE) ? pad1[7:0] : (p0b_out == 8'hFD) ? pad1[15:8] : 8'h00);
	reg  dac_hi = 0;                                              // joystick comparator stand-in
	always @(posedge pclk) dac_hi <= p1a_out[7:2] > {pad2[5:0]};
	wire cart_line = media_len != 0 && cpu_q;                     // autostart Program Pak: CART tied to Q
	pia6520 pia0 (.data_out(pia0_do), .data_in(cpu_do), .addr(cpu_a[1:0]), .strobe(strobe && is_pia0), .we(!cpu_rnw),
		.irq(pia0_irq), .porta_out(p0a_out), .porta_in({dac_hi, kb_rows[6:0]}), .portb_out(p0b_out), .portb_in(8'hFF),
		.ca1_in(vdg_hs), .ca2_out(), .ca2_in(1'b1), .cb1_in(vdg_fs), .cb2_out(), .cb2_in(1'b1), .clk(pclk), .reset(!cpu_rst_n));
	pia6520 pia1 (.data_out(pia1_do), .data_in(cpu_do), .addr(cpu_a[1:0]), .strobe(strobe && is_pia1), .we(!cpu_rnw),
		.irq(pia1_irq), .porta_out(p1a_out), .porta_in(8'hFF), .portb_out(p1b_out), .portb_in({5'h1F, opt[1:0] == 0, 2'b11}),
		.ca1_in(1'b1), .ca2_out(), .ca2_in(1'b1), .cb1_in(cart_line), .cb2_out(), .cb2_in(1'b1), .clk(pclk), .reset(!cpu_rst_n));

	// ---- SDRAM: RAM (64 KB) on the slot schedule (docs/MEMORY_BUDGET.md)
	reg        wr_req = 0, rd_req = 0; reg [20:0] wr_addr = 0; reg [31:0] wr_data = 0; reg [3:0] wr_be = 0;
	reg [12:0] rd_row = 0; wire wr_ack, rd_ack, rd_valid, rd_done, sd_init; wire [7:0] rd_col; wire [31:0] rd_data;
	tl_sdram #(.CLK_HZ(57_600_000), .RD_WORDS(1), .RD_NEG(1)) sdram (.clk(pclk), .rst(rst), .init_done(sd_init),
		.wr_req(wr_req), .wr_addr(wr_addr), .wr_data(wr_data), .wr_be(wr_be), .wr_ack(wr_ack),
		.rd_req(rd_req), .rd_row(rd_row), .rd_ack(rd_ack), .rd_valid(rd_valid), .rd_col(rd_col), .rd_data(rd_data), .rd_done(rd_done),
		.sdram_clk(O_sdram_clk), .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
		.sdram_cas_n(O_sdram_cas_n), .sdram_we_n(O_sdram_wen_n), .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
		.sdram_dqm(O_sdram_dqm), .sdram_dq(IO_sdram_dq));
	function [20:0] waddr(input [15:0] ba); waddr = {7'd0, ba[15:12], ba[11:10], ba[9:2]}; endfunction

	// video fetch request (from the video stand-in), CPU access latched at the cycle start
	reg        v_want = 0; reg [15:0] v_addr = 0; reg [7:0] v_byte = 0; reg v_got = 0;
	reg        c_pend = 0, c_wr = 0; reg [15:0] c_addr = 0; reg [7:0] c_wdata = 0; reg [7:0] c_rdata = 0;
	reg  [1:0] owner = 0;                           // 1 video, 2 CPU read, 3 write (clear or CPU)
	reg  [1:0] lane = 0;
	reg  [15:0] clr_addr = 0;
	reg        hold_q2 = 0;
	always @(posedge pclk) begin
		hold_q2 <= hold;
		if (hold && !hold_q2) begin clearing <= 1; clr_addr <= 0; end
		if (cyc_start && run && is_ram && cpu_rst_n) begin c_pend <= 1; c_wr <= !cpu_rnw; c_addr <= cpu_a; c_wdata <= cpu_do; end
		v_got <= 0;
		if (wr_ack) wr_req <= 0;
		if (rd_ack) rd_req <= 0;
		// V slot: even windows, clock 0
		if (wc == 6'd0 && !wodd && v_want && !wr_req && !rd_req) begin
			rd_req <= 1; rd_row <= waddr(v_addr)[20:8]; owner <= 2'd1; lane <= v_addr[1:0];
		end
		// C slot: clock 12, the CPU's access (or the clear while held)
		if (wc == 6'd12 && !wr_req && !rd_req) begin
			if (clearing) begin
				wr_req <= 1; wr_addr <= waddr(clr_addr); wr_data <= 0; wr_be <= 4'hF; owner <= 2'd3;
				clr_addr <= clr_addr + 16'd4;
				if (clr_addr == 16'hFFFC) clearing <= 0;
			end else if (c_pend) begin
				c_pend <= 0;
				if (c_wr) begin wr_req <= 1; wr_addr <= waddr(c_addr); wr_data <= {4{c_wdata}}; wr_be <= 4'b0001 << c_addr[1:0]; owner <= 2'd3; end
				else begin rd_req <= 1; rd_row <= waddr(c_addr)[20:8]; owner <= 2'd2; lane <= c_addr[1:0]; end
			end
		end
		if (rd_valid) begin
			if (owner == 2'd1) begin v_byte <= rd_data[8 * lane +: 8]; v_got <= 1; end
			if (owner == 2'd2) c_rdata <= rd_data[8 * lane +: 8];
		end
	end

	// CPU data in
	always @(posedge pclk)
		cpu_di <= is_ram ? c_rdata : (is_rom || is_vec) ? rom_q : is_cart ? (cart_pad ? 8'hFF : cart_q) :
		          is_pia0 ? pia0_do : is_pia1 ? pia1_do : 8'hFF;

	// ---- video stand-in: timing (456 dots x 262 lines at master / 2), address, dots
	reg [8:0] hd = 0, vd = 0; reg dph = 0;
	always @(posedge pclk) if (me) begin
		dph <= ~dph;
		if (dph) begin
			hd <= hd == 9'd455 ? 9'd0 : hd + 1'd1;
			if (hd == 9'd455) vd <= vd == 9'd261 ? 9'd0 : vd + 1'd1;
		end
	end
	assign vdg_hs = !(hd >= 9'd380 && hd < 9'd420);
	assign vdg_fs = !(vd >= 9'd243 && vd < 9'd249);
	wire pic_line = vd >= 9'd25 && vd < 9'd217, pic_dot = hd >= 9'd58 && hd < 9'd314;
	wire [7:0] pline = vd - 9'd25;
	wire [4:0] bcol  = (hd - 9'd58) >> 3;
	wire       css = p1b_out[3]; wire ag = p1b_out[7]; wire [2:0] gm = p1b_out[6:4];
	always @(posedge pclk) begin
		if (pic_line && hd >= 9'd50 && hd < 9'd306 && hd[2:0] == 3'd2 && dph && me)
			begin v_want <= 1; v_addr <= {sam_f, 9'd0} + {pline, 5'd0} + {11'd0, bcol + 5'd1}; end
		else if (v_got) v_want <= 0;
	end
	// character ROM (stand-in contents) and the dot shifter
	reg [7:0] chr [0:767];
	initial $readmemh(`CHR_HEX, chr);
	reg [7:0] cur = 0, nxt = 0, sh = 0; reg [7:0] chr_q = 0; reg [3:0] crow = 0;
	always @(posedge pclk) begin
		if (v_got) nxt <= v_byte;
		chr_q <= chr[{nxt[5:0], 4'd0} + crow];
		if (me && dph) begin
			if (hd[2:0] == 3'd2) begin cur <= nxt; sh <= ag ? nxt : chr_q; end
			else sh <= {sh[6:0], 1'b0};
			if (hd == 9'd0) crow <= crow == 4'd11 ? 4'd0 : crow + 1'd1;
		end
	end
	// dot color index (8 bits), with the artifact pair table (stand-in)
	reg [7:0] dot = 0; reg pbit = 0;
	wire [1:0] art = opt[7:4] == 0 ? 2'd1 : opt[7:4] == 1 ? 2'd2 : 2'd0;
	always @(posedge pclk) if (me && dph) begin
		pbit <= sh[7];
		if (!pic_line || !pic_dot) dot <= {5'd0, css, 2'b00};
		else if (!ag) dot <= {3'd1, cur[6:4], sh[7] ^ cur[6], css};
		else if (gm == 3'b111 && art != 0) dot <= {4'd2, art, pbit, sh[7]};
		else dot <= {3'd3, gm, css, sh[7]};
	end

	// ---- the 48-line ring (docs/VIDEO.md): window 320 x 240 dots
	reg [7:0] ring [0:15359];
	wire [8:0] wx = hd - 9'd26; wire [8:0] wy = vd - 9'd1;
	reg  [5:0] wslot = 0; reg [13:0] wbase = 0;
	always @(posedge pclk) if (me && dph) begin
		if (wx < 9'd320 && wy < 9'd240) ring[wbase + wx] <= dot;
		if (hd == 9'd455 && wy < 9'd240) begin
			wslot <= wy == 9'd239 ? 6'd0 : wslot == 6'd47 ? 6'd0 : wslot + 1'd1;
			wbase <= wy == 9'd239 ? 14'd0 : wslot == 6'd47 ? 14'd0 : wbase + 14'd320;
		end
	end

	// ---- screen: 1538 x 625, scaler with two-row line buffers, four samples
	reg [10:0] hx = 0; reg [9:0] vy = 0;
	always @(posedge pclk) begin
		hx <= hx == H_TOT - 1 ? 11'd0 : hx + 1'd1;
		if (hx == H_TOT - 1) vy <= vy == V_TOT - 1 ? 10'd0 : vy + 1'd1;
		if (hx == 0 && vy == 600) vid_opt_f <= vid_opt;           // options latched at vertical blank
	end
	wire fill = vid_opt_f[0] | vid_opt_f[2], stretch = vid_opt_f[2], sharp = vid_opt_f[1];
	wire [10:0] x0 = stretch ? 11'd0 : fill ? 11'd112 : 11'd192;
	wire [10:0] xw = stretch ? 11'd1024 : fill ? 11'd800 : 11'd640;
	wire [9:0]  y0 = fill ? 10'd0 : 10'd60;
	wire [9:0]  yh = fill ? 10'd600 : 10'd480;
	// source row per screen line, and the half-row flag (2.5x: lines 0,1 = r, 2 = r/r+1, 3,4 = r+1)
	reg [7:0] srow = 0; reg [2:0] ph5 = 0; reg sv = 0; reg in_y = 0;
	always @(posedge pclk) if (hx == H_TOT - 1) begin
		if (vy + 1'd1 == y0 || (vy == V_TOT - 1 && y0 == 0)) begin srow <= 0; ph5 <= 0; in_y <= 1; sv <= 0; end
		else if (in_y) begin
			if (fill) begin
				ph5 <= ph5 == 3'd4 ? 3'd0 : ph5 + 1'd1;
				sv  <= ph5 == 3'd1;
				if (ph5 == 3'd2 || ph5 == 3'd4) srow <= srow + 1'd1;
			end else begin ph5 <= {2'd0, ~ph5[0]}; sv <= 0; if (ph5[0]) srow <= srow + 1'd1; end
			if (vy + 1'd1 == y0 + yh) in_y <= 0;
		end
	end
	// line buffers: four rows of 320, two copies (row r and row r+1 read together),
	// filled from the ring one row ahead
	reg [7:0] lb_a [0:1279]; reg [7:0] lb_c [0:1279];
	reg [8:0] cx = 0; reg [7:0] crow_s = 0; reg copying = 0; reg [7:0] ring_q = 0; reg [10:0] lb_w = 0; reg cp_v = 0;
	reg [13:0] rbase = 0;
	always @(posedge pclk) begin
		cp_v <= 0;
		if (!copying && hx == 11'd1030) begin
			copying <= 1; cx <= 0; crow_s <= srow + 8'd2;
			rbase <= ((srow + 8'd2) % 8'd48) * 14'd320;
		end else if (copying) begin
			ring_q <= ring[rbase + cx]; cp_v <= 1; lb_w <= {crow_s[1:0], 9'd0} + cx;
			cx <= cx + 1'd1;
			if (cx == 9'd319) copying <= 0;
		end
		if (cp_v) begin lb_a[lb_w] <= ring_q; lb_c[lb_w] <= ring_q; end
	end
	// horizontal: source column and next-column share (quarters), by a DDA
	reg [8:0] scol = 0; reg [7:0] hacc = 0; reg [1:0] sh4 = 0; reg in_x = 0;
	wire [7:0] hnum = stretch ? 8'd5 : fill ? 8'd2 : 8'd1, hden = stretch ? 8'd16 : fill ? 8'd5 : 8'd2;
	always @(posedge pclk) begin
		if (hx + 1'd1 == x0) begin scol <= 0; hacc <= 0; in_x <= 1; end
		else if (in_x) begin
			if (hacc + hnum >= hden) begin hacc <= hacc + hnum - hden; scol <= scol + 1'd1; end
			else hacc <= hacc + hnum;
			sh4 <= sharp ? 2'd0 : (({hacc, 2'b00} / hden) > 8'd3 ? 2'd3 : ({hacc, 2'b00} / hden));
			if (hx + 1'd1 == x0 + xw) in_x <= 0;
		end
	end
	reg [7:0] qa = 0, qb = 0, qc = 0, qd = 0; reg [8:0] scol_q = 0; reg [1:0] h_q = 0; reg v_q = 0, on_q = 0, on_q2 = 0;
	always @(posedge pclk) begin
		scol_q <= scol; h_q <= sh4; v_q <= sv && !sharp; on_q <= in_x && in_y; on_q2 <= on_q;
		qb <= lb_a[{srow[1:0], 9'd0} + scol + 1'd1];
		qd <= lb_c[{srow[1:0] + 2'd1, 9'd0} + scol + 1'd1];
		if (scol != scol_q) begin qa <= qb; qc <= qd; end
	end
	// blend: four palette reads (LUTs) and the area mix (as a26_blend)
	reg [23:0] pal [0:31] /* synthesis syn_romstyle = "distributed_rom" */;
	integer pi;
	initial for (pi = 0; pi < 32; pi = pi + 1) pal[pi] = {pi[4:0], 3'd0, ~pi[4:0], 3'd0, pi[2:0], pi[4:0]};
	reg [23:0] ra = 0, rb = 0, rc = 0, rd = 0; reg [1:0] h1 = 0; reg v1 = 0, on1 = 0;
	always @(posedge pclk) begin ra <= pal[qa[4:0]]; rb <= pal[qb[4:0]]; rc <= pal[qc[4:0]]; rd <= pal[qd[4:0]]; h1 <= h_q; v1 <= v_q; on1 <= on_q2; end
	function [9:0] mix(input [7:0] x, input [7:0] y, input [1:0] h); mix = x * (3'd4 - h) + y * h; endfunction
	reg [10:0] mr = 0, mg = 0, mb = 0; reg v2 = 0, on2 = 0; reg [9:0] tr = 0, tg = 0, tb = 0;
	always @(posedge pclk) begin
		tr <= mix(ra[23:16], rb[23:16], h1); tg <= mix(ra[15:8], rb[15:8], h1); tb <= mix(ra[7:0], rb[7:0], h1);
		mr <= mix(rc[23:16], rd[23:16], h1); mg <= mix(rc[15:8], rd[15:8], h1); mb <= mix(rc[7:0], rd[7:0], h1);
		v2 <= v1; on2 <= on1;
	end
	reg [23:0] rgb = 0; reg rgb_on = 0;
	always @(posedge pclk) begin
		rgb <= v2 ? {8'((tr + mr) >> 3), 8'((tg + mg) >> 3), 8'((tb + mb) >> 3)} : {tr[9:2], tg[9:2], tb[9:2]};
		rgb_on <= on2;
	end

	// ---- in-game menu window and DVI out (as the Atari core)
	reg [10:0] hx_d [0:5]; reg [9:0] vy_d [0:5];
	integer di;
	always @(posedge pclk) begin
		hx_d[0] <= hx; vy_d[0] <= vy;
		for (di = 1; di < 6; di = di + 1) begin hx_d[di] <= hx_d[di-1]; vy_d[di] <= vy_d[di-1]; end
	end
	wire [15:0] osd_color; wire osd_nodim;
	tl_osd osd (.wclk(pclk), .wr(rom_wr & rom_addr[23]), .waddr(rom_addr[9:0]), .wdata(rom_data),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(osd_ack), .creg_rdata(osd_rd), .pclk(pclk), .x(hx_d[5]), .y(vy_d[5]), .color(osd_color), .nodim(osd_nodim));
	reg [8:0] de_d = 0, hs_d = 0, vs_d = 0;
	always @(posedge pclk) begin
		de_d <= {de_d[7:0], hx < 1024 && vy < 600};
		hs_d <= {hs_d[7:0], !(hx >= 1184 && hx < 1320)};
		vs_d <= {vs_d[7:0], vy >= 603 && vy < 609};
	end
	wire [23:0] dim = {1'b0, rgb[23:17], 1'b0, rgb[15:9], 1'b0, rgb[7:1]};
	wire [23:0] pic = rgb_on ? (menu_on && !osd_nodim ? dim : rgb) : 24'd0;
	reg  [23:0] pix_o = 0;
	always @(posedge pclk)
		pix_o <= menu_on && osd_color[15] ? {osd_color[4:0], 3'd0, osd_color[9:5], 3'd0, osd_color[14:10], 3'd0} : pic;
	assign creg_ack = usb_ack | aud_ack | osd_ack | co_ack | my_ack;
	assign creg_rdata = usb_ack ? usb_rd : aud_ack ? aud_rd : osd_ack ? osd_rd : co_ack ? co_rd : my_rd;
	gw_dvi_tx dvi (.pclk(pclk), .sclk(hclk5), .rst(rst), .de(de_d[8]), .hs(hs_d[8]), .vs(vs_d[8]),
		.r(pix_o[23:16]), .g(pix_o[15:8]), .b(pix_o[7:0]),
		.tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n), .tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n));

	// ---- sound stand-in: the 6-bit DAC and the 1-bit sound
	reg [15:0] snd_p = 0;
	always @(posedge pclk) snd_p <= {1'b0, p1a_out[7:2], 9'd0} + {p1b_out[1], 12'd0};
	reg [15:0] s48a = 0, s48b = 0;
	always @(posedge clk48) begin s48a <= snd_p; s48b <= s48a; end
	wire frame_start;
	tl_audio_out aout (.clk48(clk48), .reset(r48[2]), .level(level), .mute(mute), .left(s48b), .right(s48b),
		.bclk(i2s_bclk), .lrclk(i2s_lrclk), .data(i2s_din), .frame_start(frame_start));
	assign pa_en = 1'b0;

	assign led = ~{sd_init, clearing, running, pause, hold, cant};
endmodule
