#!/bin/bash
# The T65 CPU (VHDL) as Verilog for Verilator: GHDL's synthesis.
#   tools/t65_verilog.sh out.v
set -e
R=$(cd "$(dirname "$0")/../rtl" && pwd)
OUT=$(realpath -m "$1")
W=$(mktemp -d)
cd "$W"
GHDL=${GHDL:-$(command -v ghdl-mcode || command -v ghdl)}
for f in T65_Pack T65_ALU T65_MCode T65; do
	$GHDL -a --std=08 -fsynopsys -frelaxed "$R/T65/$f.vhd"
done
# (nes.v names the ports in lower case, as VHDL allows: the same here)
{ echo '`begin_keywords "1364-2005"'; $GHDL --synth --std=08 -fsynopsys -frelaxed --out=verilog T65; echo '`end_keywords'; } |
	sed -E 's/\b(Mode|Res_n|Enable|Clk|Rdy)\b/\L\1/g' > "$OUT"
rm -rf "$W"
echo "$OUT: $(wc -l < "$OUT") lines"
