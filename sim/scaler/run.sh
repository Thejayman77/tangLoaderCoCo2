#!/bin/zsh
# coco_scaler against the area-blend model (sim/scaler/tb.v), every pixel of
# a frame in each picture size, smooth and sharp. Exits non-zero on failure.
set -e -o pipefail
ROOT=${0:A:h:h:h}
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/scaler
mkdir -p $dir
iverilog -g2012 -DCOCO_PALETTE_HEX=\"$ROOT/src/video/coco_palette.hex\" -o $dir/tb.vvp tb.v ../../src/video/coco_scaler.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
