#!/bin/zsh
# Build the core: zsh build.sh  ->  build/impl/pnr/coco2.fs
#   TANGLOADER=dir (default ../tangLoader), BUILD=dir (default build)
# Fails on a tool error, a missing bitstream, or any failing timing endpoint
# (docs/SAM_TIMING.md, "Timing").
set -e
ROOT=${0:A:h}
IDE=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}/IDE
BUILD=${BUILD:-$ROOT/build}
TL=${TANGLOADER:-$ROOT/../tangLoader}
[[ -f $TL/fabric/shell/tl_shell.v ]] || { echo "tangLoader fabric not found at $TL"; exit 1; }
TL=${TL:A}
rm -rf $BUILD && mkdir -p $BUILD
printf '`define TL_FONT_HEX "%s"\n`define COCO_FONT_HEX "%s"\n`define COCO_ARTIFACT_HEX "%s"\n`define COCO_PALETTE_HEX "%s"\n' \
	$TL/fabric/osd/font8x16.hex $ROOT/src/video/coco_font.hex $ROOT/src/video/coco_artifact.hex $ROOT/src/video/coco_palette.hex > $BUILD/defines.v
export DYLD_LIBRARY_PATH=$IDE/lib DYLD_FRAMEWORK_PATH=$IDE/lib
cd $BUILD
# fails (non-zero) on a tool error, a missing bitstream or timing report, or
# any failing setup / hold endpoint in any clock
st=0
$IDE/bin/gw_sh $ROOT/src/coco2.tcl $ROOT $BUILD $TL > gw_sh.log 2>&1 || st=$?
grep -E '^ERROR' gw_sh.log || true
(( st == 0 )) || { echo "FAIL: gw_sh exited $st (see $BUILD/gw_sh.log)"; exit 1; }
FS=$BUILD/impl/pnr/coco2.fs TR=$BUILD/impl/pnr/coco2.tr
[[ -f $FS ]] || { echo "FAIL: no bitstream (see $BUILD/gw_sh.log)"; exit 1; }
[[ -f $TR ]] || { echo "FAIL: no timing report"; exit 1; }
grep -E '^\s*(Logic|Register|BSRAM|SSRAM|CLS)\b' $BUILD/impl/pnr/coco2.rpt.txt 2>/dev/null || true
# "2.4 Total Negative Slack Summary": clock, setup|hold, TNS, endpoints
tns=$(awk '/^2.4 Total Negative Slack Summary/{f=1; next} /^3\. Timing Details/{f=0} f && ($2 == "setup" || $2 == "hold")' $TR)
[[ -n $tns ]] || { echo "FAIL: no slack summary in $TR"; exit 1; }
bad=$(print -r -- "$tns" | awk '$4 != 0')
[[ -z $bad ]] || { echo "FAIL: timing not met"; print -r -- "$bad"; exit 1; }
echo "timing met: $(print -r -- "$tns" | wc -l | tr -d ' ') clock/check pairs, no failing endpoints"
echo "built $FS"
