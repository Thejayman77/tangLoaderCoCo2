#!/bin/zsh
# Targeted test of src/sam/coco_sam.v (docs/SAM_TIMING.md, "Verify").
# Usage: zsh sim/sam_sched/run.sh [machine cycles] [seeds...]
# Each seed runs with 64K, 32K and 16K of RAM. Exits non-zero on any failure.
# REAL_SDRAM=1 runs against ../tangLoader's tl_sdram (single-access mode) and
# its SDRAM model instead of the port model, for both read-capture settings
# (RD_NEG=1 is the Tang Nano 20K's).
set -e -o pipefail
cd "${0:A:h}"
mc=${1:-100000}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2 3)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
if [[ -n $REAL_SDRAM ]]; then
	TL=../../../tangLoader/fabric/sdram
	for neg in 1 0; do
		out=${TMPDIR:-/tmp}/sam_sched_real_$neg.vvp
		iverilog -g2012 -DSIM -DREAL_SDRAM -DRD_NEG=$neg -o $out tb.v ../../src/sam/coco_sam.v $TL/tl_sdram.v $TL/sim/sdram_model.v
		for s in $seeds; do for m in 64 32 16; do
			vvp -n $out +seed=$s +mc=$mc +mem=$m | grep -v "\$finish"
		done; done
	done
else
	out=${TMPDIR:-/tmp}/sam_sched.vvp
	iverilog -g2005 -o $out tb.v ../../src/sam/coco_sam.v
	for s in $seeds; do for m in 64 32 16; do
		vvp -n $out +seed=$s +mc=$mc +mem=$m | grep -v "\$finish"
	done; done
fi
