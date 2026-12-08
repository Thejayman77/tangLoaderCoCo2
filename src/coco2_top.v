// The CoCo 2 core for tangLoader (core id 0x04): the machine (src/coco_cpu_sam.v,
// the 6809 on the SAM, with tl_sdram's single-access port), the ROMs and
// cartridge (src/coco_load.v), two PIAs (src/pia/pia6520_ddr), the video
// chip's picture side (src/video/coco_vdg.v) into the ring and the scaler,
// the keyboard (src/coco_kbd.v), joysticks (src/coco_joy.v) and sound
// (src/coco_sound.v), on the platform's shell, USB, hotkeys, volume, core
// options and in-game menu window. Built by build.sh; it grew out of the
// timing build (docs/SAM_TIMING.md, "Timing"), whose checks build.sh keeps.
//
// The cartridge's /NMI and /HALT are not driven (no v1 cartridge uses them):
// both inactive. The LEDs show SDRAM ready, machine reset, running, pause,
// hold and an error (a missed RAM access or a refused launch).
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco2_top (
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
	localparam H_TOT = 1502, V_TOT = 640;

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
	wire clock_ready, rst, rst48;
	tl_pll_qualify lock_start (.ref_clk(sys_clk), .pll_lock(vlock), .ready(clock_ready));
	CLKDIV #(.DIV_MODE("5"), .GSREN("false")) div5 (.CLKOUT(pclk), .HCLKIN(hclk5), .RESETN(clock_ready), .CALIB(1'b0));
	tl_domain_reset #(.HOLD_CYCLES(256)) pixel_reset (.clk(pclk), .async_reset(!clock_ready), .reset(rst));
	tl_domain_reset usb_reset (.clk(clk48), .async_reset(!clock_ready || rst), .reset(rst48));


	// ---- shell
	wire        rom_wr; wire [23:0] rom_addr; wire [7:0] rom_data; wire [23:0] core_ctrl;
	wire        creg_req, creg_we; wire [15:0] creg_addr; wire [7:0] creg_wdata; wire creg_ack; wire [7:0] creg_rdata;
	wire        menu_req; wire [15:0] pad1, pad2; reg [15:0] core_status = 0;
	tl_shell #(.RESETTABLE(1), .CORE_ID(8'h04), .FILT(4), .CLK_KHZ(57600)) shell (
		.rst(rst), .clk(pclk), .tck_pad_i(tck_pad_i), .tms_pad_i(tms_pad_i), .tdi_pad_i(tdi_pad_i), .tdo_pad_o(tdo_pad_o),
		.sd_clk(sd_clk), .sd_mosi(sd_cmd), .sd_cs_n(sd_dat3), .sd_miso(sd_dat0),
		.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data), .rom_ready(1'b1),
		.core_ctrl(core_ctrl), .core_status(core_status), .core_info({pad2, pad1}), .menu_req(menu_req),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(creg_ack), .creg_rdata(creg_rdata));
	assign sd_dat1 = 1'b1, sd_dat2 = 1'b1;
	wire hold = core_ctrl[0], pause = core_ctrl[1], menu_on = core_ctrl[2];

	// ---- platform register blocks
	wire usb_ack, aud_ack, osd_ack, co_ack; wire [7:0] usb_rd, aud_rd, osd_rd, co_rd;
	wire [63:0] kbd; wire kbd_stb; wire [15:0] jpad1, jpad2; wire [37:0] jaxis1, jaxis2;
	tl_usb_port #(.RESETTABLE(1)) usb (.rst(rst), .clk(pclk), .clk48(clk48), .rst48(rst48), .usb_dp(usb_dp), .usb_dn(usb_dn),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(usb_ack), .creg_rdata(usb_rd), .pad1(pad1), .pad2(pad2), .kbd(kbd), .kbd_stb(kbd_stb),
		.jpad1(jpad1), .jpad2(jpad2), .jaxis1(jaxis1), .jaxis2(jaxis2));
	tl_hotkeys #(.CLK_HZ(57600000), .RESETTABLE(1)) hk (.rst(rst), .clk(pclk), .pad1(pad1), .pad2(pad2), .menu_req(menu_req));
	wire [4:0] level; wire mute;
	tl_audio_ctl actl (.clk(pclk), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(aud_ack), .creg_rdata(aud_rd), .vol_up(1'b0), .vol_down(1'b0), .level(level), .mute(mute));
	wire [63:0] opt;
	tl_coreopt #(.NOPT(4), .DESC("TO1\nMemory=64K,32K,16K\nArtifacts=Red,Blue,Off\nKeyboard=Symbol,Position\nColors=Vivid,MAME\n")) copt (
		.clk(pclk), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(co_ack), .creg_rdata(co_rd), .opt(opt));

	// ---- this core's registers: 0xB00 picture (here); 0xB04-0xB07 media
	// length, 0xB20-0xB3F message, 0xF00-0xFBF system-ROM descriptor
	// (coco_load, below; docs/LOADING.md)
	reg  [3:0]  vid_opt = 0, vid_opt_f = 0;        // vid_opt_f: latched at the screen's vertical blank
	reg my_ack = 0; reg [7:0] my_rd = 0;
	wire [1:0] ld_status; wire ld_ack, clr_start, cart_in; wire [7:0] ld_rd;
	always @(posedge pclk) core_status <= {14'd0, ld_status};
	wire cant = ld_status[1], running = ld_status[0];

	// ---- master clock: 238,944 edges per 961,280 pixel clocks (docs/VIDEO.md "Clocks")
	reg [19:0] mph = 0; reg me = 0;
	always @(posedge pclk) begin
		if (mph + 20'd7467 >= 20'd30040) begin mph <= mph + 20'd7467 - 20'd30040; me <= 1; end
		else begin mph <= mph + 20'd7467; me <= 0; end
	end

	// ---- the machine: the real CPU on the real SAM (src/coco_cpu_sam.v)
	wire        run = !pause;
	wire [15:0] bus_addr, sam_reg;
	wire [2:0]  bus_sel;
	wire        bus_rnw, bus_valid, bus_wr, bus_rd, in_reset, err_miss, cpu_q;
	wire [7:0]  bus_wdata;
	wire        pia0_irq, pia1_irq;
	wire        sd_req, sd_we, sd_ref, sd_ready, sd_rvalid;
	wire [20:0] sd_addr; wire [31:0] sd_wdata, sd_rdata; wire [3:0] sd_be;
	wire        v_got; wire [7:0] v_byte; wire vdg_hs, vdg_fs, vdg_da0; wire [8:0] vdg_line; wire [5:0] vdg_cyc;
	wire [3:0]  m_tau;
	wire [7:0]  p1b_out;
	// the video chip's mode pins from PIA1 PB7-PB3: A/G, GM2, GM1, GM0, CSS (MAME
	// coco.cpp); 16-byte modes are A/G with GM = 000 (CG1), 001 (RG1), 011
	// (RG2), 101 (RG3) (MAME mc6847.cpp, record_body_scanline)
	wire        vdg_long = p1b_out[7] & (p1b_out[6:4] == 3'd0 || p1b_out[6:4] == 3'd1 ||
	                                     p1b_out[6:4] == 3'd3 || p1b_out[6:4] == 3'd5);
	wire [15:0] ram_mask = opt[1:0] == 2'd1 ? 16'h7FFF : opt[1:0] == 2'd2 ? 16'h3FFF : 16'hFFFF;
	wire [7:0]  rom_q, io_q;
	coco_cpu_sam machine (
		.clk(pclk), .m_en(me), .rst(rst | hold), .clr_start(clr_start), .clearing(), .run(run), .ram_mask(ram_mask),
		.nIRQ(!pia0_irq), .nFIRQ(!pia1_irq), .nNMI(1'b1), .nHALT(1'b1),               // cartridge /NMI, /HALT: not driven
		.bus_addr(bus_addr), .bus_sel(bus_sel), .bus_rnw(bus_rnw), .bus_wdata(bus_wdata),
		.bus_valid(bus_valid), .bus_wr(bus_wr), .bus_rd(bus_rd), .rom_q(rom_q), .io_q(io_q),
		.vdg_long(vdg_long), .vid_addr(), .vid_valid(v_got), .vid_q(v_byte),
		.vdg_da0(vdg_da0), .vdg_hs(vdg_hs), .vdg_fs(vdg_fs), .vdg_line(vdg_line), .vdg_cyc(vdg_cyc),
		.sd_req(sd_req), .sd_we(sd_we), .sd_ref(sd_ref), .sd_addr(sd_addr), .sd_wdata(sd_wdata),
		.sd_be(sd_be), .sd_ready(sd_ready), .sd_rvalid(sd_rvalid), .sd_rdata(sd_rdata),
		.in_reset(in_reset), .e_fall(m_efall), .sam_reg(sam_reg), .tau(m_tau), .E(), .Q(cpu_q),
		.cpu_addr(), .cpu_rnw(), .cpu_dout(), .cpu_bs(), .cpu_ba(), .err_miss(err_miss));

	// ---- the launch: registers, system ROMs and cartridge in BSRAM, status
	coco_load load (.clk(pclk), .hold(hold),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(ld_ack), .creg_rdata(ld_rd),
		.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data),
		.clr_start(clr_start), .status(ld_status), .cart(cart_in),
		.bus_addr(bus_addr), .bus_sel(bus_sel), .rom_q(rom_q));

	// ---- PIAs, on the device bus
	wire [7:0] pia0_do, pia1_do, p0a_out, p0b_out, p1a_out, p0a_ddr, p0b_ddr, p0b_in, p1a_ddr, p1b_ddr;
	wire       p0_ca2, p0_cb2, p0_ca2_oe, p0_cb2_oe, p1_cb2, p1_cb2_oe;
	// the lines as driven (docs/SOUND_JOYSTICK.md): CA2/CB2 set as inputs read 0
	// (MAME: SNDEN low at reset); port pins set as inputs read 1
	wire [1:0] snd_sel = {p0_cb2_oe & p0_cb2, p0_ca2_oe & p0_ca2};
	wire       snden   = p1_cb2_oe & p1_cb2;
	wire [5:0] dac     = (p1a_out[7:2] & p1a_ddr[7:2]) | ~p1a_ddr[7:2];
	wire       sbs     = p1b_ddr[1] ? p1b_out[1] : 1'b1;
	wire [1:0] fire; wire joy_pa7;                                // the joysticks (coco_joy, below)
	assign io_q = bus_sel == 3'd4 ? pia0_do : bus_sel == 3'd5 ? pia1_do : 8'hFF;
	wire [6:0] kb_rows;                                           // the keyboard (docs/KEYBOARD.md)
	coco_kbd kb (.clk(pclk), .kbd(kbd), .kbd_stb(kbd_stb), .position(opt[11:8] == 4'd1), .menu_on(menu_on),
		.fire(fire), .pa_o(p0a_out), .pa_ddr(p0a_ddr), .pb_o(p0b_out), .pb_ddr(p0b_ddr),
		.pa_in(kb_rows), .pb_in(p0b_in), .keys());
	coco_joy joy (.clk(pclk), .jpad1(jpad1), .jpad2(jpad2), .jaxis1(jaxis1), .jaxis2(jaxis2), .menu_on(menu_on), .sel(snd_sel), .dac(dac),
		.pa7(joy_pa7), .fire(fire));
	wire cart_line = cart_in && cpu_q;                     // autostart Program Pak: CART tied to Q
	wire bus_st = bus_wr | bus_rd;
	pia6520_ddr pia0 (.data_out(pia0_do), .data_in(bus_wdata), .addr(bus_addr[1:0]), .strobe(bus_st && bus_sel == 3'd4), .we(!bus_rnw),
		.irq(pia0_irq), .porta_out(p0a_out), .porta_in({joy_pa7, kb_rows}), .portb_out(p0b_out), .portb_in(p0b_in),
		.ddra_out(p0a_ddr), .ddrb_out(p0b_ddr), .ca2_oe(p0_ca2_oe), .cb2_oe(p0_cb2_oe),
		.ca1_in(vdg_hs), .ca2_out(p0_ca2), .ca2_in(1'b1), .cb1_in(vdg_fs), .cb2_out(p0_cb2), .cb2_in(1'b1), .clk(pclk), .reset(in_reset));
	pia6520_ddr pia1 (.data_out(pia1_do), .data_in(bus_wdata), .addr(bus_addr[1:0]), .strobe(bus_st && bus_sel == 3'd5), .we(!bus_rnw),
		.irq(pia1_irq), .porta_out(p1a_out), .porta_in(8'hFF), .portb_out(p1b_out), .portb_in({5'h1F, opt[1:0] == 0, 2'b11}),
		.ddra_out(p1a_ddr), .ddrb_out(p1b_ddr), .ca2_oe(), .cb2_oe(p1_cb2_oe),
		.ca1_in(1'b1), .ca2_out(), .ca2_in(1'b1), .cb1_in(cart_line), .cb2_out(p1_cb2), .cb2_in(1'b1), .clk(pclk), .reset(in_reset));

	// ---- machine counters for checking the CPU's pace on the board (debug, 0xC00-0xC0F):
	// per video frame (FS falling to FS falling): E cycles (a real CoCo 2 at the slow
	// rate: 14,934), IRQ and FIRQ edges; the minimum and maximum since the last reset
	// (a write to 0xC0F resets them); the SAM's rate bits; a frame count.
	//   C00-01 E cycles, last frame     C02-03 minimum      C04-05 maximum
	//   C06 IRQ edges, last frame       C07 FIRQ edges      C08 most IRQ  C09 most FIRQ
	//   C0A {TY, R1, R0}                C0B frames (wraps)
	// Reading C00 takes a snapshot of all twelve bytes; C01-C0B read the snapshot, so a
	// block read from C00 (the S3's /api/creg) is one consistent moment, never two frames.
	wire        m_efall;
	reg  [15:0] dc_e = 0, dc_last = 0, dc_min = 16'hFFFF, dc_max = 0;
	reg  [7:0]  dc_irq = 0, dc_firq = 0, dc_irq_l = 0, dc_firq_l = 0, dc_irq_m = 0, dc_firq_m = 0, dc_frames = 0;
	reg         dc_fs_q = 1, dc_i_q = 0, dc_f_q = 0, dc_first = 1;
	reg  [95:0] dc_snap = 0;          // C00-C0B as of the last read of C00
	wire        dc_frame = dc_fs_q && !vdg_fs;
	always @(posedge pclk) begin
		dc_fs_q <= vdg_fs; dc_i_q <= pia0_irq; dc_f_q <= pia1_irq;
		if (dc_frame) begin
			dc_last <= dc_e; dc_irq_l <= dc_irq; dc_firq_l <= dc_firq; dc_frames <= dc_frames + 1'd1;
			if (!dc_first && !in_reset) begin
				if (dc_e < dc_min) dc_min <= dc_e;
				if (dc_e > dc_max) dc_max <= dc_e;
				if (dc_irq > dc_irq_m) dc_irq_m <= dc_irq;
				if (dc_firq > dc_firq_m) dc_firq_m <= dc_firq;
			end
			dc_first <= in_reset;      // a frame that began in reset isn't counted
			dc_e <= {15'd0, m_efall}; dc_irq <= {7'd0, pia0_irq && !dc_i_q}; dc_firq <= {7'd0, pia1_irq && !dc_f_q};
		end else begin
			if (m_efall && dc_e != 16'hFFFF) dc_e <= dc_e + 1'd1;
			if (pia0_irq && !dc_i_q && dc_irq != 8'hFF) dc_irq <= dc_irq + 1'd1;
			if (pia1_irq && !dc_f_q && dc_firq != 8'hFF) dc_firq <= dc_firq + 1'd1;
		end
		if (creg_req && creg_we && creg_addr == 16'h0C0F) begin
			dc_min <= 16'hFFFF; dc_max <= 0; dc_irq_m <= 0; dc_firq_m <= 0; dc_first <= 1;
		end
	end
	always @(posedge pclk) begin
		my_ack <= 0;
		if (creg_req && creg_addr == 16'h0B00) begin
			my_ack <= 1; my_rd <= {4'd0, vid_opt};
			if (creg_we) vid_opt <= creg_wdata[3:0];
		end
		if (creg_req && creg_addr[15:4] == 12'h0C0) begin
			my_ack <= 1;
			if (creg_addr[3:0] == 4'h0) begin
				my_rd <= dc_last[7:0];
				dc_snap <= {dc_frames, 5'd0, sam_reg[15], sam_reg[12:11], dc_firq_m, dc_irq_m, dc_firq_l, dc_irq_l,
				            dc_max, dc_min, dc_last};
			end else my_rd <= creg_addr[3:0] < 4'hC ? dc_snap[8 * creg_addr[3:0] +: 8] : 8'd0;
		end
	end

	// ---- SDRAM: tl_sdram's single-access port, driven by the SAM
	tl_sdram #(.CLK_HZ(57_600_000), .RD_WORDS(1), .RD_NEG(1), .SINGLE(1)) sdram (.clk(pclk), .rst(rst), .init_done(sd_ready),
		.wr_req(1'b0), .wr_addr(21'd0), .wr_data(32'd0), .wr_be(4'd0), .wr_ack(),
		.rd_req(1'b0), .rd_row(13'd0), .rd_ack(), .rd_valid(sd_rvalid), .rd_col(), .rd_data(sd_rdata), .rd_done(),
		.sa_req(sd_req), .sa_we(sd_we), .sa_ref(sd_ref), .sa_addr(sd_addr), .sa_wdata(sd_wdata), .sa_be(sd_be), .sa_err(),
		.sdram_clk(O_sdram_clk), .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
		.sdram_cas_n(O_sdram_cas_n), .sdram_we_n(O_sdram_wen_n), .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
		.sdram_dqm(O_sdram_dqm), .sdram_dq(IO_sdram_dq));

	// ---- the renderer (src/video/coco_vdg.v) and the 48-line ring (docs/VIDEO.md)
	wire       css = p1b_out[3]; wire ag = p1b_out[7]; wire [2:0] gm = p1b_out[6:4];
	wire [1:0] art = opt[7:4] == 0 ? 2'd1 : opt[7:4] == 1 ? 2'd2 : 2'd0;   // Artifacts=Red,Blue,Off (coco_vdg latches it per frame)
	wire       r_wr, ring_valid;
	wire [8:0] r_x; wire [7:0] r_y, r_d;
	coco_vdg vdg (.clk(pclk), .m_en(me), .tau(m_tau), .da0(vdg_da0), .line(vdg_line), .cyc(vdg_cyc),
		.vid_valid(v_got), .vid_q(v_byte), .ag(ag), .gm(gm), .css(css), .art(art), .blank(hold),
		.wr(r_wr), .wr_x(r_x), .wr_y(r_y), .wr_d(r_d), .ring_valid(ring_valid));
	reg [7:0] ring [0:15359];
	wire [5:0] r_slot = r_y % 8'd48;
	always @(posedge pclk) if (r_wr) ring[r_slot * 14'd320 + r_x] <= r_d;

	// ---- screen: 1502 x 640, scaler with two-row line buffers, four samples
	// starts at line 474: the ring phase, phase verified by sim/ringphase (docs/VIDEO.md, "Ring, phase and blanking")
	reg [10:0] hx = 0; reg [9:0] vy = 10'd474;
	reg        valid_f = 0;                                  // the ring is valid: latched with the options
	reg        pal_f = 0;                                    // Colors=Vivid,MAME: latched with them, so a frame never mixes palettes
	always @(posedge pclk) begin
		hx <= hx == H_TOT - 1 ? 11'd0 : hx + 1'd1;
		if (hx == H_TOT - 1) vy <= vy == V_TOT - 1 ? 10'd0 : vy + 1'd1;
		if (hx == 0 && vy == 600) begin vid_opt_f <= vid_opt; valid_f <= ring_valid; pal_f <= opt[15:12] == 4'd1; end   // latched at vertical blank
	end
	wire [13:0] sc_raddr; reg [7:0] sc_rq = 0;
	always @(posedge pclk) sc_rq <= ring[sc_raddr];
	wire [23:0] rgb; wire rgb_on;
	localparam integer coco_scaler_lat = 4;                 // coco_scaler's LAT (sim/dviout checks they agree)
	coco_scaler #(.H_TOT(H_TOT), .V_TOT(V_TOT)) scaler (.clk(pclk), .hx(hx), .vy(vy), .opt(vid_opt_f), .pal_sel(pal_f), .valid(valid_f),
		.ring_addr(sc_raddr), .ring_q(sc_rq), .rgb(rgb), .rgb_on(rgb_on));

	// ---- in-game menu window and DVI out, on one latency contract (coco_dviout)
	wire [10:0] osd_x; wire [9:0] osd_y; wire [15:0] osd_color; wire osd_nodim;
	tl_osd osd (.wclk(pclk), .wr(rom_wr & rom_addr[23]), .waddr(rom_addr[9:0]), .wdata(rom_data),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(osd_ack), .creg_rdata(osd_rd), .pclk(pclk), .x(osd_x), .y(osd_y), .color(osd_color), .nodim(osd_nodim));
	wire [23:0] pix_o; wire dvi_de, dvi_hs, dvi_vs;
	coco_dviout #(.SC_LAT(coco_scaler_lat)) dviout (.clk(pclk), .hx(hx), .vy(vy), .rgb(rgb), .rgb_on(rgb_on),
		.osd_x(osd_x), .osd_y(osd_y), .osd_color(osd_color), .osd_nodim(osd_nodim), .menu_on(menu_on),
		.pix(pix_o), .de(dvi_de), .hs(dvi_hs), .vs(dvi_vs));
	assign creg_ack = usb_ack | aud_ack | osd_ack | co_ack | my_ack | ld_ack;
	assign creg_rdata = usb_ack ? usb_rd : aud_ack ? aud_rd : osd_ack ? osd_rd : co_ack ? co_rd : ld_ack ? ld_rd : my_rd;
	gw_dvi_tx dvi (.pclk(pclk), .sclk(hclk5), .rst(rst), .de(dvi_de), .hs(dvi_hs), .vs(dvi_vs),
		.r(pix_o[23:16]), .g(pix_o[15:8]), .b(pix_o[7:0]),
		.tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n), .tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n));

	// ---- sound: the 6-bit DAC through the selector, and the 1-bit sound (coco_sound)
	wire frame_start; wire [15:0] snd;
	coco_sound sound (.clk(pclk), .dac(dac), .snden(snden), .sel(snd_sel), .sbs(sbs),
		.clk48(clk48), .frame_start(frame_start), .sample(snd));
	tl_audio_out aout (.clk48(clk48), .reset(rst48), .level(level), .mute(mute), .left(snd), .right(snd),
		.bclk(i2s_bclk), .lrclk(i2s_lrclk), .data(i2s_din), .frame_start(frame_start));
	assign pa_en = 1'b0;

	assign led = ~{sd_ready, in_reset, running, pause, hold, err_miss | cant};
endmodule
