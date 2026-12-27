#!/bin/bash
# run_sim.sh - golden model self-test, then RTL simulation of all three designs (Icarus Verilog)
# Usage:  bash scripts/run_sim.sh          2,000 random messages per CRC configuration
#         bash scripts/run_sim.sh 10000    longer run
# Exits non-zero if any design fails. Logs and vectors go to build/.
# Waveform:  vvp -n build/sim_A +VEC=vectors/vectors.txt +MAX=50 +VCD   then   gtkwave crc.vcd
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build

python3 model/crc_golden.py --random "${1:-2000}" --out build/vectors.txt

for D in BASE A B; do
    iverilog -g2005 -Wall -DDESIGN_$D -o build/sim_$D tb/tb_crc.v rtl/crc_accel.v
    vvp -n build/sim_$D +VEC=build/vectors.txt +GAPS > build/sim_$D.log &
done
wait
vvp -n build/sim_A +VEC=build/vectors_randpoly.txt > build/sim_A_randpoly.log

fail=0
for L in sim_BASE sim_A sim_B sim_A_randpoly; do
    echo "===== $L"
    grep -E "vectors:|reset mid|error injection|RESULT|ERROR|FATAL|MISMATCH" build/$L.log || true
    grep -q "RESULT: PASS" build/$L.log || fail=1
done
if [ $fail -ne 0 ]; then echo "SIMULATION FAILED"; exit 1; fi
echo "ALL DESIGNS PASS"
