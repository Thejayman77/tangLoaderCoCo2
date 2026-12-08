// CoCo 2 budget build (experiments/budget). 288 MHz serial, 57.6 MHz pixel
// (shell, machine enables, SDRAM, picture), 48 MHz USB/I2S.
create_clock -name sys_clk -period 37.04 [get_nets {sys_clk}]
create_clock -name hclk5 -period 3.472 [get_nets {hclk5}]
create_generated_clock -name pclk -source [get_nets {hclk5}] -divide_by 5 [get_nets {pclk}]
create_clock -name clk48 -period 20.833 [get_nets {clk48}]
// Stand-in only: the unmodified CPU clocks on E and Q, made here as logic
// signals (budget_top.v). The core runs it from enables, so these paths are
// not the core's. A fast cycle is 8 master edges, 32 pixel clocks.
create_generated_clock -name cpu_e -source [get_nets {pclk}] -divide_by 32 [get_nets {cpu_e}]
create_generated_clock -name cpu_q -source [get_nets {pclk}] -divide_by 32 [get_nets {cpu_q}]
set_clock_groups -asynchronous -group [get_clocks {pclk hclk5 cpu_e cpu_q}] -group [get_clocks {clk48}] -group [get_clocks {sys_clk}]
set_false_path -to [get_pins {dvi/ch*.ser10/RESET}]
