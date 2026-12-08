#!/bin/zsh
# The 6809 on the SAM against the original 6809 on a plain memory model
# (sim/cpu_sam/tb.v), with ../tangLoader's tl_sdram and its SDRAM model.
# Usage: zsh sim/cpu_sam/run.sh [bus cycles] [seeds...]
# Each seed runs with 64K, 32K and 16K of RAM. Exits non-zero on any failure.
set -e -o pipefail
cd "${0:A:h}"
cyc=${1:-300000}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2 3)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
TL=../../../tangLoader/fabric/sdram
dir=${TMPDIR:-/tmp}/cpu_sam
mkdir -p $dir
python3 prog.py $dir/rom.hex
iverilog -g2012 -DSIM -o $dir/tb.vvp tb.v ../../src/coco_cpu_sam.v ../../src/sam/coco_sam.v \
	../../src/sam/coco_vcounter.v ../../src/video/coco_vtiming.v \
	../../src/cpu/mc6809i_en.v ../../upstream/mc6809/mc6809i.v $TL/tl_sdram.v $TL/sim/sdram_model.v
for s in $seeds; do for m in 64 32 16; do
	vvp -n $dir/tb.vvp +seed=$s +cyc=$cyc +mem=$m +rom=$dir/rom.hex | grep -v "\$finish"
done; done
