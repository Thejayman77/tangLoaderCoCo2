`timescale 1ns / 1ps
// coco_load (docs/LOADING.md, "What the core does"), driven the way the S3
// launches: hold, system ROMs, media length, cartridge (with padding after
// it), release.
// - Cartridge reads over every offset of $C000-$FEFF for lengths 16384,
//   12288, 8192, 4096, 3072, 2048 and 1 (longest first, so the BSRAM still holds
//   the older, longer image past each new length), and with no cartridge,
//   against a model: o mod P inside the length, $FF past it.
// - Both BASIC ROMs and the vectors ($FFE0-$FFFF from $BFE0-$BFFF).
// - The release decision and its messages, each alone and with their
//   priority; a length written outside hold is ignored; hold clears the
//   status; clr_start pulses once per hold rise.
// - The 0xF00 descriptor.
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;
reg         hold = 0, creg_req = 0, creg_we = 0, rom_wr = 0;
reg  [15:0] creg_addr = 0, bus_addr = 0;
reg  [7:0]  creg_wdata = 0, rom_data = 0;
reg  [23:0] rom_addr = 0;
reg  [2:0]  bus_sel = 0;
wire        creg_ack, clr_start, cart;
wire [7:0]  creg_rdata, rom_q;
wire [1:0]  status;
coco_load dut (.clk(clk), .hold(hold), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr),
	.creg_wdata(creg_wdata), .creg_ack(creg_ack), .creg_rdata(creg_rdata),
	.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data),
	.clr_start(clr_start), .status(status), .cart(cart),
	.bus_addr(bus_addr), .bus_sel(bus_sel), .rom_q(rom_q));

integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin errors = errors + 1; if (errors <= 25) $display("ERROR: %0s", m); end
endtask

integer n_clr = 0, n_launch = 0;
always @(posedge clk) if (clr_start) n_clr = n_clr + 1;

// ---- the bus
reg [7:0] rd;
task creg(input we, input [15:0] addr, input [7:0] d);
	begin
		@(posedge clk); creg_req <= 1; creg_we <= we; creg_addr <= addr; creg_wdata <= d;
		@(posedge clk); creg_req <= 0; creg_we <= 0; #1;
		if (!creg_ack) fail("no ack"); rd = creg_rdata;
		@(posedge clk);
	end
endtask
task stream(input [23:0] addr, input [7:0] d);
	begin @(posedge clk); rom_wr <= 1; rom_addr <= addr; rom_data <= d; @(posedge clk); rom_wr <= 0; end
endtask
task set_len(input [31:0] n);
	begin creg(1, 16'h0B04, n[7:0]); creg(1, 16'h0B05, n[15:8]); creg(1, 16'h0B06, n[23:16]); creg(1, 16'h0B07, n[31:24]); end
endtask

// ---- contents: system ROM byte i of ROM r, cartridge byte i of launch k
function [7:0] romb(input integer r, input integer i); romb = (i * 7 + r * 91 + (i >> 8)) & 255; endfunction
function [7:0] cartb(input integer k, input integer i); cartb = (i * 13 + k * 37 + (i >> 9) + 1) & 255; endfunction

// one launch; flags say which parts the "S3" does
task launch(input integer k, input do_bas, input do_ext, input last_ext, input do_len, input [31:0] len, input integer padto);
	integer i, n0;
	begin
		n0 = n_clr; n_launch = n_launch + 1;
		@(posedge clk); hold <= 1; repeat (3) @(posedge clk);
		if (n_clr != n0 + 1) fail("clr_start not once at hold's rise");
		if (status != 2'b00) fail("status not cleared at hold");
		creg(0, 16'h0B20, 0); if (rd != 0) fail("message shows during hold");
		if (do_bas) for (i = 0; i < 8192; i = i + 1) stream(24'h200000 + i, romb(0, i));
		if (do_ext) for (i = 0; i < (last_ext ? 8192 : 8191); i = i + 1) stream(24'h210000 + i, romb(1, i));
		if (do_len) set_len(len);
		for (i = 0; i < padto; i = i + 1) stream(i, i < len ? cartb(k, i) : 8'hA5);   // padding past the length
		@(posedge clk); hold <= 0; repeat (3) @(posedge clk);
	end
endtask

task expect_msg(input [1:0] st, input [8*32-1:0] text, input integer n);
	integer i;
	reg [8*32-1:0] got;
	begin
		if (status !== st) begin $sformat(msg, "status %b, want %b (%0s)", status, st, text); fail(msg); end
		got = 0;
		for (i = 0; i < 32; i = i + 1) begin creg(0, 16'h0B20 + i, 0); got = {got[8*31-1:0], rd}; end
		if (got !== (text << (8 * (32 - n)))) begin $sformat(msg, "message '%0s', want '%0s'", got, text); fail(msg); end
	end
endtask

// reads through the CPU's port
task bus_rd(input [15:0] addr, input [2:0] s);
	begin @(posedge clk); bus_addr <= addr; bus_sel <= s; @(posedge clk); @(posedge clk); #1; rd = rom_q; end
endtask
integer n_bad;
task check_cart(input integer k, input integer len);
	integer o, p, want;
	begin
		p = len <= 2048 ? 2048 : len <= 4096 ? 4096 : len <= 8192 ? 8192 : 16384;
		n_bad = 0;
		for (o = 0; o < 16128; o = o + 1) begin                      // $C000-$FEFF
			bus_rd(16'hC000 + o, 3);
			want = len == 0 ? 255 : (o % p) < len ? cartb(k, o % p) : 255;
			if (rd != want) begin
				n_bad = n_bad + 1;
				if (n_bad <= 3) begin $sformat(msg, "length %0d: $%h reads %h, want %h", len, 16'hC000 + o, rd, want[7:0]); fail(msg); end
			end
		end
		if (cart !== (len != 0)) fail("cart flag");
		$display("cartridge length %0d: 16128 offsets checked, %0d wrong", len, n_bad);
	end
endtask
task check_roms;
	integer i;
	begin
		n_bad = 0;
		for (i = 0; i < 8192; i = i + 1) begin
			bus_rd(16'h8000 + i, 1); if (rd != romb(1, i)) n_bad = n_bad + 1;
			bus_rd(16'hA000 + i, 2); if (rd != romb(0, i)) n_bad = n_bad + 1;
		end
		for (i = 0; i < 32; i = i + 1) begin bus_rd(16'hFFE0 + i, 2); if (rd != romb(0, 8160 + i)) n_bad = n_bad + 1; end
		if (n_bad) begin $sformat(msg, "system ROM reads: %0d wrong", n_bad); fail(msg); end
	end
endtask

localparam [8*87-1:0] SR = "SR1\nROMS/COCO2/SYSTEM/BAS13.ROM=8192@200000\nROMS/COCO2/SYSTEM/EXTBAS11.ROM=8192@210000\n";
integer i, k;
reg [31:0] lens [0:6];
initial begin
	lens[0] = 16384; lens[1] = 12288; lens[2] = 8192; lens[3] = 4096; lens[4] = 3072; lens[5] = 2048; lens[6] = 1;
	repeat (4) @(posedge clk);
	// the descriptor
	n_bad = 0;
	for (i = 0; i < 192; i = i + 1) begin creg(0, 16'h0F00 + i, 0); if (rd != (i < 87 ? SR[8 * (86 - i) +: 8] : 8'd0)) n_bad = n_bad + 1; end
	if (n_bad) fail("descriptor text");

	// good launches, longest cartridge first, then BASIC alone
	for (k = 0; k < 7; k = k + 1) begin
		launch(k, 1, 1, 1, 1, lens[k], 16384 + 64);
		expect_msg(2'b01, "", 0);
		check_cart(k, lens[k]);
	end
	launch(9, 1, 1, 1, 1, 0, 0);
	expect_msg(2'b01, "", 0);
	check_cart(9, 0);
	check_roms;
	// a length written outside hold changes nothing
	set_len(32'd4096); creg(0, 16'h0B05, 0); if (rd != 0) fail("length written outside hold");
	if (cart) fail("cart after a write outside hold");

	// failures, alone
	launch(7, 1, 0, 1, 1, 0, 0);       expect_msg(2'b10, "System ROMs not loaded", 22);   // Extended missing
	launch(7, 1, 1, 0, 1, 0, 0);       expect_msg(2'b10, "System ROMs not loaded", 22);   // Extended short one byte
	launch(7, 0, 1, 1, 1, 0, 0);       expect_msg(2'b10, "System ROMs not loaded", 22);   // Color BASIC missing
	launch(7, 1, 1, 1, 0, 0, 0);       expect_msg(2'b10, "No file length given", 20);
	launch(7, 1, 1, 1, 1, 16385, 0);   expect_msg(2'b10, "Cartridge over 16 KB", 20);
	launch(7, 1, 1, 1, 1, 32'h0100_0000, 0); expect_msg(2'b10, "Cartridge over 16 KB", 20);   // only the top byte set
	// priority
	launch(7, 0, 0, 1, 0, 0, 0);       expect_msg(2'b10, "System ROMs not loaded", 22);
	launch(7, 0, 1, 1, 1, 20000, 0);   expect_msg(2'b10, "System ROMs not loaded", 22);
	// and a good launch after a failed one
	launch(8, 1, 1, 1, 1, 8192, 8192); expect_msg(2'b01, "", 0); check_cart(8, 8192);

	$display("%0d launches, %0d clears", n_launch, n_clr);
	if (n_clr != n_launch) fail("clears");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
