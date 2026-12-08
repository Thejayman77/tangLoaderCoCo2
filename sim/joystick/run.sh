#!/bin/zsh
# src/coco_joy.v against sim/joystick/tb.v (docs/SOUND_JOYSTICK.md).
# Usage: zsh sim/joystick/run.sh. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/joystick
mkdir -p $dir
iverilog -g2012 -o $dir/tb.vvp tb.v ../../src/coco_joy.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
