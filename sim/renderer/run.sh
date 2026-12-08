#!/bin/zsh
# The renderer (src/video/coco_vdg.v) with the real timing, counter, SAM and
# ../tangLoader's tl_sdram (sim/renderer/tb.v).
# Usage: zsh sim/renderer/run.sh [frames] [seeds...]. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
frames=${1:-14}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
TL=../../../tangLoader/fabric/sdram
dir=${TMPDIR:-/tmp}/renderer
mkdir -p $dir
iverilog -g2012 -DSIM -DCOCO_FONT_HEX='"../../src/video/coco_font.hex"' \
	-DCOCO_ARTIFACT_HEX='"../../src/video/coco_artifact.hex"' -o $dir/tb.vvp tb.v \
	../../src/video/coco_vdg.v ../../src/sam/coco_vcounter.v ../../src/video/coco_vtiming.v \
	../../src/sam/coco_sam.v $TL/tl_sdram.v $TL/sim/sdram_model.v
for s in $seeds; do
	vvp -n $dir/tb.vvp +seed=$s +frames=$frames | grep -v "\$finish"
done
