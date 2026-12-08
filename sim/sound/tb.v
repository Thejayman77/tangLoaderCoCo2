`timescale 1ns / 1ps
// coco_sound (docs/SOUND_JOYSTICK.md) with both clocks and tl_audio_out's
// sample request (frame_start every 1024 clk48 clocks, 46.875 kHz).
// - The mix: steady settings give the expected sample before the DC blocker
//   (held): the DAC only with sound enabled and selector 0; selectors 1-3
//   silent; the 1-bit sound always, at the same weight.
// - The box filter: the 1-bit sound toggled every pixel clock averages to
//   half.
// - The hand-over: held never changes between the toggle back to clk48 and
//   clk48's copy.
// - The DC blocker: every output sample against a real-valued model of the
//   same filter, fed the same input; a full step up and down stays in range
//   and decays.
module tb;

reg clk = 0, clk48 = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz
always #10.4167 clk48 = ~clk48;         // 48 MHz
reg [9:0] fc = 0;
reg frame_start = 0;
always @(posedge clk48) begin fc <= fc + 10'd1; frame_start <= fc == 10'd1023; end

reg  [5:0] dac = 0;
reg        snden = 0, sbs = 0;
reg  [1:0] sel = 0;
wire [15:0] sample;
coco_sound dut (.clk(clk), .dac(dac), .snden(snden), .sel(sel), .sbs(sbs),
	.clk48(clk48), .frame_start(frame_start), .sample(sample));

integer errors = 0;
reg [8*160-1:0] msg;
task fail(input [8*160-1:0] m);
	begin errors = errors + 1; if (errors <= 20) $display("ERROR at %0t: %0s", $time, m); end
endtask

// ---- the hand-over: held as it was when the toggle went back
reg [15:0] held_at_ack = 0;
reg        p_ack = 0;
always @(posedge clk) begin
	p_ack <= dut.ack_t;
	if (dut.ack_t != p_ack) held_at_ack <= dut.held;
end
// ---- each copy in clk48: the hand-over, the DC model, the steady check
integer n_samp = 0, phase_samp = 0, want_v = -1, n_steady = 0, toggling = 0;
real m_r = 0.0, y_r, x_r, err, max_err = 0.0;
integer lo, hi, hv, ymin = 0, ymax = 0;
always @(posedge clk48) if (dut.ack_s[2] != dut.ack_s[1]) begin
	if (dut.held !== held_at_ack) begin $sformat(msg, "held %0d changed after the toggle (%0d)", dut.held, held_at_ack); fail(msg); end
	x_r = dut.held;
	y_r = x_r - m_r;
	m_r = m_r + (x_r - m_r) / 2048.0;
	#1;
	err = $itor($signed(sample)) - y_r; if (err < 0) err = -err;
	if (err > max_err) max_err = err;
	if (err > 2.0) begin $sformat(msg, "sample %0d, DC model %0.1f", $signed(sample), y_r); fail(msg); end
	if ($signed(sample) < ymin) ymin = $signed(sample);
	if ($signed(sample) > ymax) ymax = $signed(sample);
	n_samp = n_samp + 1; phase_samp = phase_samp + 1;
	// a steady mix v: held between v x 1226 x 25 / 128 and v x 1232 x 25 / 128
	if (want_v >= 0 && phase_samp > 3) begin
		lo = (want_v * 1226 * 25) / 128 - 1; hi = (want_v * 1232 * 25 + 127) / 128 + 1;
		if (toggling) begin lo = lo / 2 - 40; hi = hi / 2 + 40; end
		hv = dut.held;
		if (hv < lo || hv > hi) begin
			$sformat(msg, "steady mix %0d%0s: held %0d, want %0d-%0d", want_v, toggling ? " (toggling)" : "", dut.held, lo, hi); fail(msg);
		end
		n_steady = n_steady + 1;
	end
end
always @(posedge clk) if (toggling) sbs <= ~sbs;

task phase(input integer v, input integer samples);
	begin
		@(posedge clk48); phase_samp = 0; want_v = v;
		wait (phase_samp == samples);
	end
endtask
task set(input [5:0] d, input en, input [1:0] s, input b);
	begin @(posedge clk); dac <= d; snden <= en; sel <= s; sbs <= b; end
endtask

integer i, r, seed = 1;
initial begin
	set(0, 0, 0, 0);                 phase(0, 20);
	set(40, 1, 0, 0);                phase(40, 20);      // the DAC
	set(40, 0, 0, 0);                phase(0, 20);       // sound off
	set(40, 1, 1, 0);                phase(0, 20);       // cassette in: silent
	set(40, 1, 2, 0);                phase(0, 20);       // cartridge sound: silent
	set(40, 1, 3, 0);                phase(0, 20);       // ground
	set(40, 1, 3, 1);                phase(63, 20);      // the 1-bit sound still sounds
	set(40, 0, 0, 1);                phase(63, 20);      // with sound off too
	set(63, 1, 0, 1);                phase(126, 20);     // full
	set(0, 1, 0, 0); toggling = 1;   phase(63, 20);      // 1-bit toggled every clock: half
	toggling = 0; @(posedge clk); sbs <= 0;
	// random changes, several per sample (hand-over and DC model only)
	want_v = -1;
	for (i = 0; i < 4000; i = i + 1) begin
		r = $random(seed);
		@(posedge clk); dac <= r[5:0]; snden <= r[6]; sel <= r[8:7]; sbs <= r[9];
		repeat (r[16:10] * 4) @(posedge clk);
	end
	// full step up and down, long enough to decay (2048 samples a time constant, so about 5)
	set(0, 0, 0, 0);                 phase(0, 10000);
	set(63, 1, 0, 1);                phase(126, 10000);
	if (ymax < 29000) begin $sformat(msg, "full step up peaked at %0d", ymax); fail(msg); end
	if ($signed(sample) > 500 || $signed(sample) < -500) begin $sformat(msg, "not decayed after 10000 samples: %0d", $signed(sample)); fail(msg); end
	set(0, 0, 0, 0);                 phase(0, 10000);
	if (ymin > -29000) begin $sformat(msg, "full step down reached only %0d", ymin); fail(msg); end

	$display("%0d samples, %0d steady checks; output %0d to %0d; largest difference from the DC model %0.2f",
		n_samp, n_steady, ymin, ymax, max_err);
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
