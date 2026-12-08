#!/bin/zsh
# coco_load: the core's side of a launch (sim/load/tb.v). Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/load
mkdir -p $dir
iverilog -g2012 -o $dir/tb.vvp tb.v ../../src/coco_load.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
