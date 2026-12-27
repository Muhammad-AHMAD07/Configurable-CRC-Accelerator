# Gate-level simulation

Gate-level simulation runs the same tests on the synthesised netlist instead of the RTL, to confirm that synthesis did not change the behaviour.

`tb/tb_crc_gate.v` runs the same tests as `tb/tb_crc.v`, with two differences:

- It samples outputs 4 ns after the clock edge instead of 1 ns, so real gate delays have settled. The simulation clock period is 10 ns.
- With `+define+SDF` it loads the cell delays that Genus wrote.

## With open-source tools

```bash
bash scripts/run_yosys.sh
```

This synthesises all three designs to generic gates and simulates each netlist with zero delay. No licensed files are needed.

## With Cadence tools and the 65 nm library

1. Synthesise the design as described in the [README](../README.md#65-nm-synthesis). This writes `syn/Netlist/crc_accel_a_map.v` and `syn/out/crc_accel_a_map.sdf`.
2. Open `syn/RPT/crc_accel_a_timing.rpt`. The slack must be positive, and the path must not be reported as `UNCONSTRAINED`.
3. Run without delays first, then with them:

```bash
export CELLS=/path/to/verilog/cell_models.v
bash scripts/run_gls.sh a nosdf     # zero delay: is the logic right?
bash scripts/run_gls.sh a           # with SDF delays: does it meet timing?
```

Use `base` or `b` for the other designs. A good run prints `RESULT: PASS` and `Timing violations: 0`.

| Symptom | Likely cause |
|---|---|
| Unresolved module for a cell name | `CELLS` points to the wrong file |
| SDF instance not found | The testbench module must stay `tb_crc` and the instance `dut` |
| Mismatches only with SDF | Negative slack: use a longer period in `syn/constraint.sdc` |
| All outputs are `x` | Reset was not applied, or the cell models did not load |

The netlist, SDF and cell models come from a licensed library. `.gitignore` keeps them out of the repository.
