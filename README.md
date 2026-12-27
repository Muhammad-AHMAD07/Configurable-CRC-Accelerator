# Configurable CRC Accelerator

A CRC-8 / CRC-16 / CRC-32 hardware accelerator in Verilog that processes one byte per clock. The project asks one question: **if a chip needs several CRC standards, is one configurable engine better than a separate circuit for each?**

To answer it, the repository holds three designs with identical ports, one testbench that checks all of them, and a Python reference model.

| Design | Top module | Idea | Polynomials |
|---|---|---|---|
| Baseline | `crc_accel_base` | Four fixed CRC cores and an output mux | 4 fixed |
| Design A | `crc_accel_a` | One shared 32-bit engine, polynomial is an input | Any, set at run time |
| Design B | `crc_accel_b` | One shared 32-bit engine, polynomials hard-wired | 4 fixed |

## Architecture

```mermaid
flowchart LR
    data["data[7:0]"] --> IN["Input stage<br/>optional bit reversal"]
    IN --> ENG["CRC engine<br/>8 LFSR steps per clock<br/>(Baseline, A or B)"]
    cfg["mode, poly, init_val"] --> ENG
    ctl["init, valid"] --> ENG
    ENG --> OUT["Output stage<br/>align, reflect, XOR, mask"]
    ocfg["mode, refout, xor_out"] --> OUT
    OUT --> crc["crc[31:0]"]
    last["last"] --> CT["Control<br/>1 flip-flop"] --> cv["crc_valid"]
```

Only the engine differs between the three designs. Narrow CRCs sit in the top bits of the 32-bit register, so the feedback bit is always bit 31 and one engine serves every width. [docs/architecture.md](docs/architecture.md) explains each module.

![Simulated waveform of a CRC-32 calculation](docs/images/waveform.svg)

The result is ready one clock after the last byte, and messages can follow each other with no idle cycle.

## Supported standards

| Standard | `mode` | Polynomial | Init | Reflect in/out | Final XOR | CRC of `123456789` |
|---|---|---|---|---|---|---|
| CRC-8 | 0 | `0x07` | `0x00` | no | `0x00` | `0xF4` |
| CRC-16/XMODEM | 1 | `0x1021` | `0x0000` | no | `0x0000` | `0x31C3` |
| CRC-16/CCITT-FALSE | 1 | `0x1021` | `0xFFFF` | no | `0x0000` | `0x29B1` |
| CRC-16/MODBUS | 3 | `0x8005` | `0xFFFF` | yes | `0x0000` | `0x4B37` |
| CRC-32/MPEG-2 | 2 | `0x04C11DB7` | `0xFFFFFFFF` | no | `0x00000000` | `0x0376E6E7` |
| CRC-32 (Ethernet) | 2 | `0x04C11DB7` | `0xFFFFFFFF` | yes | `0xFFFFFFFF` | `0xCBF43926` |

Design A also accepts any other 8, 16 or 32-bit polynomial.

## Run it

You need Python 3 and [Icarus Verilog](https://steveicarus.github.io/iverilog/). On Ubuntu or WSL:

```bash
sudo apt install iverilog yosys gtkwave
bash scripts/run_sim.sh          # simulate all three designs
bash scripts/run_yosys.sh        # synthesise to generic gates and simulate the netlists
```

To look at waveforms after `run_sim.sh`:

```bash
vvp -n build/sim_A +VEC=vectors/vectors.txt +MAX=50 +VCD
gtkwave crc.vcd
```

## Verification

| Check | Baseline | Design A | Design B |
|---|---|---|---|
| 12,138 vectors with random idle cycles | 0 mismatches | 0 mismatches | 0 mismatches |
| Longer run, 60,138 vectors (`run_sim.sh 10000`) | 0 mismatches | 0 mismatches | 0 mismatches |
| 500 random polynomials | not applicable | 0 mismatches | not applicable |
| Reset in the middle of a message | pass | pass | pass |
| Single-bit errors detected | 72 of 72 | 72 of 72 | 72 of 72 |
| Same 12,138 vectors on the Yosys netlist | 0 mismatches | 0 mismatches | 0 mismatches |

Expected values come from a bit-by-bit Python model, which is itself checked against the published check values and `zlib.crc32`. GitHub Actions repeats these checks, except the longer run, on every push.

## Comparison

Generic gate counts from Yosys 0.33, produced by `scripts/run_yosys.sh`:

| Design | Logic gates | Flip-flops | Logic depth (gates) |
|---|---|---|---|
| Baseline | 697 | 73 | 22 |
| Design A | 925 | 33 | 31 |
| Design B | 612 | 33 | 34 |

- **Design B** uses the fewest gates and less than half the baseline's flip-flops, so sharing saves hardware when the polynomials are known in advance.
- **Design A** needs about 50% more logic gates than Design B. That is the price of accepting any polynomial.
- **The baseline** has the shortest logic path, so separate cores are the likely choice when clock speed matters most.

These are technology-independent counts in which every gate weighs the same. They are not silicon area or timing, and other Yosys versions may give slightly different numbers. Scripts for the TSMC 65 nm flow are included, but no 65 nm results are published here.

## Repository layout

| Path | Contents |
|---|---|
| `rtl/crc_accel.v` | All three designs (Verilog-2001) |
| `tb/` | Self-checking testbenches for RTL and gate-level simulation |
| `model/crc_golden.py` | Python reference model and test-vector generator |
| `vectors/` | Generated test vectors |
| `scripts/` | Simulation, Yosys and gate-level run scripts |
| `syn/` | Cadence Genus script and timing constraints |
| `pnr/` | Cadence Innovus corner setup and pin placement for Design A |
| `docs/` | Architecture notes and gate-level simulation guide |

## 65 nm synthesis

`syn/synth.tcl` needs Cadence Genus and a licensed copy of the TSMC 65 nm library, neither of which is included:

```bash
cd syn
export TSMC_LIB_DIR=/path/to/nldm/library
TOP=crc_accel_a genus -legacy_ui -f synth.tcl
```

Use `TOP=crc_accel_base` or `TOP=crc_accel_b` for the other designs. For simulating the resulting netlist, see [docs/gate-level-simulation.md](docs/gate-level-simulation.md).

## Team

Muhammad Ahmad, Miral Irfan and Malaika Asghar. VLSI Design course project, Department of Computer Engineering, UET Taxila.
