#!/bin/zsh
# The keyboard matrix (src/coco_kbd.v) against its expected table
# (sim/keyboard/tb.v). Usage: zsh sim/keyboard/run.sh. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/keyboard
mkdir -p $dir
iverilog -g2012 -o $dir/tb.vvp tb.v ../../src/coco_kbd.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
