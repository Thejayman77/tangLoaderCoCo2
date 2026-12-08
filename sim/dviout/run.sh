#!/bin/zsh
# The picture at the DVI transmitter's inputs (sim/dviout/tb.v): coco_scaler,
# ../tangLoader's tl_osd and coco_dviout. Exits non-zero on failure.
set -e -o pipefail
ROOT=${0:A:h:h:h}
TL=${TANGLOADER:-$ROOT/../tangLoader}
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/dviout
mkdir -p $dir
iverilog -g2012 -DCOCO_PALETTE_HEX=\"$ROOT/src/video/coco_palette.hex\" -DTL_FONT_HEX=\"${TL:A}/fabric/osd/font8x16.hex\" \
	-o $dir/tb.vvp tb.v $ROOT/src/video/coco_scaler.v $ROOT/src/video/coco_dviout.v ${TL:A}/fabric/osd/tl_osd.v
vvp -n $dir/tb.vvp | grep -v "\$finish" | grep -v "^WARNING.*readmemh"
