// CoCo 2 core (src/coco2_top.v). 288 MHz serial, 57.6 MHz pixel
// (shell, machine, SDRAM, picture), 48 MHz USB/I2S. The machine runs on
// pclk with enables; any exception for its paths is listed below with its
// reason (docs/SAM_TIMING.md, "Timing").
create_clock -name sys_clk -period 37.04 [get_nets {sys_clk}]
create_clock -name hclk5 -period 3.472 [get_nets {hclk5}]
create_generated_clock -name pclk -source [get_nets {hclk5}] -divide_by 5 [get_nets {pclk}]
create_clock -name clk48 -period 20.833 [get_nets {clk48}]
set_clock_groups -asynchronous -group [get_clocks {pclk hclk5}] -group [get_clocks {clk48}] -group [get_clocks {sys_clk}]
set_false_path -to [get_pins {dvi/ch*.ser10/RESET}]

// ---- the machine (docs/SAM_TIMING.md, "Timing") --------------------------
// Two multicycle exceptions, each from named source registers to named pins
// of named receiving registers. Every other source
// (the SAM's own counters, which make e_fall / q_fall; the PIAs; the reset
// and SDRAM-ready lines; the NMI helper's inputs), stay single-cycle.
//
// 1. The CPU's E-fall registers (mc6809i_en: everything loaded at e_fall
//    except rnRESET, whose /RESET input can change on any clock). They load
//    only at e_fall. Their sources change only at an e_fall (themselves,
//    rnRESET), at a q_fall (the interrupt samples, and d_q, the registered
//    data input in coco_cpu_sam), or one clock after an e_fall (NMILatched,
//    the NMI helper's output). Q falls at least 2 master edges before E
//    falls, and master edges are at least 4 clocks apart, so every such
//    path has at least 8 clocks. Constrained at 4, half of that.
//    The exception covers the D pins and the clock-enable (CE) pins:
//    synthesis folds part of the next-state decode into CE (CE = e_fall AND
//    a condition from these registers). Only the condition's paths are
//    relaxed; e_fall comes from the SAM's registers, not in the source
//    list, so its path to CE stays single-cycle.
//    (No DMABREQ registers: coco_cpu_sam ties /DMABREQ high, so synthesis
//    removes them, and Gowin rejects a pattern that matches nothing.)
//    (No NMI or HALT registers either: the core ties the cartridge's /NMI
//    and /HALT inactive, so synthesis removes the NMI helper and the HALT
//    samples, 2026-12-01. The timing build kept them on pad bits.)
set_multicycle_path -setup -end 4 -from [get_regs {
	machine/cpu/CpuState_* \
	machine/cpu/NextState_* \
	machine/cpu/a_* \
	machine/cpu/b_* \
	machine/cpu/x_* \
	machine/cpu/y_* \
	machine/cpu/u_* \
	machine/cpu/s_* \
	machine/cpu/pc_* \
	machine/cpu/dp_* \
	machine/cpu/cc_* \
	machine/cpu/tmp_* \
	machine/cpu/ea_* \
	machine/cpu/addr_* \
	machine/cpu/Inst1_* \
	machine/cpu/Inst2_* \
	machine/cpu/Inst3_* \
	machine/cpu/IntType_* \
	machine/cpu/InstPage2_s* \
	machine/cpu/InstPage3_s* \
	machine/cpu/IRQSample2_s* \
	machine/cpu/IRQLatched_s* \
	machine/cpu/FIRQSample2_s* \
	machine/cpu/FIRQLatched_s* \
	machine/cpu/rnRESET_s* \
	machine/cpu/IRQSample_s* \
	machine/cpu/FIRQSample_s* \
	machine/d_q_*
}] -to [get_pins {
	machine/cpu/CpuState_*/D \
	machine/cpu/CpuState_*/CE \
	machine/cpu/NextState_*/D \
	machine/cpu/NextState_*/CE \
	machine/cpu/a_*/D \
	machine/cpu/a_*/CE \
	machine/cpu/b_*/D \
	machine/cpu/b_*/CE \
	machine/cpu/x_*/D \
	machine/cpu/x_*/CE \
	machine/cpu/y_*/D \
	machine/cpu/y_*/CE \
	machine/cpu/u_*/D \
	machine/cpu/u_*/CE \
	machine/cpu/s_*/D \
	machine/cpu/s_*/CE \
	machine/cpu/pc_*/D \
	machine/cpu/pc_*/CE \
	machine/cpu/dp_*/D \
	machine/cpu/dp_*/CE \
	machine/cpu/cc_*/D \
	machine/cpu/cc_*/CE \
	machine/cpu/tmp_*/D \
	machine/cpu/tmp_*/CE \
	machine/cpu/ea_*/D \
	machine/cpu/ea_*/CE \
	machine/cpu/addr_*/D \
	machine/cpu/addr_*/CE \
	machine/cpu/Inst1_*/D \
	machine/cpu/Inst1_*/CE \
	machine/cpu/Inst2_*/D \
	machine/cpu/Inst2_*/CE \
	machine/cpu/Inst3_*/D \
	machine/cpu/Inst3_*/CE \
	machine/cpu/IntType_*/D \
	machine/cpu/IntType_*/CE \
	machine/cpu/InstPage2_s*/D \
	machine/cpu/InstPage2_s*/CE \
	machine/cpu/InstPage3_s*/D \
	machine/cpu/InstPage3_s*/CE \
	machine/cpu/IRQSample2_s*/D \
	machine/cpu/IRQSample2_s*/CE \
	machine/cpu/IRQLatched_s*/D \
	machine/cpu/IRQLatched_s*/CE \
	machine/cpu/FIRQSample2_s*/D \
	machine/cpu/FIRQSample2_s*/CE \
	machine/cpu/FIRQLatched_s*/D \
	machine/cpu/FIRQLatched_s*/CE \
}]
set_multicycle_path -hold -end 3 -from [get_regs {
	machine/cpu/CpuState_* \
	machine/cpu/NextState_* \
	machine/cpu/a_* \
	machine/cpu/b_* \
	machine/cpu/x_* \
	machine/cpu/y_* \
	machine/cpu/u_* \
	machine/cpu/s_* \
	machine/cpu/pc_* \
	machine/cpu/dp_* \
	machine/cpu/cc_* \
	machine/cpu/tmp_* \
	machine/cpu/ea_* \
	machine/cpu/addr_* \
	machine/cpu/Inst1_* \
	machine/cpu/Inst2_* \
	machine/cpu/Inst3_* \
	machine/cpu/IntType_* \
	machine/cpu/InstPage2_s* \
	machine/cpu/InstPage3_s* \
	machine/cpu/IRQSample2_s* \
	machine/cpu/IRQLatched_s* \
	machine/cpu/FIRQSample2_s* \
	machine/cpu/FIRQLatched_s* \
	machine/cpu/rnRESET_s* \
	machine/cpu/IRQSample_s* \
	machine/cpu/FIRQSample_s* \
	machine/d_q_*
}] -to [get_pins {
	machine/cpu/CpuState_*/D \
	machine/cpu/CpuState_*/CE \
	machine/cpu/NextState_*/D \
	machine/cpu/NextState_*/CE \
	machine/cpu/a_*/D \
	machine/cpu/a_*/CE \
	machine/cpu/b_*/D \
	machine/cpu/b_*/CE \
	machine/cpu/x_*/D \
	machine/cpu/x_*/CE \
	machine/cpu/y_*/D \
	machine/cpu/y_*/CE \
	machine/cpu/u_*/D \
	machine/cpu/u_*/CE \
	machine/cpu/s_*/D \
	machine/cpu/s_*/CE \
	machine/cpu/pc_*/D \
	machine/cpu/pc_*/CE \
	machine/cpu/dp_*/D \
	machine/cpu/dp_*/CE \
	machine/cpu/cc_*/D \
	machine/cpu/cc_*/CE \
	machine/cpu/tmp_*/D \
	machine/cpu/tmp_*/CE \
	machine/cpu/ea_*/D \
	machine/cpu/ea_*/CE \
	machine/cpu/addr_*/D \
	machine/cpu/addr_*/CE \
	machine/cpu/Inst1_*/D \
	machine/cpu/Inst1_*/CE \
	machine/cpu/Inst2_*/D \
	machine/cpu/Inst2_*/CE \
	machine/cpu/Inst3_*/D \
	machine/cpu/Inst3_*/CE \
	machine/cpu/IntType_*/D \
	machine/cpu/IntType_*/CE \
	machine/cpu/InstPage2_s*/D \
	machine/cpu/InstPage2_s*/CE \
	machine/cpu/InstPage3_s*/D \
	machine/cpu/InstPage3_s*/CE \
	machine/cpu/IRQSample2_s*/D \
	machine/cpu/IRQSample2_s*/CE \
	machine/cpu/IRQLatched_s*/D \
	machine/cpu/IRQLatched_s*/CE \
	machine/cpu/FIRQSample2_s*/D \
	machine/cpu/FIRQSample2_s*/CE \
	machine/cpu/FIRQLatched_s*/D \
	machine/cpu/FIRQLatched_s*/CE \
}]
// 2. The SAM's transaction latch (coco_sam: the registers loaded at
//    lat == 1). It loads LAT = 3 clocks after the cycle starts, and a cycle
//    starts at the e_fall that changed the CPU's registers (or later, after
//    a pause); the interrupt samples last changed at the q_fall before that.
//    So the CPU's outputs, combinational from those registers, have 3
//    clocks: the settling budget. Not NMILatched (one clock after e_fall)
//    and not in_reset (forced reads), which stay single-cycle.
set_multicycle_path -setup -end 3 -from [get_regs {
	machine/cpu/CpuState_* \
	machine/cpu/NextState_* \
	machine/cpu/a_* \
	machine/cpu/b_* \
	machine/cpu/x_* \
	machine/cpu/y_* \
	machine/cpu/u_* \
	machine/cpu/s_* \
	machine/cpu/pc_* \
	machine/cpu/dp_* \
	machine/cpu/cc_* \
	machine/cpu/tmp_* \
	machine/cpu/ea_* \
	machine/cpu/addr_* \
	machine/cpu/Inst1_* \
	machine/cpu/Inst2_* \
	machine/cpu/Inst3_* \
	machine/cpu/IntType_* \
	machine/cpu/InstPage2_s* \
	machine/cpu/InstPage3_s* \
	machine/cpu/IRQSample2_s* \
	machine/cpu/IRQLatched_s* \
	machine/cpu/FIRQSample2_s* \
	machine/cpu/FIRQLatched_s* \
	machine/cpu/rnRESET_s* \
	machine/cpu/IRQSample_s* \
	machine/cpu/FIRQSample_s* \
}] -to [get_pins {
	machine/sam/tr_addr_*/D \
	machine/sam/tr_rnw_s*/D \
	machine/sam/tr_wdata_*/D \
	machine/sam/tr_ram_s*/D \
	machine/sam/rec_ram_a_*/D \
	machine/sam/slow_s*/D \
	machine/sam/len_*/D
}]
set_multicycle_path -hold -end 2 -from [get_regs {
	machine/cpu/CpuState_* \
	machine/cpu/NextState_* \
	machine/cpu/a_* \
	machine/cpu/b_* \
	machine/cpu/x_* \
	machine/cpu/y_* \
	machine/cpu/u_* \
	machine/cpu/s_* \
	machine/cpu/pc_* \
	machine/cpu/dp_* \
	machine/cpu/cc_* \
	machine/cpu/tmp_* \
	machine/cpu/ea_* \
	machine/cpu/addr_* \
	machine/cpu/Inst1_* \
	machine/cpu/Inst2_* \
	machine/cpu/Inst3_* \
	machine/cpu/IntType_* \
	machine/cpu/InstPage2_s* \
	machine/cpu/InstPage3_s* \
	machine/cpu/IRQSample2_s* \
	machine/cpu/IRQLatched_s* \
	machine/cpu/FIRQSample2_s* \
	machine/cpu/FIRQLatched_s* \
	machine/cpu/rnRESET_s* \
	machine/cpu/IRQSample_s* \
	machine/cpu/FIRQSample_s* \
}] -to [get_pins {
	machine/sam/tr_addr_*/D \
	machine/sam/tr_rnw_s*/D \
	machine/sam/tr_wdata_*/D \
	machine/sam/tr_ram_s*/D \
	machine/sam/rec_ram_a_*/D \
	machine/sam/slow_s*/D \
	machine/sam/len_*/D
}]


// ---- reports, in the timing report (.tr) ----------------------------------
// Each relaxed group from its listed sources (the multicycle paths), and the
// same receivers from everything (their worst paths, single-cycle ones
// included); the data input register, the NMI helper and rnRESET (1 clock).
// Gowin drops the first report_timing after a comment block, so the first
// line here is a repeat of the last.
report_timing -setup -max_paths 3 -max_common_paths 1 -to [get_pins {machine/cpu/rnRESET_s*/D machine/cpu/rnRESET_s*/CE}]
report_timing -setup -max_paths 5 -max_common_paths 1 -from [get_regs {machine/cpu/CpuState_* machine/cpu/NextState_* machine/cpu/a_* machine/cpu/b_* machine/cpu/x_* machine/cpu/y_* machine/cpu/u_* machine/cpu/s_* machine/cpu/pc_* machine/cpu/dp_* machine/cpu/cc_* machine/cpu/tmp_* machine/cpu/ea_* machine/cpu/addr_* machine/cpu/Inst1_* machine/cpu/Inst2_* machine/cpu/Inst3_* machine/cpu/IntType_* machine/cpu/InstPage2_s* machine/cpu/InstPage3_s* machine/cpu/IRQSample2_s* machine/cpu/IRQLatched_s* machine/cpu/FIRQSample2_s* machine/cpu/FIRQLatched_s* machine/cpu/rnRESET_s* machine/cpu/IRQSample_s* machine/cpu/FIRQSample_s*}] -to [get_pins {machine/sam/tr_addr_*/D machine/sam/tr_rnw_s*/D machine/sam/tr_wdata_*/D machine/sam/tr_ram_s*/D machine/sam/rec_ram_a_*/D machine/sam/slow_s*/D machine/sam/len_*/D}]
report_timing -hold -max_paths 3 -max_common_paths 1 -from [get_regs {machine/cpu/CpuState_* machine/cpu/NextState_* machine/cpu/a_* machine/cpu/b_* machine/cpu/x_* machine/cpu/y_* machine/cpu/u_* machine/cpu/s_* machine/cpu/pc_* machine/cpu/dp_* machine/cpu/cc_* machine/cpu/tmp_* machine/cpu/ea_* machine/cpu/addr_* machine/cpu/Inst1_* machine/cpu/Inst2_* machine/cpu/Inst3_* machine/cpu/IntType_* machine/cpu/InstPage2_s* machine/cpu/InstPage3_s* machine/cpu/IRQSample2_s* machine/cpu/IRQLatched_s* machine/cpu/FIRQSample2_s* machine/cpu/FIRQLatched_s* machine/cpu/rnRESET_s* machine/cpu/IRQSample_s* machine/cpu/FIRQSample_s*}] -to [get_pins {machine/sam/tr_addr_*/D machine/sam/tr_rnw_s*/D machine/sam/tr_wdata_*/D machine/sam/tr_ram_s*/D machine/sam/rec_ram_a_*/D machine/sam/slow_s*/D machine/sam/len_*/D}]
report_timing -setup -max_paths 5 -max_common_paths 1 -to [get_pins {machine/sam/tr_addr_*/D machine/sam/tr_rnw_s*/D machine/sam/tr_wdata_*/D machine/sam/tr_ram_s*/D machine/sam/rec_ram_a_*/D machine/sam/slow_s*/D machine/sam/len_*/D}]
report_timing -setup -max_paths 5 -max_common_paths 1 -from [get_regs {machine/cpu/CpuState_* machine/cpu/NextState_* machine/cpu/a_* machine/cpu/b_* machine/cpu/x_* machine/cpu/y_* machine/cpu/u_* machine/cpu/s_* machine/cpu/pc_* machine/cpu/dp_* machine/cpu/cc_* machine/cpu/tmp_* machine/cpu/ea_* machine/cpu/addr_* machine/cpu/Inst1_* machine/cpu/Inst2_* machine/cpu/Inst3_* machine/cpu/IntType_* machine/cpu/InstPage2_s* machine/cpu/InstPage3_s* machine/cpu/IRQSample2_s* machine/cpu/IRQLatched_s* machine/cpu/FIRQSample2_s* machine/cpu/FIRQLatched_s* machine/cpu/rnRESET_s* machine/cpu/IRQSample_s* machine/cpu/FIRQSample_s* machine/d_q_*}] -to [get_pins {machine/cpu/CpuState_*/D machine/cpu/CpuState_*/CE machine/cpu/NextState_*/D machine/cpu/NextState_*/CE machine/cpu/a_*/D machine/cpu/a_*/CE machine/cpu/b_*/D machine/cpu/b_*/CE machine/cpu/x_*/D machine/cpu/x_*/CE machine/cpu/y_*/D machine/cpu/y_*/CE machine/cpu/u_*/D machine/cpu/u_*/CE machine/cpu/s_*/D machine/cpu/s_*/CE machine/cpu/pc_*/D machine/cpu/pc_*/CE machine/cpu/dp_*/D machine/cpu/dp_*/CE machine/cpu/cc_*/D machine/cpu/cc_*/CE machine/cpu/tmp_*/D machine/cpu/tmp_*/CE machine/cpu/ea_*/D machine/cpu/ea_*/CE machine/cpu/addr_*/D machine/cpu/addr_*/CE machine/cpu/Inst1_*/D machine/cpu/Inst1_*/CE machine/cpu/Inst2_*/D machine/cpu/Inst2_*/CE machine/cpu/Inst3_*/D machine/cpu/Inst3_*/CE machine/cpu/IntType_*/D machine/cpu/IntType_*/CE machine/cpu/InstPage2_s*/D machine/cpu/InstPage2_s*/CE machine/cpu/InstPage3_s*/D machine/cpu/InstPage3_s*/CE machine/cpu/IRQSample2_s*/D machine/cpu/IRQSample2_s*/CE machine/cpu/IRQLatched_s*/D machine/cpu/IRQLatched_s*/CE machine/cpu/FIRQSample2_s*/D machine/cpu/FIRQSample2_s*/CE machine/cpu/FIRQLatched_s*/D machine/cpu/FIRQLatched_s*/CE}]
report_timing -hold -max_paths 3 -max_common_paths 1 -from [get_regs {machine/cpu/CpuState_* machine/cpu/NextState_* machine/cpu/a_* machine/cpu/b_* machine/cpu/x_* machine/cpu/y_* machine/cpu/u_* machine/cpu/s_* machine/cpu/pc_* machine/cpu/dp_* machine/cpu/cc_* machine/cpu/tmp_* machine/cpu/ea_* machine/cpu/addr_* machine/cpu/Inst1_* machine/cpu/Inst2_* machine/cpu/Inst3_* machine/cpu/IntType_* machine/cpu/InstPage2_s* machine/cpu/InstPage3_s* machine/cpu/IRQSample2_s* machine/cpu/IRQLatched_s* machine/cpu/FIRQSample2_s* machine/cpu/FIRQLatched_s* machine/cpu/rnRESET_s* machine/cpu/IRQSample_s* machine/cpu/FIRQSample_s* machine/d_q_*}] -to [get_pins {machine/cpu/CpuState_*/D machine/cpu/CpuState_*/CE machine/cpu/NextState_*/D machine/cpu/NextState_*/CE machine/cpu/a_*/D machine/cpu/a_*/CE machine/cpu/b_*/D machine/cpu/b_*/CE machine/cpu/x_*/D machine/cpu/x_*/CE machine/cpu/y_*/D machine/cpu/y_*/CE machine/cpu/u_*/D machine/cpu/u_*/CE machine/cpu/s_*/D machine/cpu/s_*/CE machine/cpu/pc_*/D machine/cpu/pc_*/CE machine/cpu/dp_*/D machine/cpu/dp_*/CE machine/cpu/cc_*/D machine/cpu/cc_*/CE machine/cpu/tmp_*/D machine/cpu/tmp_*/CE machine/cpu/ea_*/D machine/cpu/ea_*/CE machine/cpu/addr_*/D machine/cpu/addr_*/CE machine/cpu/Inst1_*/D machine/cpu/Inst1_*/CE machine/cpu/Inst2_*/D machine/cpu/Inst2_*/CE machine/cpu/Inst3_*/D machine/cpu/Inst3_*/CE machine/cpu/IntType_*/D machine/cpu/IntType_*/CE machine/cpu/InstPage2_s*/D machine/cpu/InstPage2_s*/CE machine/cpu/InstPage3_s*/D machine/cpu/InstPage3_s*/CE machine/cpu/IRQSample2_s*/D machine/cpu/IRQSample2_s*/CE machine/cpu/IRQLatched_s*/D machine/cpu/IRQLatched_s*/CE machine/cpu/FIRQSample2_s*/D machine/cpu/FIRQSample2_s*/CE machine/cpu/FIRQLatched_s*/D machine/cpu/FIRQLatched_s*/CE}]
report_timing -setup -max_paths 5 -max_common_paths 1 -to [get_pins {machine/cpu/CpuState_*/D machine/cpu/CpuState_*/CE machine/cpu/NextState_*/D machine/cpu/NextState_*/CE machine/cpu/a_*/D machine/cpu/a_*/CE machine/cpu/b_*/D machine/cpu/b_*/CE machine/cpu/x_*/D machine/cpu/x_*/CE machine/cpu/y_*/D machine/cpu/y_*/CE machine/cpu/u_*/D machine/cpu/u_*/CE machine/cpu/s_*/D machine/cpu/s_*/CE machine/cpu/pc_*/D machine/cpu/pc_*/CE machine/cpu/dp_*/D machine/cpu/dp_*/CE machine/cpu/cc_*/D machine/cpu/cc_*/CE machine/cpu/tmp_*/D machine/cpu/tmp_*/CE machine/cpu/ea_*/D machine/cpu/ea_*/CE machine/cpu/addr_*/D machine/cpu/addr_*/CE machine/cpu/Inst1_*/D machine/cpu/Inst1_*/CE machine/cpu/Inst2_*/D machine/cpu/Inst2_*/CE machine/cpu/Inst3_*/D machine/cpu/Inst3_*/CE machine/cpu/IntType_*/D machine/cpu/IntType_*/CE machine/cpu/InstPage2_s*/D machine/cpu/InstPage2_s*/CE machine/cpu/InstPage3_s*/D machine/cpu/InstPage3_s*/CE machine/cpu/IRQSample2_s*/D machine/cpu/IRQSample2_s*/CE machine/cpu/IRQLatched_s*/D machine/cpu/IRQLatched_s*/CE machine/cpu/FIRQSample2_s*/D machine/cpu/FIRQSample2_s*/CE machine/cpu/FIRQLatched_s*/D machine/cpu/FIRQLatched_s*/CE}]
report_timing -setup -max_paths 3 -max_common_paths 1 -to [get_pins {machine/d_q_*/D machine/d_q_*/CE}]
report_timing -setup -max_paths 3 -max_common_paths 1 -to [get_pins {machine/cpu/rnRESET_s*/D machine/cpu/rnRESET_s*/CE}]
// The video chip's timing and the SAM's video address counter (single-cycle):
// into their registers, and from the counter (into the SAM's V-slot SDRAM address).
report_timing -setup -max_paths 3 -max_common_paths 1 -to [get_pins {machine/vc/*/D machine/vc/*/CE machine/vt/*/D machine/vt/*/CE}]
report_timing -setup -max_paths 3 -max_common_paths 1 -from [get_regs {machine/vc/*}]
// The renderer (single-cycle): into its registers.
report_timing -setup -max_paths 3 -max_common_paths 1 -to [get_pins {vdg/*/D vdg/*/CE}]
