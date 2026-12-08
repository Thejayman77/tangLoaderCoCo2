#!/bin/zsh
# The RAM clear at a launch (sim/ramclear/tb.v): coco_cpu_sam with
# ../tangLoader's tl_sdram and its SDRAM model. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
TL=../../../tangLoader/fabric/sdram
dir=${TMPDIR:-/tmp}/ramclear
mkdir -p $dir
iverilog -g2012 -DSIM -o $dir/tb.vvp tb.v ../../src/coco_cpu_sam.v ../../src/sam/coco_sam.v \
	../../src/sam/coco_vcounter.v ../../src/video/coco_vtiming.v \
	../../src/cpu/mc6809i_en.v ../../upstream/mc6809/mc6809i.v $TL/tl_sdram.v $TL/sim/sdram_model.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
