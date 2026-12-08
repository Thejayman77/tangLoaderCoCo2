#!/bin/zsh
# Equivalence test of src/cpu/mc6809i_en.v against upstream/mc6809/mc6809i.v.
# Also runs tb_nmi.v, the NMI start-up regression for the converted CPU.
# Usage: zsh sim/cpu_equiv/run.sh [cycles] [seeds...]
# Exits non-zero on any failure.
set -e -o pipefail
cd "${0:A:h}"
root=../..
out=${TMPDIR:-/tmp}/cpu_equiv.vvp
iverilog -g2005 -o $out tb.v $root/upstream/mc6809/mc6809i.v $root/src/cpu/mc6809i_en.v
nmi=${TMPDIR:-/tmp}/cpu_nmi.vvp
iverilog -g2005 -o $nmi tb_nmi.v $root/src/cpu/mc6809i_en.v
vvp -n $nmi | grep -v "\$finish"
cycles=${1:-200000}
(( $# )) && shift
seeds=($@)
(( $#seeds )) || seeds=(1 2 3 4 5)
for s in $seeds; do [[ $s == <-> ]] || { echo "bad seed: $s"; exit 1; }; done
for s in $seeds; do vvp -n $out +seed=$s +cycles=$cycles | grep -v "^VCD\|\$finish"; done
