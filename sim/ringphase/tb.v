`timescale 1ns / 1ps
// The ring phase (docs/VIDEO.md, "Phase" and "Ring, phase and blanking"):
// the real writer (coco_vtiming and coco_vdg, from configuration) against
// the screen's reads, with the screen counter starting at line 474 as in
// the core.
//
// A conservative schedule and the actual scaler pipeline are both checked:
//   - default (2x): screen line s shows window row k = (s - 60) / 2, s = 60-539;
//   - Fill (2.5x): k = floor(s / 2.5), s = 0-599;
//   - each screen line needs rows k and k + 1 (smooth scaling), fetched at
//     the start of the line before it, and held until the end of line s;
//   - the mode is picked at random for each screen frame, latched at the
//     screen's line 600 as the core latches the picture options.
// Checks, on every screen frame after the ring is valid (ring_valid latched
// at line 600, as the core does):
//   - each needed row is complete in its ring slot when fetched;
//   - it isn't overwritten until the end of the screen line that shows it;
//   - all rows of one screen frame come from the same CoCo frame.
// Reports the smallest margins seen, in microseconds.
//
// Plusargs: +frames=N +seed=N +vy0=N (the screen's starting line, 474 in the core)
module tb;

reg clk = 0;
always #8.6806 clk = ~clk;              // 57.6 MHz
integer n_frames = 30, seed = 1, seed0 = 1, vy0 = 474;

integer acc = 0;
reg m_en = 0;
always @(posedge clk) begin
	if (acc + 7467 >= 30040) begin acc <= acc + 7467 - 30040; m_en <= 1; end
	else begin acc <= acc + 7467; m_en <= 0; end
end
reg [3:0] tau = 0;                      // as coco_sam's: counts master edges, never stops
always @(posedge clk) if (m_en) tau <= tau + 4'd1;

wire       da0, hs, fs, active;
wire [8:0] line;
wire [5:0] cyc;
coco_vtiming vt (.clk(clk), .m_en(m_en), .tau(tau), .long_cycle(1'b0),
	.da0(da0), .hs(hs), .fs(fs), .line(line), .cyc(cyc), .active(active));
wire       wr, ring_valid;
wire [8:0] wr_x;
wire [7:0] wr_y, wr_d;
coco_vdg vdg (.clk(clk), .m_en(m_en), .tau(tau), .da0(da0), .line(line), .cyc(cyc),
	.vid_valid(1'b0), .vid_q(8'h00), .ag(1'b0), .gm(3'd0), .css(1'b0), .art(2'd0), .blank(1'b0),
	.wr(wr), .wr_x(wr_x), .wr_y(wr_y), .wr_d(wr_d), .ring_valid(ring_valid));

integer errors = 0;
reg [8*200-1:0] msg;
task fail(input [8*200-1:0] m);
	begin
		errors = errors + 1;
		if (errors <= 12) $display("ERROR at %0t: %0s", $time, m);
	end
endtask

// ---- the writer's state, per ring slot ----
integer wframe = 0;                     // CoCo frames written (counts at row 0's first write)
integer s_row [0:47], s_frame [0:47];
reg     s_done [0:47];
time    s_done_t [0:47];                // when the slot's row was completed
integer i;
initial for (i = 0; i < 48; i = i + 1) begin s_row[i] = -1; s_frame[i] = -1; s_done[i] = 0; s_done_t[i] = 0; end
always @(posedge clk) if (wr) begin
	if (wr_x == 0) begin
		if (wr_y == 0) wframe = wframe + 1;
		s_row[wr_y % 48] = wr_y; s_frame[wr_y % 48] = wframe; s_done[wr_y % 48] = 0;
	end
	if (wr_x == 319) begin s_done[wr_y % 48] = 1; s_done_t[wr_y % 48] = $time; end
end

// ---- the screen ----
localparam H_TOT = 1502, V_TOT = 640;
reg [10:0] hx = 0;
reg [9:0]  vy = 10'd474;
reg        fill = 0, valid_f = 0;
reg [3:0] requested_opt = 0, scaler_opt = 0;
integer    sframe = 0, use_frame = -1, n_checked = 0, n_fill = 0, n_def = 0, r;
real       min_ready = 1.0e9, min_hold = 1.0e9, t_us;
integer    k, kk, s, s_next;
// window row shown on screen line s, or -1
function integer row_of(input integer sl, input f);
	if (f) row_of = (sl >= 0 && sl < 600) ? (sl * 2) / 5 : -1;
	else   row_of = (sl >= 60 && sl < 540) ? (sl - 60) / 2 : -1;
endfunction
// rows needed by line sl: k and k + 1 (if within the window)
task check_ready(input integer row);       // at the fetch
	begin
		if (row >= 0 && row < 240) begin
			if (s_row[row % 48] != row || !s_done[row % 48]) begin
				$sformat(msg, "screen frame %0d line %0d: row %0d not complete when fetched (slot holds row %0d, done %0d)",
					sframe, vy, row, s_row[row % 48], s_done[row % 48]);
				fail(msg);
			end else begin
				if (use_frame < 0) use_frame = s_frame[row % 48];
				else if (s_frame[row % 48] != use_frame) begin
					$sformat(msg, "screen frame %0d: row %0d from CoCo frame %0d, others from %0d",
						sframe, row, s_frame[row % 48], use_frame);
					fail(msg);
				end
				t_us = ($time - s_done_t[row % 48]) / 1000.0;
				if (t_us < min_ready) min_ready = t_us;
			end
		end
	end
endtask
task check_held(input integer row);        // at the end of the line that shows it
	begin
		if (row >= 0 && row < 240) begin
			if (s_row[row % 48] != row || !s_done[row % 48] || s_frame[row % 48] != use_frame) begin
				$sformat(msg, "screen frame %0d line %0d: row %0d overwritten before it was shown (slot holds row %0d of CoCo frame %0d)",
					sframe, vy, row, s_row[row % 48], s_frame[row % 48]);
				fail(msg);
			end
		end
	end
endtask
always @(posedge clk) begin
	hx <= hx == H_TOT - 1 ? 11'd0 : hx + 11'd1;
	if (hx == H_TOT - 1) vy <= vy == V_TOT - 1 ? 10'd0 : vy + 10'd1;
	if (hx == 0 && vy == 600) begin
		r = $random(seed);
		fill <= r[0] | requested_opt[2]; scaler_opt <= {requested_opt[3:1], r[0]}; valid_f <= ring_valid;
		sframe = sframe + 1; use_frame = -1;
	end
	if (valid_f) begin
		// the fetch for screen line vy + 1, at the start of line vy
		if (hx == 0) begin
			s_next = (vy + 1) % V_TOT;
			k = row_of(s_next, fill);
			if (k >= 0) begin check_ready(k); check_ready(k + 1); n_checked = n_checked + 1;
				if (fill) n_fill = n_fill + 1; else n_def = n_def + 1; end
		end
		// held through the end of line vy
		if (hx == H_TOT - 1) begin
			k = row_of(vy, fill);
			if (k >= 0) begin check_held(k); check_held(k + 1); end
		end
	end
end

// Real scaler alongside the conservative schedule. Tag each ring read with
// its source row/frame and follow the actual one-cycle ring RAM into the
// scaler's line buffers. Validate every copied byte and every displayed row.
wire [13:0] scaler_addr;
wire [23:0] scaler_rgb; wire scaler_on;
reg [7:0] ring_q = 0;
coco_scaler #(.H_TOT(H_TOT), .V_TOT(V_TOT)) scaler (
 .clk(clk), .hx(hx), .vy(vy), .opt(scaler_opt), .pal_sel(1'b0),
 .valid(valid_f), .ring_addr(scaler_addr), .ring_q(ring_q),
 .rgb(scaler_rgb), .rgb_on(scaler_on));
integer qrow = -1, qframe = -1, qdone = 0;
integer lb_row[0:2047], lb_frame[0:2047];
integer sc_reads = 0, sc_lines = 0, sc_row, sc_col, sc_slot, sc_target;
reg cp_needed = 0;
time qdone_t = 0;
real actual_min_ready = 1.0e9;
integer frame_edges = 0, counted_frames = 0;
reg counting_edges = 0;
always @(negedge clk) begin
 if (hx == 0 && vy == 0) begin
  if (counting_edges) begin
   if (frame_edges != 238944) fail("master edge count differs from 238944 per frame");
   counted_frames = counted_frames + 1;
  end
  counting_edges = 1; frame_edges = 0;
 end
 if (counting_edges && m_en) frame_edges = frame_edges + 1;
end
initial for (integer t=0; t<2048; t=t+1) begin lb_row[t]=-1; lb_frame[t]=-1; end
always @(posedge clk) begin
 // Change the requested setting mid-frame; the visible setting only latches
 // at line 600, exactly as in coco2_top. Both horizontal scales are exercised.
 if (hx == 400 && vy == 300) requested_opt <= $random(seed);
 ring_q <= 0;
 qrow <= s_row[scaler_addr / 320];
 qframe <= s_frame[scaler_addr / 320];
 qdone <= s_done[scaler_addr / 320];
 qdone_t <= s_done_t[scaler_addr / 320];
 if (!scaler.copying && hx == 1030)
  cp_needed <= valid_f && (scaler.pre0 || scaler.pre1 ||
                  (scaler.in_y && scaler.crow_n < 240));
 if (scaler.cp_v) begin
  lb_row[scaler.lb_w] <= qrow; lb_frame[scaler.lb_w] <= qframe;
  if (cp_needed) begin
   sc_reads = sc_reads + 1;
   if (($time-qdone_t)/1000.0 < actual_min_ready) actual_min_ready = ($time-qdone_t)/1000.0;
   if (!qdone || qrow != scaler.crow_s) fail("actual scaler fetched an incomplete or overwritten row");
  end
 end
 if (valid_f && hx == 1025) begin
  sc_target = row_of(vy, scaler_opt[0] | scaler_opt[2]);
  if (sc_target >= 0) begin
   sc_lines = sc_lines + 1;
   for (sc_row=sc_target; sc_row<=sc_target+1 && sc_row<240; sc_row=sc_row+1)
    for (sc_col=0; sc_col<320; sc_col=sc_col+1) begin
     sc_slot = (sc_row % 4)*512+sc_col;
     if (lb_row[sc_slot] != sc_row || lb_frame[sc_slot] != use_frame)
      fail("actual scaler line buffer contains wrong row or mixed frame");
    end
  end
 end
end

initial begin
	if ($value$plusargs("frames=%d", n_frames)) ;
	if ($value$plusargs("seed=%d", seed)) ;
	seed0 = seed;
	if ($value$plusargs("vy0=%d", vy0)) ;
	vy = vy0;
	wait (sframe == n_frames);
	$display("seed %0d: %0d screen frames, %0d screen lines checked (default %0d, Fill %0d); smallest margin from row complete to fetch %0.1f us",
		seed0, sframe, n_checked, n_def, n_fill, min_ready);
	if (n_def == 0 || n_fill == 0) fail("coverage: both modes didn't come up");
	$display("actual scaler: %0d copied bytes, %0d displayed rows checked, ready margin %0.1f us, %0d exact machine frames", sc_reads, sc_lines, actual_min_ready, counted_frames);
	if (sc_reads == 0 || sc_lines == 0) fail("real scaler coverage missing");
	if (errors != 0) $fatal(1, "FAIL: %0d errors", errors);
	$display("PASS");
	$finish;
end
endmodule
