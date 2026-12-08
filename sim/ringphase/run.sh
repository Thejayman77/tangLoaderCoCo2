#!/bin/zsh
# The ring phase: the real writer (coco_vtiming, coco_vdg) against the
# conservative schedule and actual scaler (sim/ringphase/tb.v; docs/VIDEO.md).
# Usage: zsh sim/ringphase/run.sh [screen frames] [seeds...]. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
frames=${1:-40}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
dir=${TMPDIR:-/tmp}/ringphase
mkdir -p $dir
iverilog -g2012 -DCOCO_PALETTE_HEX='"../../src/video/coco_palette.hex"' -DCOCO_FONT_HEX='"../../src/video/coco_font.hex"' \
	-DCOCO_ARTIFACT_HEX='"../../src/video/coco_artifact.hex"' -o $dir/tb.vvp tb.v \
	../../src/video/coco_vdg.v ../../src/video/coco_vtiming.v ../../src/video/coco_scaler.v
for s in $seeds; do
	vvp -n $dir/tb.vvp +frames=$frames +seed=$s | grep -v "\$finish"
done
