`timescale 1ns / 1ns
// NMI start-up regression for src/cpu/mc6809i_en.v (change 4, power-up
// values; change 5, reset clears the NMI latch). The equivalence test
// skips the first 40 cycles, so this checks start-up on its own.
//
// Program (hand-assembled):
//   reset vector -> $1000
//   $1000  12 x 32      NOP x 32        NMI pulsed here: S not loaded, masked
//   $1020  10 CE 08 00  LDS #$0800      releases the NMI mask
//   $1024  20 FE        BRA *           NMI pulsed here: serviced once
//   NMI vector -> $2000
//   $2000  7C 03 00     INC $0300
//   $2003  3B           RTI
//
// Checks: no NMI vector fetch before the second pulse; exactly one after
// it; $0300 ends at 1. Then an NMI is latched and a reset follows at once:
// no NMI vector fetch after that reset, before LDS or after it.

module tb_nmi;

reg clk = 0;
always #5 clk = ~clk;

// fixed slow cycles, one clock per master clock: Q falls 4 before the end
reg [3:0] cnt = 0;
wire e_fall = (cnt == 15);
wire q_fall = (cnt == 11);
always @(posedge clk) cnt <= cnt + 1;

reg nNMI = 1, nRESET = 0;
reg [7:0] mem [0:65535];
wire [15:0] addr;
wire [7:0]  dout;
wire rnw;

mc6809i_en cpu (
    .D(mem[addr]), .DOut(dout), .ADDR(addr), .RnW(rnw),
    .clk(clk), .e_fall(e_fall), .q_fall(q_fall),
    .BS(), .BA(), .nIRQ(1'b1), .nFIRQ(1'b1), .nNMI(nNMI), .AVMA(),
    .BUSY(), .LIC(), .nHALT(1'b1), .nRESET(nRESET), .nDMABREQ(1'b1),
    .RegData());

always @(posedge clk) if (e_fall && !rnw) mem[addr] <= dout;

integer cyc = 0, nmi_fetch = 0, i;
always @(posedge clk) if (e_fall) begin
    cyc = cyc + 1;
    if (rnw && addr == 16'hFFFC) nmi_fetch = nmi_fetch + 1;
end

task wait_cycles(input integer n);
    integer t;
    begin
        t = cyc + n;
        while (cyc < t) @(posedge clk);
    end
endtask

task nmi_pulse;
    begin
        @(posedge clk) nNMI <= 0;
        wait_cycles(3);
        @(posedge clk) nNMI <= 1;
    end
endtask

initial begin
    for (i = 0; i < 65536; i = i + 1) mem[i] = 8'h12;     // NOP everywhere
    mem[16'hFFFE] = 8'h10; mem[16'hFFFF] = 8'h00;
    mem[16'hFFFC] = 8'h20; mem[16'hFFFD] = 8'h00;
    {mem[16'h1020], mem[16'h1021], mem[16'h1022], mem[16'h1023]} = 32'h10CE0800;
    {mem[16'h1024], mem[16'h1025]} = 16'h20FE;
    {mem[16'h2000], mem[16'h2001], mem[16'h2002], mem[16'h2003]} = 32'h7C03003B;
    mem[16'h0300] = 8'h00;

    wait_cycles(8);
    @(posedge clk) nRESET <= 1;

    // during the NOPs, before LDS: must be ignored
    wait (rnw && addr == 16'h1008);
    nmi_pulse;
    wait (rnw && addr == 16'h1024);              // LDS done, at BRA
    wait_cycles(200);
    if (nmi_fetch != 0)
        $fatal(1, "FAIL: %0d NMI vector fetch(es) before the requested NMI", nmi_fetch);

    // after LDS: serviced exactly once
    nmi_pulse;
    wait_cycles(400);
    if (nmi_fetch != 1)
        $fatal(1, "FAIL: %0d NMI vector fetches after one requested NMI, expected 1", nmi_fetch);
    if (mem[16'h0300] != 8'h01)
        $fatal(1, "FAIL: $0300 = %h, expected 01", mem[16'h0300]);

    // an NMI latched, then a reset at once: the latched NMI must not survive it
    @(posedge clk) nNMI <= 0;
    wait (cpu.NMILatched == 0);
    @(posedge clk) nRESET <= 0;
    wait_cycles(8);
    @(posedge clk) begin nRESET <= 1; nNMI <= 1; end
    i = nmi_fetch;                               // the NMI may have started before the reset
    wait (rnw && addr == 16'h1024);              // through the NOPs and LDS again
    wait_cycles(200);
    if (nmi_fetch != i)
        $fatal(1, "FAIL: an NMI latched before a reset was taken after it (%0d fetches)", nmi_fetch - i);
    $display("NMI start-up: no NMI at power-up, none before S is loaded, one serviced after, none surviving a reset. PASS");
    $finish;
end

initial begin
    #5000000;
    $fatal(1, "FAIL: timeout");
end

endmodule
