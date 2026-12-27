#!/bin/bash
# run_yosys.sh - open-source check that needs no licensed library:
#   1. synthesise each design to generic gates with Yosys and count them
#   2. run the gate-level testbench on each resulting netlist (zero delay)
# Generic gate counts compare the designs with each other. They are not silicon area.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
[ -f build/vectors.txt ] || python3 model/crc_golden.py --out build/vectors.txt

for D in base a b; do
    U=$(echo $D | tr a-z A-Z)
    (
      yosys -q -l build/yosys_$D.log -p "read_verilog rtl/crc_accel.v;
          synth -flatten -top crc_accel_$D;
          abc -g AND,NAND,OR,NOR,XOR,XNOR,MUX; opt_clean; check -assert;
          select -assert-none t:\$_DLATCH*;
          tee -o build/stat_$D.txt stat; tee -o build/depth_$D.txt ltp -noff;
          write_verilog -noattr build/netlist_$D.v"
      iverilog -g2005 -DDESIGN_$U -o build/gate_$D tb/tb_crc_gate.v build/netlist_$D.v
      vvp -n build/gate_$D +VEC=build/vectors.txt +GAPS > build/gate_$D.log
    ) &
done
wait

fail=0
printf '%-6s %-12s %-10s %-6s %s\n' design logic_gates flip_flops depth netlist_simulation
for D in base a b; do
    read -r G F < <(awk '$1 ~ /^\$_/ {if ($1 ~ /DFF/) f+=$2; else g+=$2} END {print g, f}' build/stat_$D.txt)
    L=$(sed -n 's/.*(length=\([0-9]*\)).*/\1/p' build/depth_$D.txt)
    R=$(grep "RESULT" build/gate_$D.log || echo "RESULT: no result")
    printf '%-6s %-12s %-10s %-6s %s\n' $D "$G" "$F" "$L" "$R"
    [[ "$R" == *PASS* ]] || fail=1
done
exit $fail
