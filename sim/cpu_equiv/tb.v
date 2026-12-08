`timescale 1ns / 1ns
// Equivalence test: src/cpu/mc6809i_en.v (one clock, E/Q enables) against
// upstream/mc6809/mc6809i.v (real E and Q edges).
//
// Both run from one clock. Each gets its own copy of the same random 64 KB
// memory, so random code runs, including SYNC, CWAI and the undocumented
// opcodes. Interrupts, /HALT, /DMABREQ and /RESET change at random. Cycle
// lengths come from the SAM's set (8, 15, 16, 17, 25 master clocks; one
// clock per master clock here), with E and Q placed as in
// docs/SAM_TIMING.md: fast-ending cycles have E high for the last 4 and Q
// from 6 to 2 before the end; slow-ending ones E high for the last 8 and Q
// from 12 to 4 before the end.
//
// Every bus cycle, at E's fall, both cores' ADDR, RnW, BS, BA, AVMA, BUSY
// and LIC are compared, and DOut on writes. At the end, the registers.
//
// Plusargs: +seed=N +cycles=N

module tb;

reg clk = 0;
always #5 clk = ~clk;

integer seed = 1;
integer seed0 = 1;
integer ncycles = 200000;

// ---- E/Q generator --------------------------------------------------------
reg  [4:0] len = 16;        // current cycle length
reg  [4:0] cnt = 0;
reg        fastend = 0;     // fast-ending cycle (E high 4) or slow (E high 8)
reg        E = 0, Q = 0;

wire [4:0] last = len - 1;
wire [4:0] k    = last - cnt;           // clocks before the cycle's end
wire q_rise = fastend ? (k == 6) : (k == 12);
wire e_rise = fastend ? (k == 4) : (k == 8);
wire q_fall = fastend ? (k == 2) : (k == 4);
wire e_fall = (cnt == last);

function [4:0] pick_len(input integer r);
    case (r % 8)
        0, 1, 2: pick_len = 8;
        3:       pick_len = 15;
        4, 5:    pick_len = 16;
        6:       pick_len = 17;
        default: pick_len = 25;
    endcase
endfunction

always @(posedge clk) begin
    if (q_rise) Q <= 1;
    if (e_rise) E <= 1;
    if (q_fall) Q <= 0;
    if (e_fall) begin
        E <= 0;
        cnt <= 0;
        len <= pick_len($random(seed) & 32'h7fffffff);
    end else
        cnt <= cnt + 1;
end
always @(*) fastend = (len == 8) || (len == 15);

// ---- inputs, changed only at cnt == 0 (never at an E or Q fall) -----------
reg nIRQ = 1, nFIRQ = 1, nNMI = 1, nHALT = 1, nDMABREQ = 1, nRESET = 0;
integer r;
integer cyc = 0;
always @(posedge clk) if (cnt == 0) begin
    r = $random(seed) & 32'h7fffffff;
    if (cyc < 20)            nRESET <= 0;
    else if (r % 20011 == 0) nRESET <= 0;          // occasional reset
    else                     nRESET <= 1;
    r = $random(seed) & 32'h7fffffff;
    if (r % 97  == 0) nIRQ     <= ~nIRQ;
    r = $random(seed) & 32'h7fffffff;
    if (r % 131 == 0) nFIRQ    <= ~nFIRQ;
    r = $random(seed) & 32'h7fffffff;
    if (r % 157 == 0) nNMI     <= ~nNMI;
    r = $random(seed) & 32'h7fffffff;
    if (r % 1009 == 0) nHALT   <= 0;
    else if (r % 23 == 0) nHALT <= 1;
    r = $random(seed) & 32'h7fffffff;
    if (r % 1013 == 0) nDMABREQ <= 0;
    else if (r % 29 == 0) nDMABREQ <= 1;
end

// ---- the two cores ---------------------------------------------------------
reg [7:0] memA [0:65535];
reg [7:0] memB [0:65535];

wire [15:0] addrA, addrB;
wire [7:0]  doA, doB;
wire        rnwA, rnwB, bsA, bsB, baA, baB, avmaA, avmaB, busyA, busyB, licA, licB;
wire [111:0] regA, regB;

mc6809i cpuA (
    .D(memA[addrA]), .DOut(doA), .ADDR(addrA), .RnW(rnwA), .E(E), .Q(Q),
    .BS(bsA), .BA(baA), .nIRQ(nIRQ), .nFIRQ(nFIRQ), .nNMI(nNMI), .AVMA(avmaA),
    .BUSY(busyA), .LIC(licA), .nHALT(nHALT), .nRESET(nRESET),
    .nDMABREQ(nDMABREQ), .RegData(regA));

// The original's NMI latch doesn't see reset; mc6809i_en's change 5 clears it
// in reset. The same rule for the original, so both agree.
always @(cpuA.rnRESET or cpuA.NMILatched)
    if (cpuA.rnRESET === 1'b0 && cpuA.NMILatched !== 1'b1) cpuA.NMILatched = 1'b1;

mc6809i_en cpuB (
    .D(memB[addrB]), .DOut(doB), .ADDR(addrB), .RnW(rnwB),
    .clk(clk), .e_fall(e_fall), .q_fall(q_fall),
    .BS(bsB), .BA(baB), .nIRQ(nIRQ), .nFIRQ(nFIRQ), .nNMI(nNMI), .AVMA(avmaB),
    .BUSY(busyB), .LIC(licB), .nHALT(nHALT), .nRESET(nRESET),
    .nDMABREQ(nDMABREQ), .RegData(regB));

// Writes: A at its E fall, B at its enable, both from the cycle's outputs.
always @(negedge E) if (!rnwA) memA[addrA] <= doA;
always @(posedge clk) if (e_fall && !rnwB) memB[addrB] <= doB;

// ---- compare -----------------------------------------------------------------
integer errors = 0;
integer writes = 0, vec_nmi = 0, vec_irq = 0, vec_firq = 0, vec_swi = 0,
        vec_rst = 0, sync_ack = 0, int_ack = 0, halted = 0, nmi_low = 0;
integer lens [0:31];
integer i;
reg     started = 0;

always @(posedge clk) if (e_fall) begin
    cyc = cyc + 1;
    lens[len] = lens[len] + 1;
    if (cyc > 40) started = 1;     // past the first reset, where A is x
    if (started) begin
        if ({addrA, rnwA, bsA, baA, avmaA, busyA, licA} !==
            {addrB, rnwB, bsB, baB, avmaB, busyB, licB} ||
            (!rnwA && doA !== doB)) begin
            errors = errors + 1;
            if (errors <= 10)
                $display("MISMATCH cycle %0d: A addr=%h rnw=%b do=%h bs=%b ba=%b avma=%b busy=%b lic=%b | B addr=%h rnw=%b do=%h bs=%b ba=%b avma=%b busy=%b lic=%b",
                    cyc, addrA, rnwA, doA, bsA, baA, avmaA, busyA, licA,
                    addrB, rnwB, doB, bsB, baB, avmaB, busyB, licB);
        end
        if (!rnwA) writes = writes + 1;
        if (rnwA && addrA == 16'hFFFC) vec_nmi  = vec_nmi + 1;
        if (rnwA && addrA == 16'hFFF8) vec_irq  = vec_irq + 1;
        if (rnwA && addrA == 16'hFFF6) vec_firq = vec_firq + 1;
        if (rnwA && (addrA == 16'hFFFA || addrA == 16'hFFF4 || addrA == 16'hFFF2)) vec_swi = vec_swi + 1;
        if (rnwA && addrA == 16'hFFFE) vec_rst  = vec_rst + 1;
        // BS/BA as this core drives them: 1/0 interrupt or reset acknowledge,
        // 0/1 SYNC acknowledge, 1/1 halted or DMA.
        if (bsA && !baA) int_ack = int_ack + 1;
        if (!bsA && baA) sync_ack = sync_ack + 1;
        if (bsA && baA)  halted = halted + 1;
        if (!nNMI) nmi_low = nmi_low + 1;
    end
    if (cyc == ncycles) begin
        if (regA !== regB) begin
            errors = errors + 1;
            $display("MISMATCH registers at end: A %h | B %h", regA, regB);
        end
        $display("seed %0d: %0d cycles, %0d writes; vectors NMI %0d IRQ %0d FIRQ %0d SWI %0d RESET %0d; int-ack %0d, sync-ack %0d, halted/DMA %0d cycles",
            seed0, cyc, writes, vec_nmi, vec_irq, vec_firq, vec_swi, vec_rst, int_ack, sync_ack, halted);
        $display("cycle lengths: 8:%0d 15:%0d 16:%0d 17:%0d 25:%0d",
            lens[8], lens[15], lens[16], lens[17], lens[25]);
        if (errors != 0) $fatal(1, "FAIL: %0d mismatches", errors);
        $display("PASS");
        $finish;
    end
end

initial begin
    if ($value$plusargs("seed=%d", seed)) ;
    seed0 = seed;
    if ($value$plusargs("cycles=%d", ncycles)) ;
    for (i = 0; i < 32; i = i + 1) lens[i] = 0;
    for (i = 0; i < 65536; i = i + 1) begin
        memA[i] = $random(seed);
        memB[i] = memA[i];
    end
end

endmodule
