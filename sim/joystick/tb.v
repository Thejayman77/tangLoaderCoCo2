`timescale 1ns / 1ps
// coco_joy (docs/SOUND_JOYSTICK.md), read as BASIC's JOYSTK reads it: for
// each selector setting, try DAC values and take the largest one at which
// PA7 reads 1 (the stick is at or above it).
// - Every direction combination for both players, each axis: 0, 32, 63,
//   opposite directions cancelling to 32.
// - Each player only moves its own stick; fire on A or B, right on bit 0,
//   left on bit 1.
// - The menu: both centered and no fire while open; after it, each player
//   held until its own pad is all up, independently.
// - Analog sticks (jaxis): every value of each axis through JOYSTK, both
//   players (v >> 2); the dpad overriding one axis and not the other, both
//   directions giving 32; a sweep continuous while the same stick also sets
//   the direction bits (as a saved map or the automatic fallback does); no
//   valid stick: the snap from the direction bits; losing validity: 32 with
//   no direction held, the snap with one; the menu release inside and just
//   outside the 128 +/- 24 band, each player on their own.
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;
reg  [15:0] jpad1 = 0, jpad2 = 0;
localparam [37:0] NOSTICK = {6'd0, 32'h80808080};
reg  [37:0] jaxis1 = NOSTICK, jaxis2 = NOSTICK;
reg         menu_on = 0;
reg  [1:0]  sel = 0;
reg  [5:0]  dac = 0;
wire        pa7;
wire [1:0]  fire;
coco_joy dut (.clk(clk), .jpad1(jpad1), .jpad2(jpad2), .jaxis1(jaxis1), .jaxis2(jaxis2), .menu_on(menu_on), .sel(sel), .dac(dac), .pa7(pa7), .fire(fire));

integer errors = 0;
reg [8*160-1:0] msg;
task fail(input [8*160-1:0] m);
	begin errors = errors + 1; if (errors <= 20) $display("ERROR: %0s", m); end
endtask

// JOYSTK: the largest DAC value with PA7 = 1 (every value tried, so a
// comparator that isn't monotonic shows too)
integer d, val, n_reads = 0;
reg mono;
task joystk(input [1:0] s);
	begin
		val = -1; mono = 1;
		@(posedge clk); sel <= s;
		for (d = 0; d < 64; d = d + 1) begin
			@(posedge clk); dac <= d;
			repeat (2) @(posedge clk); #1;
			n_reads = n_reads + 1;
			if (pa7) begin if (val != d - 1) mono = 0; val = d; end
		end
		if (!mono) begin $sformat(msg, "select %0d: PA7 not 1 for exactly 0..value", s); fail(msg); end
	end
endtask
function integer ax(input lo, input hi);
	ax = (lo && !hi) ? 0 : (hi && !lo) ? 63 : 32;
endfunction
task check_sticks(input [15:0] w1, input [15:0] w2);   // expected from these pad words
	integer s, want;
	begin
		for (s = 0; s < 4; s = s + 1) begin
			joystk(s);
			case (s)
				0: want = ax(w1[2], w1[3]);
				1: want = ax(w1[0], w1[1]);
				2: want = ax(w2[2], w2[3]);
				default: want = ax(w2[0], w2[1]);
			endcase
			if (val != want) begin
				$sformat(msg, "pads %04h %04h, select %0d: JOYSTK %0d, want %0d", w1, w2, s, val, want); fail(msg);
			end
		end
		if (fire !== {w2[4] | w2[5], w1[4] | w1[5]}) begin
			$sformat(msg, "pads %04h %04h: fire %b", w1, w2, fire); fail(msg);
		end
	end
endtask

integer a, b;
initial begin
	repeat (4) @(posedge clk);
	// every combination of the four directions on player 1, player 2 still; then the other way
	for (a = 0; a < 16; a = a + 1) begin
		jpad1 = a; jpad2 = 0; check_sticks(jpad1, jpad2);
		jpad1 = 0; jpad2 = a; check_sticks(jpad1, jpad2);
	end
	// both at once, with buttons
	for (a = 0; a < 4; a = a + 1) begin
		jpad1 = 16'h0001 << a; jpad2 = 16'h0008 >> a;
		jpad1[4] = a[0]; jpad2[5] = a[1]; jpad1[11] = 1'b1;   // start too (ignored)
		check_sticks(jpad1, jpad2);
	end
	// the menu
	jpad1 = 16'h0019; jpad2 = 16'h0026;                        // up+right+A, down+left+B
	menu_on = 1; repeat (3) @(posedge clk);
	check_sticks(0, 0);
	menu_on = 0; repeat (3) @(posedge clk);
	check_sticks(0, 0);                                        // both still held
	jpad2 = 0; repeat (3) @(posedge clk);                      // player 2 lets go
	jpad2 = 16'h0004; repeat (3) @(posedge clk);               // and pushes left
	check_sticks(0, 16'h0004);                                 // player 1 still held, player 2 free
	jpad1 = 16'h0800; repeat (3) @(posedge clk);               // player 1 still has a button down
	check_sticks(0, 16'h0004);
	jpad1 = 0; repeat (3) @(posedge clk); jpad1 = 16'h0002; repeat (3) @(posedge clk);
	check_sticks(16'h0002, 16'h0004);

	// ---- analog sticks
	jpad1 = 0; jpad2 = 0; menu_on = 0; repeat (3) @(posedge clk);
	for (a = 0; a < 256; a = a + 1) begin                      // every value: player 1 X and Y, player 2 X and Y
		jaxis1 = {4'd0, 2'b10, a[7:0], 8'd255 - a[7:0], 16'h8080};
		jaxis2 = {4'd0, 2'b10, 8'd255 - a[7:0], a[7:0], 16'h8080};
		repeat (2) @(posedge clk);
		joystk(0); if (val != a / 4) begin $sformat(msg, "analog: right X %0d gives %0d", a, val); fail(msg); end
		joystk(1); if (val != (255 - a) / 4) begin $sformat(msg, "analog: right Y %0d gives %0d", 255 - a, val); fail(msg); end
		joystk(2); if (val != (255 - a) / 4) begin $sformat(msg, "analog: left X %0d gives %0d", 255 - a, val); fail(msg); end
		joystk(3); if (val != a / 4) begin $sformat(msg, "analog: left Y %0d gives %0d", a, val); fail(msg); end
	end
	// the dpad overrides one axis: X held left (dpad [2]), Y follows the stick
	jaxis1 = {4'b0100, 2'b10, 8'd200, 8'd100, 16'h8080}; repeat (2) @(posedge clk);
	joystk(0); if (val != 0) begin $sformat(msg, "dpad left over the stick: X %0d", val); fail(msg); end
	joystk(1); if (val != 25) begin $sformat(msg, "dpad left: Y %0d, want the stick's 25", val); fail(msg); end
	jaxis1[37:34] = 4'b0010; repeat (2) @(posedge clk);          // down
	joystk(1); if (val != 63) begin $sformat(msg, "dpad down: Y %0d", val); fail(msg); end
	joystk(0); if (val != 50) begin $sformat(msg, "dpad down: X %0d, want the stick's 50", val); fail(msg); end
	jaxis1[37:34] = 4'b1100; repeat (2) @(posedge clk);          // left and right
	joystk(0); if (val != 32) begin $sformat(msg, "dpad left+right: X %0d", val); fail(msg); end
	// the same stick also setting the direction bits (threshold at 64 / 192): no snap
	jaxis1[37:34] = 0;
	for (a = 0; a < 256; a = a + 4) begin
		jaxis1[31:24] = a; jpad1 = {12'd0, a > 192, a < 64, 2'b00}; repeat (2) @(posedge clk);
		joystk(0); if (val != a / 4) begin $sformat(msg, "stick past its digital threshold: %0d gives %0d", a, val); fail(msg); end
	end
	// no valid stick: the snap from the direction bits; losing validity
	jpad1 = 16'h0004; jaxis1 = {4'd0, 2'b10, 8'd250, 8'd128, 16'h8080}; repeat (2) @(posedge clk);
	joystk(0); if (val != 62) begin $sformat(msg, "valid stick at 250: %0d", val); fail(msg); end
	jaxis1 = NOSTICK; repeat (2) @(posedge clk);
	joystk(0); if (val != 0) begin $sformat(msg, "stick lost, left held: %0d, want the snap 0", val); fail(msg); end
	jpad1 = 0; repeat (2) @(posedge clk);
	joystk(0); if (val != 32) begin $sformat(msg, "stick lost, nothing held: %0d", val); fail(msg); end
	// the menu: the stick holds the release until it is in the band; each player on their own
	jaxis1 = {4'd0, 2'b10, 8'd128 + 8'd25, 8'd128, 16'h8080};   // just outside
	jaxis2 = {4'd0, 2'b10, 8'd128 - 8'd24, 8'd128 + 8'd24, 16'h8080};   // just inside
	menu_on = 1; repeat (3) @(posedge clk); menu_on = 0; repeat (3) @(posedge clk);
	joystk(0); if (val != 32) begin $sformat(msg, "menu: stick 25 off centre released player 1 (X %0d)", val); fail(msg); end
	joystk(2); if (val != 26) begin $sformat(msg, "menu: stick 24 off centre held player 2 (X %0d)", val); fail(msg); end
	jaxis1[31:24] = 8'd128 - 8'd24; repeat (3) @(posedge clk);
	jaxis1[31:24] = 8'd10; repeat (3) @(posedge clk);
	joystk(0); if (val != 2) begin $sformat(msg, "menu: player 1 after the band (X %0d)", val); fail(msg); end
	// a button still down holds even with the stick centred
	jaxis1 = {4'd0, 2'b10, 32'h80808080}; jpad1 = 16'h0010;
	menu_on = 1; repeat (3) @(posedge clk); menu_on = 0; repeat (3) @(posedge clk);
	jaxis1[31:24] = 8'd0; repeat (3) @(posedge clk);
	joystk(0); if (val != 32) begin $sformat(msg, "menu: button down, released anyway (X %0d)", val); fail(msg); end
	if (fire[0]) fail("menu: fire while held");
	jpad1 = 0; jaxis1[31:24] = 8'd128; repeat (3) @(posedge clk); jaxis1[31:24] = 8'd0; repeat (3) @(posedge clk);
	joystk(0); if (val != 0) begin $sformat(msg, "menu: released after button up (X %0d)", val); fail(msg); end

	$display("%0d comparator reads", n_reads);
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
