#!/bin/zsh
# The SAM's video address counter and the video timing, with coco_sam
# fetching through ../tangLoader's tl_sdram (sim/vcounter/tb.v).
# Usage: zsh sim/vcounter/run.sh [frames] [seeds...]. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
frames=${1:-26}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
TL=../../../tangLoader/fabric/sdram
dir=${TMPDIR:-/tmp}/vcounter
mkdir -p $dir
iverilog -g2012 -DSIM -o $dir/tb.vvp tb.v ../../src/sam/coco_vcounter.v ../../src/video/coco_vtiming.v \
	../../src/sam/coco_sam.v $TL/tl_sdram.v $TL/sim/sdram_model.v
for s in $seeds; do
	vvp -n $dir/tb.vvp +seed=$s +frames=$frames | grep -v "\$finish"
done
