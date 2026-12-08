#!/bin/zsh
# src/coco_sound.v against sim/sound/tb.v (docs/SOUND_JOYSTICK.md).
# Usage: zsh sim/sound/run.sh. Exits non-zero on failure.
set -e -o pipefail
cd "${0:A:h}"
dir=${TMPDIR:-/tmp}/sound
mkdir -p $dir
iverilog -g2012 -o $dir/tb.vvp tb.v ../../src/coco_sound.v
vvp -n $dir/tb.vvp | grep -v "\$finish"
