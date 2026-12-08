`timescale 1ns / 1ps
// coco_kbd (docs/KEYBOARD.md) against its own expected table, read the way
// software reads it: PIA0 port B as outputs, one column low at a time, and
// port A read back.
//
// - Every key code 1-255, in both modes, with and without PC Shift: the
//   matrix must hold exactly the expected key and SHIFT (a code with no
//   entry: only SHIFT, from PC Shift).
// - Two keys at once: one that needs SHIFT on and one that needs it off.
// - Six keys at once.
// - The option is taken only while no key is down.
// - The menu: empty while open, and after it until every key is up.
// - The other direction: a row driven low on port A shows on port B.
// - Joystick fire buttons on PA0 and PA1.
// - Pins set as inputs don't drive.
// The expected table is written here from MAME's coco12.cpp input ports and
// docs/KEYBOARD.md, not from the RTL's table.
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;

reg  [63:0] kbd = 0;
reg         kbd_stb = 0, position = 0, menu_on = 0;
reg  [1:0]  fire = 0;
reg  [7:0]  pa_o = 8'hFF, pa_ddr = 8'h00, pb_o = 8'hFF, pb_ddr = 8'hFF;
wire [6:0]  pa_in;
wire [7:0]  pb_in;
wire [55:0] keys;
coco_kbd dut (.clk(clk), .kbd(kbd), .kbd_stb(kbd_stb), .position(position), .menu_on(menu_on), .fire(fire),
	.pa_o(pa_o), .pa_ddr(pa_ddr), .pb_o(pb_o), .pb_ddr(pb_ddr), .pa_in(pa_in), .pb_in(pb_in), .keys(keys));

integer errors = 0;
reg [8*160-1:0] msg;
task fail(input [8*160-1:0] m);
	begin errors = errors + 1; if (errors <= 20) $display("ERROR: %0s", m); end
endtask

// ---- expected: per mode (0 Symbol, 1 Position), PC Shift and code, the key
// n (or -1) and SHIFT (0, 1, or 2 = PC Shift)
integer ex_n  [0:1023];
integer ex_sh [0:1023];
function integer ix(input integer mode, input integer pcs, input integer code);
	ix = mode * 512 + pcs * 256 + code;
endfunction
integer m, s, c;
task e(input integer mode, input integer pcs, input integer code, input integer n, input integer sh);
	begin ex_n[ix(mode, pcs, code)] = n; ex_sh[ix(mode, pcs, code)] = sh; end
endtask
// both PC Shift states, SHIFT passed through
task e2(input integer mode, input integer code, input integer n);
	begin e(mode, 0, code, n, 2); e(mode, 1, code, n, 2); end
endtask
// both modes
task eb(input integer code, input integer n);
	begin e2(0, code, n); e2(1, code, n); end
endtask
localparam UP = 27, DOWN = 28, LEFT = 29, RIGHT = 30, SPACE = 31, ENTER = 48, CLEAR = 49, BREAK = 50;
localparam COLON = 42, SEMI = 43, COMMA = 44, MINUS = 45, DOT = 46, SLASH = 47, AT = 0;
function integer dg(input integer d);       // CoCo digit key
	dg = d < 8 ? 32 + d : 40 + d - 8;
endfunction
initial begin
	for (m = 0; m < 1024; m = m + 1) begin ex_n[m] = -1; ex_sh[m] = 2; end
	// letters: "@ABCDEFG" "HIJKLMNO" "PQRSTUVW" "XYZ"
	for (c = 0; c < 26; c = c + 1) eb(8'h04 + c, 1 + c);
	// digits: 1-9 at 0x1E-0x26, 0 at 0x27
	for (c = 1; c < 10; c = c + 1) begin e(0, 0, 8'h1D + c, dg(c), 2); e2(1, 8'h1D + c, dg(c)); end
	e(0, 0, 8'h27, dg(0), 2); e2(1, 8'h27, dg(0));
	// Symbol, shifted digits: ! @ # $ % ^ & * ( )
	e(0, 1, 8'h1E, dg(1), 1); e(0, 1, 8'h1F, AT, 0);   e(0, 1, 8'h20, dg(3), 1); e(0, 1, 8'h21, dg(4), 1);
	e(0, 1, 8'h22, dg(5), 1); e(0, 1, 8'h23, UP, 0);   e(0, 1, 8'h24, dg(6), 1); e(0, 1, 8'h25, COLON, 1);
	e(0, 1, 8'h26, dg(8), 1); e(0, 1, 8'h27, dg(9), 1);
	// both modes
	eb(8'h28, ENTER); eb(8'h58, ENTER); eb(8'h29, BREAK); eb(8'h2A, LEFT); eb(8'h2C, SPACE); eb(8'h4C, CLEAR);
	eb(8'h4F, RIGHT); eb(8'h50, LEFT); eb(8'h51, DOWN); eb(8'h52, UP);
	eb(8'h36, COMMA); eb(8'h37, DOT); eb(8'h38, SLASH);
	// Symbol punctuation
	e(0, 0, 8'h2D, MINUS, 0);                                   // -   (_ has none)
	e(0, 0, 8'h2E, MINUS, 1); e(0, 1, 8'h2E, SEMI, 1);          // =  +
	e(0, 0, 8'h33, SEMI, 0);  e(0, 1, 8'h33, COLON, 0);         // ;  :
	e(0, 0, 8'h34, dg(7), 1); e(0, 1, 8'h34, dg(2), 1);         // '  "
	e2(0, 8'h2B, RIGHT);                                        // Tab
	// Symbol keypad
	e(0, 0, 8'h54, SLASH, 0); e(0, 1, 8'h54, SLASH, 0);
	e(0, 0, 8'h55, COLON, 1); e(0, 1, 8'h55, COLON, 1);
	e(0, 0, 8'h56, MINUS, 0); e(0, 1, 8'h56, MINUS, 0);
	e(0, 0, 8'h57, SEMI, 1);  e(0, 1, 8'h57, SEMI, 1);
	for (c = 1; c < 10; c = c + 1) begin e(0, 0, 8'h58 + c, dg(c), 0); e(0, 1, 8'h58 + c, dg(c), 0); end
	e(0, 0, 8'h62, dg(0), 0); e(0, 1, 8'h62, dg(0), 0);
	e(0, 0, 8'h63, DOT, 0);   e(0, 1, 8'h63, DOT, 0);
	// Position: MAME's key codes
	e2(1, 8'h2F, AT); e2(1, 8'h2D, COLON); e2(1, 8'h33, SEMI); e2(1, 8'h2E, MINUS); e2(1, 8'h4D, BREAK);
end

// ---- driving reports and reading the matrix
task report(input [7:0] mods, input [47:0] codes);
	begin
		@(posedge clk); kbd <= {codes, 8'h00, mods}; kbd_stb <= 1;
		@(posedge clk); kbd_stb <= 0;
		repeat (12) @(posedge clk);
	end
endtask
reg [55:0] seen;
integer col, row;
task scan;                                  // as BASIC: one column low at a time, read port A
	begin
		seen = 0;
		for (col = 0; col < 8; col = col + 1) begin
			@(posedge clk); pb_o <= ~(8'd1 << col);
			repeat (3) @(posedge clk);
			for (row = 0; row < 7; row = row + 1) if (!pa_in[row]) seen[row * 8 + col] = 1;
		end
		@(posedge clk); pb_o <= 8'hFF;
	end
endtask

integer code, pcs, mode, n_keys = 0, n_none = 0, k;
reg [55:0] want;
initial begin
	pb_ddr = 8'hFF; pa_ddr = 8'h00;
	repeat (4) @(posedge clk);
	// ---- every code, both modes, both PC Shift states
	for (mode = 0; mode < 2; mode = mode + 1) begin
		position = mode;
		report(8'h00, 48'd0);
		for (pcs = 0; pcs < 2; pcs = pcs + 1)
			for (code = 1; code < 256; code = code + 1) begin
				report(pcs ? 8'h02 : 8'h00, {40'd0, code[7:0]});
				scan;
				want = 0;
				k = ex_n[ix(mode, pcs, code)];
				if (k >= 0) begin want[k] = 1; n_keys = n_keys + 1; end else n_none = n_none + 1;
				if (ex_sh[ix(mode, pcs, code)] == 1 || (ex_sh[ix(mode, pcs, code)] == 2 && pcs)) want[55] = 1;
				if (seen !== want) begin
					$sformat(msg, "%0s, Shift %0d, code %02h: matrix %014h, want %014h",
						mode ? "Position" : "Symbol", pcs, code, seen, want);
					fail(msg);
				end
				report(8'h00, 48'd0);
				scan;
				if (seen !== 0) begin $sformat(msg, "code %02h released: matrix %014h", code, seen); fail(msg); end
			end
	end
	// ---- Symbol: " (SHIFT on) and ; (SHIFT off) together: on wins
	position = 0; report(8'h00, 48'd0);
	report(8'h00, {32'd0, 8'h33, 8'h34}); scan;
	want = 0; want[dg(7)] = 1; want[SEMI] = 1; want[55] = 1;
	if (seen !== want) begin $sformat(msg, "' and ; together: %014h, want %014h", seen, want); fail(msg); end
	// right Shift counts as Shift
	report(8'h20, {40'd0, 8'h04}); scan;
	want = 0; want[1] = 1; want[55] = 1;
	if (seen !== want) begin $sformat(msg, "right Shift A: %014h", seen); fail(msg); end
	// six keys
	report(8'h00, {8'h1D, 8'h1C, 8'h1B, 8'h06, 8'h05, 8'h04}); scan;     // A B C X Y Z
	want = 0; want[1] = 1; want[2] = 1; want[3] = 1; want[24] = 1; want[25] = 1; want[26] = 1;
	if (seen !== want) begin $sformat(msg, "six keys: %014h, want %014h", seen, want); fail(msg); end
	// ---- the option is taken only while no key is down: hold - (0x2D) in Symbol
	report(8'h00, {40'd0, 8'h2D}); position = 1;
	report(8'h00, {32'd0, 8'h04, 8'h2D}); scan;                           // still Symbol: - and A
	want = 0; want[MINUS] = 1; want[1] = 1;
	if (seen !== want) begin $sformat(msg, "option changed with a key down: %014h", seen); fail(msg); end
	report(8'h00, 48'd0); report(8'h00, {40'd0, 8'h2D}); scan;            // now Position: :
	want = 0; want[COLON] = 1;
	if (seen !== want) begin $sformat(msg, "option not taken after release: %014h", seen); fail(msg); end
	position = 0; report(8'h00, 48'd0);
	// Shift alone is a key down: the option holds
	report(8'h02, 48'd0); position = 1;
	report(8'h02, {40'd0, 8'h2D}); scan;                                  // still Symbol: Shift+- is _ (none)
	want = 0; want[55] = 1;
	if (seen !== want) begin $sformat(msg, "option changed with Shift down: %014h, want %014h", seen, want); fail(msg); end
	report(8'h00, 48'd0); report(8'h00, {40'd0, 8'h2D}); scan;            // all up: now Position
	want = 0; want[COLON] = 1;
	if (seen !== want) begin $sformat(msg, "option not taken after Shift released: %014h", seen); fail(msg); end
	position = 0; report(8'h00, 48'd0);
	// ---- a key keeps the Shift it was pressed with (Symbol): Shift+= is +
	// (CoCo SHIFT+;); Shift let go first, = still down: still +, not a new =
	report(8'h02, 48'd0);
	report(8'h02, {40'd0, 8'h2E}); scan;
	want = 0; want[SEMI] = 1; want[55] = 1;
	if (seen !== want) begin $sformat(msg, "Shift+=: %014h, want %014h", seen, want); fail(msg); end
	report(8'h00, {40'd0, 8'h2E}); scan;                                   // Shift up first
	if (seen !== want) begin $sformat(msg, "= held after Shift up: %014h, want + still", seen); fail(msg); end
	report(8'h00, {32'd0, 8'h04, 8'h2E}); scan;                            // a new key now: A unshifted, + kept
	want[1] = 1;
	if (seen !== want) begin $sformat(msg, "A pressed with + held: %014h, want %014h", seen, want); fail(msg); end
	report(8'h00, 48'd0);
	report(8'h00, {40'd0, 8'h2E}); scan;                                   // a fresh = is = (SHIFT+-)
	want = 0; want[MINUS] = 1; want[55] = 1;
	if (seen !== want) begin $sformat(msg, "= alone: %014h, want %014h", seen, want); fail(msg); end
	// and the other way: = held, Shift pressed: stays =, not +
	report(8'h02, {40'd0, 8'h2E}); scan;
	if (seen !== want) begin $sformat(msg, "Shift added to a held =: %014h, want = still", seen); fail(msg); end
	report(8'h00, 48'd0);
	// ---- the menu
	report(8'h00, {40'd0, 8'h04});
	menu_on = 1; repeat (4) @(posedge clk); scan;
	if (seen !== 0) fail("menu open: keys seen");
	menu_on = 0; repeat (4) @(posedge clk); scan;
	if (seen !== 0) fail("after the menu, key still down: keys seen");
	report(8'h02, 48'd0); scan;                                           // Shift still down
	if (seen !== 0) fail("after the menu, Shift still down: keys seen");
	// the all-up report: nothing may show on any clock while it is built
	pb_o = 8'h00;                                                         // all columns low
	@(posedge clk); kbd <= 64'd0; kbd_stb <= 1;
	@(posedge clk); kbd_stb <= 0;
	for (k = 0; k < 20; k = k + 1) begin
		@(posedge clk); #1;
		if (keys !== 0 || pa_in !== 7'h7F) begin
			$sformat(msg, "release after the menu, clock %0d: keys %014h, port A %02h", k, keys, pa_in); fail(msg);
		end
	end
	pb_o = 8'hFF;
	report(8'h00, {40'd0, 8'h05}); scan;                                  // then B
	want = 0; want[2] = 1;
	if (seen !== want) begin $sformat(msg, "after the menu and release, B: %014h", seen); fail(msg); end
	// ---- the other direction: drive PA2 low, Q (row 2, column 1) pulls PB1 low
	report(8'h00, {40'd0, 8'h14});
	pb_ddr = 8'h00; pa_ddr = 8'h7F; pa_o = 8'hFB; repeat (3) @(posedge clk);
	if (pb_in !== 8'hFD) begin $sformat(msg, "PA2 low with Q: port B %02h, want fd", pb_in); fail(msg); end
	pa_o = 8'hFE; repeat (3) @(posedge clk);
	if (pb_in !== 8'hFF) begin $sformat(msg, "PA0 low with Q: port B %02h, want ff", pb_in); fail(msg); end
	// PA2 as an input: not driving
	pa_ddr = 8'h7B; pa_o = 8'h00; repeat (3) @(posedge clk);
	if (pb_in !== 8'hFF) begin $sformat(msg, "PA2 an input: port B %02h, want ff", pb_in); fail(msg); end
	// ---- fire buttons: right on PA0, left on PA1; through a key to port B
	pa_ddr = 8'h00; pb_ddr = 8'hFF; pb_o = 8'hFF;
	report(8'h00, {40'd0, 8'h04});                                         // A: row 0, column 1
	fire = 2'b01; repeat (3) @(posedge clk);
	if (pa_in !== 7'h7E) begin $sformat(msg, "right fire: port A %02h, want 7e", pa_in); fail(msg); end
	if (pb_in !== 8'hFD) begin $sformat(msg, "right fire with A: port B %02h, want fd", pb_in); fail(msg); end
	fire = 2'b10; repeat (3) @(posedge clk);
	if (pa_in !== 7'h7D) begin $sformat(msg, "left fire: port A %02h, want 7d", pa_in); fail(msg); end
	if (pb_in !== 8'hFF) begin $sformat(msg, "left fire with A: port B %02h, want ff", pb_in); fail(msg); end
	fire = 2'b00;
	// ---- port B as inputs: columns don't drive
	pb_ddr = 8'h00; pb_o = 8'h00; repeat (3) @(posedge clk);
	if (pa_in !== 7'h7F) begin $sformat(msg, "port B inputs: port A %02h, want 7f", pa_in); fail(msg); end
	// all columns low (BASIC's "any key?")
	pb_ddr = 8'hFF; pb_o = 8'h00; repeat (3) @(posedge clk);
	if (pa_in !== 7'h7E) begin $sformat(msg, "all columns low with A: port A %02h, want 7e", pa_in); fail(msg); end

	$display("%0d code/mode/Shift cases with a key, %0d with none", n_keys, n_none);
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
