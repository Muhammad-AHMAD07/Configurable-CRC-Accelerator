#!/bin/bash
# run_gls.sh - gate-level simulation of a Genus netlist with NCVerilog
# Usage:  CELLS=/path/to/cell_models.v bash scripts/run_gls.sh a|b|base [nosdf]
#   nosdf : zero-delay run; without it the Genus SDF delays are back-annotated
# Run syn/synth.tcl for the same design first. The cell models are licensed: never commit them.
set -euo pipefail
cd "$(dirname "$0")/../syn"

case ${1:-a} in
  base) TOP=crc_accel_base; DEF=DESIGN_BASE ;;
  a)    TOP=crc_accel_a;    DEF=DESIGN_A ;;
  b)    TOP=crc_accel_b;    DEF=DESIGN_B ;;
  *)    echo "usage: $0 base|a|b [nosdf]"; exit 1 ;;
esac
NET=Netlist/${TOP}_map.v
SDF=out/${TOP}_map.sdf
[ -f "${CELLS:-}" ] || { echo "ERROR: set CELLS to the Verilog cell-model file"; exit 1; }
[ -f "$NET" ]       || { echo "ERROR: syn/$NET not found, run Genus for $TOP first"; exit 1; }

SDFDEF="+define+SDF"; TAG=""
if [ "${2:-}" = nosdf ]; then SDFDEF=""; TAG="_nosdf"
elif [ ! -f "$SDF" ]; then echo "ERROR: syn/$SDF not found"; exit 1; fi

mkdir -p gls_logs
LOG=gls_logs/${TOP}${TAG}.log
ncverilog +access+r +define+$DEF $SDFDEF +neg_tchk +nowarnTFNPC +nowarnIWFA \
    ../tb/tb_crc_gate.v "$NET" "$CELLS" +VEC=../vectors/vectors.txt +GAPS -l "$LOG" || true

grep -E "SDF back-annotation|No SDF|vectors:|reset mid|error injection|RESULT|ERROR|MISMATCH" "$LOG" || true
VIOL=$(grep -ci 'timing violation' "$LOG" || true)
echo "Timing violations: $VIOL (details in syn/$LOG)"
grep -q "RESULT: PASS" "$LOG" && [ "$VIOL" -eq 0 ]
