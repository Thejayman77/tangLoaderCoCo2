// coco_load: the core's side of a launch (docs/LOADING.md, "What the core
// does"). Our own code.
//
// - Registers (the platform's core register bus, clk domain):
//     0xB04-0xB07  media length, little-endian; written only while hold is
//                  high; the write of 0xB07 marks it written. 0 = no
//                  cartridge.
//     0xB20-0xB3F  the failure message, while status bit 1 is set.
//     0xF00-0xFBF  the system-ROM descriptor (SR1), read-only.
// - The stream (rom_wr / rom_addr / rom_data):
//     0x200000-0x201FFF  Color BASIC   ($A000), loaded when 0x201FFF arrives
//     0x210000-0x211FFF  Extended BASIC ($8000), loaded when 0x211FFF arrives
//     0x000000 + n       the cartridge, for n below the media length
//   Other addresses are ignored here (bit 23 is the in-game menu's text).
// - Hold rising: the length, its written flag, the loaded flags and the
//   status are cleared, and clr_start pulses (the RAM clear; coco_cpu_sam
//   keeps the CPU in reset until it ends).
// - Hold falling: the status is decided once, first matching row:
//     a system ROM not loaded       bit 1, "System ROMs not loaded"
//     no media length written       bit 1, "No file length given"
//     length over 16,384            bit 1, "Cartridge over 16 KB"
//     otherwise                     bit 0 (running)
//   The machine runs either way (BASIC needs its ROMs, so it won't get far);
//   the platform shows the message and offers the menu.
// - Reads, for the CPU's data input (rom_q, one clock after bus_addr):
//     S = 1  $8000-$9FFF Extended BASIC
//     S = 2  $A000-$BFFF Color BASIC; $FFE0-$FFFF the vectors, from
//            Color BASIC's last 32 bytes ($BFE0-$BFFF)
//     S = 3  $C000-$FEFF the cartridge: offset o reads the image at o mod P,
//            where P is the smallest of 2, 4, 8 and 16 KB that holds the
//            length, or $FF when o mod P is at or past the length (an empty
//            EPROM location; never read from the BSRAM, so its old contents
//            don't matter). No cartridge: $FF everywhere.
// - cart: a cartridge is present (length not 0), for the CART line.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module coco_load (
	input             clk,
	input             hold,           // CORE_CTRL bit 0
	// core registers
	input             creg_req,
	input             creg_we,
	input      [15:0] creg_addr,
	input      [7:0]  creg_wdata,
	output reg        creg_ack = 0,
	output reg [7:0]  creg_rdata = 0,
	// the stream
	input             rom_wr,
	input      [23:0] rom_addr,
	input      [7:0]  rom_data,
	// launch state
	output reg        clr_start = 0,  // one clock at hold's rise: clear the RAM
	output     [1:0]  status,         // [0] running, [1] can't run (message at 0xB20)
	output            cart,           // a cartridge is present
	// the CPU's reads
	input      [15:0] bus_addr,
	input      [2:0]  bus_sel,
	output     [7:0]  rom_q
);
	localparam SR_N = 87;
	localparam [8*SR_N-1:0] SR_TEXT = "SR1\nROMS/COCO2/SYSTEM/BAS13.ROM=8192@200000\nROMS/COCO2/SYSTEM/EXTBAS11.ROM=8192@210000\n";
	localparam M0_N = 22, M1_N = 20, M2_N = 20;
	localparam [8*M0_N-1:0] M0 = "System ROMs not loaded";
	localparam [8*M1_N-1:0] M1 = "No file length given";
	localparam [8*M2_N-1:0] M2 = "Cartridge over 16 KB";

	reg  [31:0] media_len = 0;
	reg         len_written = 0;
	reg  [1:0]  rom_loaded = 0;       // [0] Color BASIC [1] Extended BASIC
	reg         cant = 0, running = 0;
	reg  [1:0]  msg = 0;
	reg         hold_q = 0;
	assign status = {cant, running};
	assign cart   = media_len != 0;

	function [7:0] msg_byte(input [1:0] m, input [4:0] i);
		case (m)
			2'd0:    msg_byte = i < M0_N ? M0[8 * (M0_N - 1 - i) +: 8] : 8'd0;
			2'd1:    msg_byte = i < M1_N ? M1[8 * (M1_N - 1 - i) +: 8] : 8'd0;
			default: msg_byte = i < M2_N ? M2[8 * (M2_N - 1 - i) +: 8] : 8'd0;
		endcase
	endfunction

	wire [15:0] a  = creg_addr;
	wire [15:0] sa = a - 16'h0F00;
	wire        rom_ok = rom_loaded == 2'b11;
	always @(posedge clk) begin
		creg_ack  <= 0;
		clr_start <= 0;
		hold_q    <= hold;
		if (creg_req && (a[15:2] == 14'h02C1 || a[15:5] == 11'h059 || (a >= 16'h0F00 && a < 16'h0FC0))) begin
			creg_ack <= 1; creg_rdata <= 0;
			if (a[15:2] == 14'h02C1) begin
				creg_rdata <= media_len[8 * a[1:0] +: 8];
				if (creg_we && hold) begin
					media_len[8 * a[1:0] +: 8] <= creg_wdata;
					if (a[1:0] == 2'd3) len_written <= 1;
				end
			end
			else if (a[15:5] == 11'h059) creg_rdata <= cant ? msg_byte(msg, a[4:0]) : 8'd0;
			else creg_rdata <= sa < SR_N ? SR_TEXT[8 * (SR_N - 1 - sa) +: 8] : 8'd0;
		end
		if (rom_wr && rom_addr == 24'h201FFF) rom_loaded[0] <= 1;
		if (rom_wr && rom_addr == 24'h211FFF) rom_loaded[1] <= 1;
		if (hold && !hold_q) begin
			media_len <= 0; len_written <= 0; rom_loaded <= 0; cant <= 0; running <= 0;
			clr_start <= 1;
		end
		if (!hold && hold_q) begin
			cant    <= !rom_ok || !len_written || media_len > 32'd16384;
			running <=  rom_ok &&  len_written && media_len <= 32'd16384;
			msg     <= !rom_ok ? 2'd0 : !len_written ? 2'd1 : 2'd2;
		end
	end

	// ---- ROM (16 KB: Extended BASIC, then Color BASIC) and cartridge (16 KB), BSRAM
	reg [7:0] rom  [0:16383];
	reg [7:0] cimg [0:16383];
	always @(posedge clk) begin
		if (rom_wr && rom_addr[23:13] == 11'h100) rom[{1'b1, rom_addr[12:0]}] <= rom_data;   // 0x200000: Color BASIC
		if (rom_wr && rom_addr[23:13] == 11'h108) rom[{1'b0, rom_addr[12:0]}] <= rom_data;   // 0x210000: Extended BASIC
		if (rom_wr && rom_addr[23:14] == 0 && {8'd0, rom_addr} < media_len) cimg[rom_addr[13:0]] <= rom_data;
	end
	reg  [7:0]  rom_b = 0, cart_b = 0;
	reg         cart_pad = 0;
	// $FFE0-$FFFF's low 14 bits are $3FE0-$3FFF: Color BASIC's last 32 bytes,
	// as the SAM's S = 2 and A0-A12 give on the real machine
	wire [13:0] rom_ra = bus_addr[13:0];
	wire [13:0] cmask  = media_len <= 2048 ? 14'h07FF : media_len <= 4096 ? 14'h0FFF :
	                     media_len <= 8192 ? 14'h1FFF : 14'h3FFF;
	wire [13:0] coff   = bus_addr[13:0] & cmask;
	always @(posedge clk) begin
		rom_b    <= rom[rom_ra];
		cart_b   <= cimg[coff];
		cart_pad <= {18'd0, coff} >= media_len;
	end
	assign rom_q = bus_sel == 3'd3 ? (cart_pad ? 8'hFF : cart_b) : rom_b;
endmodule
