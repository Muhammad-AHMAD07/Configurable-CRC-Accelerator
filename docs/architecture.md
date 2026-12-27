# Architecture and verification

How the three CRC designs work, module by module, and how they are checked. File names refer to `rtl/`, `model/` and `tb/`.

## 1. Background

### 1.1 What a CRC actually computes

The message is treated as a long binary polynomial and **divided by a generator polynomial G(x)** using modulo-2 arithmetic. In modulo-2, addition and subtraction are both just **XOR** (no carries). The **remainder** of that division is the CRC.

Example: the CRC-8 polynomial `0x07` means G(x) = x⁸ + x² + x + 1. (The top x⁸ term is always 1, so it is not written in the hex value.)

### 1.2 How hardware does the division: the LFSR

In hardware, the division is done by a **Linear Feedback Shift Register (LFSR)**. For each data bit:

1. **Feedback bit** `fb = (top bit of register) XOR (data bit)`.
2. **Shift** the register left by one.
3. **If `fb = 1`, XOR the polynomial into the register** ("subtract" G(x)).

Repeat this for every bit of the message. What is left in the register is the remainder.

**Worked example (CRC-8, poly 0x07, init 0x00, one byte '1' = 0x31 = 0011 0001):**

| Data bit (MSB first) | fb | Register after step |
|---|---|---|
| start | | 0000 0000 |
| 0 | 0 | 0000 0000 |
| 0 | 0 | 0000 0000 |
| 1 | 1 | 0000 0111 (shift, then XOR 0x07) |
| 1 | 1 | 0000 1001 |
| 0 | 0 | 0001 0010 |
| 0 | 0 | 0010 0100 |
| 0 | 0 | 0100 1000 |
| 1 | 1 | 1001 0111 = **0x97** |

So CRC-8 of the single byte "1" is 0x97. This is exactly what the code does, 8 times per clock.

### 1.3 The six settings that define a CRC

"CRC-16" is not one thing. A CRC is fully defined by **six parameters** (the Rocksoft/RevEng model), and they map directly to the ports of our design:

| Parameter | Meaning | Port in our design |
|---|---|---|
| Width | 8, 16 or 32 bits | `mode` |
| Polynomial | the divisor G(x) | `poly` (Design A) or fixed by `mode` (Baseline, B) |
| Init | starting value of the register | `init_val` |
| RefIn | reverse the bits of each input byte first (for LSB-first standards like Ethernet/Modbus) | `refin` |
| RefOut | reverse the bits of the final result | `refout` |
| XorOut | value XORed with the final result | `xor_out` |

### 1.4 The six target configurations

The "check value" is the CRC of the ASCII text `"123456789"`. It is the standard way to prove a CRC implementation is correct.

| Name | Width | Poly | Init | RefIn/RefOut | XorOut | Check | `mode` |
|---|---|---|---|---|---|---|---|
| CRC-8 | 8 | 0x07 | 0x00 | no/no | 0x00 | 0xF4 | 0 |
| CRC-16/XMODEM | 16 | 0x1021 | 0x0000 | no/no | 0x0000 | 0x31C3 | 1 |
| CRC-16/CCITT-FALSE | 16 | 0x1021 | 0xFFFF | no/no | 0x0000 | 0x29B1 | 1 |
| CRC-16/MODBUS | 16 | 0x8005 | 0xFFFF | yes/yes | 0x0000 | 0x4B37 | 3 |
| CRC-32/MPEG-2 | 32 | 0x04C11DB7 | 0xFFFFFFFF | no/no | 0x00000000 | 0x0376E6E7 | 2 |
| CRC-32 (Ethernet) | 32 | 0x04C11DB7 | 0xFFFFFFFF | yes/yes | 0xFFFFFFFF | 0xCBF43926 | 2 |

MODBUS uses polynomial 0x8005 rather than 0x1021, so the baseline has **four** fixed cores and `mode = 3` selects 0x8005.


## 2. Overall architecture

Every one of the three designs has the **same four-stage structure** and **identical top-level ports** (this is the "fair-comparison rule": same interface, same constraints, only the engine differs).

```
                 refin                mode, poly, init_val           mode, refout, xor_out
                   |                          |                               |
  data[7:0] --> [crc_in_stage] --d[7:0]--> [ ENGINE ] --state[31:0]--> [crc_out_stage] --> crc[31:0]
                (bit-reverse              (base / shared A / shared B)   (align, reflect,
                 if refin)                 contains crc_step8              XOR, mask)
                                           + register
  init, valid -------------------------------^

  last -------> [crc_ctrl] (1 flip-flop) ---------------------------------------------> crc_valid
```

- **Input stage**: optionally reverses the bits of the incoming byte.
- **Engine**: holds the CRC register and processes **one byte (8 bits) per clock** using `crc_step8`.
- **Output stage**: converts the internal register into the final CRC (alignment, reflection, final XOR, masking).
- **Control**: makes `crc_valid` go high one clock after the last byte.

The only thing that changes between Baseline, A and B is the **engine** in the middle.

### 2.1 Top-level ports (same for all three designs)

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `clk` | in | 1 | Clock. Everything updates on the rising edge. |
| `rst_n` | in | 1 | Asynchronous, **active-low** reset (0 = reset). Clears all registers. |
| `mode` | in | 2 | 0 = CRC-8, 1 = CRC-16 (0x1021), 2 = CRC-32, 3 = CRC-16 (0x8005). |
| `poly` | in | 32 | Polynomial, right-aligned. **Used only by Design A**; Baseline and B ignore it. |
| `init_val` | in | 32 | Starting value of the CRC register. |
| `xor_out` | in | 32 | Final XOR value. |
| `refin` | in | 1 | 1 = reverse each input byte. |
| `refout` | in | 1 | 1 = reverse the final CRC. |
| `init` | in | 1 | 1 on the **first** cycle of a new message: load `init_val`. |
| `valid` | in | 1 | 1 = there is a data byte on `data` this cycle. |
| `last` | in | 1 | 1 together with the **final** byte of the message. |
| `data` | in | 8 | The data byte. |
| `crc` | out | 32 | The CRC result (right-aligned, unused upper bits are 0). |
| `crc_valid` | out | 1 | High for one clock when `crc` holds the finished result. |

### 2.2 The handshake protocol (how you feed a message)

- **Throughput:** 8 bits per clock (one byte per cycle).
- **Latency:** the result is ready **1 clock after** the last byte.
- `init` can be high **in the same cycle** as the first byte, so messages can run back-to-back with no idle cycle.
- `valid = 0` cycles (gaps) are allowed in the middle of a message; the register just holds.
- An **empty message** is `init = 1` and `last = 1` with `valid = 0`: the result is then just the processed init value.
- The config inputs (`mode`, `poly`, `init_val`, `xor_out`, `refin`, `refout`) must stay stable from `init` until `crc_valid`.

Timing example (3-byte message B0, B1, B2):

```
clk       _|‾|_|‾|_|‾|_|‾|_|‾|_
init      __|‾‾‾|______________
valid     __|‾‾‾‾‾‾‾‾‾‾‾|______
last      __________|‾‾‾|______
data        B0  B1  B2
crc_valid ______________|‾‾‾|__   <- crc is the final CRC in this cycle
```


## 3. Module-by-module explanation (`crc_accel.v`)

The file has 7 building-block modules and 3 top-level designs. All plain Verilog-2001, one clock, async active-low reset, no latches.

### Module 1: `crc_step8` (the heart of the design)

**Purpose:** Pure **combinational** logic that does 8 LFSR steps at once (one full byte), so the design processes a byte per clock instead of a bit per clock.

**Parameter:** `W` = register width (8, 16 or 32).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `s` | in | W | current register value |
| `d` | in | 8 | data byte (already reflected if needed) |
| `p` | in | W | polynomial |
| `r` | out | W | register value after processing the 8 bits |

**Internal logic:** A Verilog `function step8` with a `for` loop from bit 7 down to bit 0 (MSB first):

```verilog
fb = t[W-1] ^ d_in[i];                      // feedback bit
t  = {t[W-2:0], 1'b0} ^ ({W{fb}} & p_in);   // shift left, AND-switch, XOR
```

- `{t[W-2:0], 1'b0}` = shift left by 1.
- `{W{fb}}` = copy `fb` W times (all 1s or all 0s).
- `{W{fb}} & p_in` = "polynomial if fb is 1, else zero". This **AND gate acts as a switch**, so no `if` is needed.
- XOR it into the register. This is exactly steps 1-3 of section 1.2.

The `for` loop is **not** a loop in hardware. Synthesis **unrolls** it into 8 chained layers of AND/XOR gates. It is one big combinational XOR network. And when `p` is a **constant** (Baseline and Design B), the synthesis tool deletes every AND/XOR where the polynomial bit is 0, so the logic shrinks a lot. When `p` is a port (Design A), all those AND gates must stay. This is the key area trade-off of the project.

### Module 2: `crc_in_stage` (input reflection)

**Purpose:** If `refin = 1`, reverse the bit order of the incoming byte (bit 0 ↔ bit 7, etc.). Needed for LSB-first standards (Ethernet CRC-32, MODBUS).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `data` | in | 8 | raw byte |
| `refin` | in | 1 | reflect enable |
| `d` | out | 8 | byte sent to the engine |

**Logic:** a `generate` loop wires `data_rev[g] = data[7-g]` (just crossed wires, zero gates), then a 2:1 mux: `d = refin ? data_rev : data` (8 mux cells).

### Module 3: `crc_out_stage` (final result formatting)

**Purpose:** Convert the internal 32-bit **left-aligned** register into the final, right-aligned CRC.

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `state` | in | 32 | left-aligned CRC register from the engine |
| `mode` | in | 2 | selects width 8/16/32 |
| `refout` | in | 1 | reflect the result |
| `xor_out` | in | 32 | final XOR value |
| `crc` | out | 32 | final CRC, right-aligned |

**Why left-aligned?** All engines keep the CRC in the **top** bits of a 32-bit register (CRC-8 in bits [31:24], CRC-16 in [31:16], CRC-32 in [31:0]). This way the "top bit" used for feedback is always bit 31, whatever the width, so one engine works for all widths.

**Logic:**
1. **No reflection:** shift the active bits down: CRC-8 → `{24'b0, state[31:24]}`, CRC-16 → `{16'b0, state[31:16]}`, CRC-32 → `state`.
2. **With reflection:** reverse all 32 bits (`state_rev[g] = state[31-g]`). The unused lower bits of the register are always 0, so reversing all 32 bits puts the reversed n-bit CRC **exactly** into bits [n-1:0]. No extra shifting needed.
3. XOR with `xor_out`, then AND with a **mask** (0xFF, 0xFFFF or 0xFFFFFFFF) so unused upper bits are 0.

`crc = ((refout ? state_rev : right) ^ xor_out) & mask;`

### Module 4: `crc_fixed_core` (building block of the Baseline)

**Purpose:** One dedicated CRC of a single width with a **constant** polynomial.

**Parameters:** `W` (width), `POLY` (constant polynomial).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `clk`, `rst_n` | in | 1 | clock, async reset |
| `init` | in | 1 | load init value (only when this core is selected) |
| `en` | in | 1 | process a byte (only when this core is selected) |
| `init_val` | in | W | starting value |
| `d` | in | 8 | data byte |
| `state` | out | W | the CRC register (a W-bit flip-flop bank) |

**Logic:**
- `base = init ? init_val : state;` chooses the starting point for this cycle. This is what lets `init` and the first byte happen in the **same** clock.
- `crc_step8` computes `nxt` from `base`, the byte and the constant `POLY`.
- The always block: on reset, clear to 0. Otherwise, **only if `init | en`**, update: `state <= en ? nxt : base`. If neither, the flops hold their value (no toggling → low power; Genus can insert clock gating here).

### Module 5: `crc_engine_base` (Baseline engine)

**Purpose:** Four `crc_fixed_core` instances plus a mux:

| Instance | Width | Poly | Selected when |
|---|---|---|---|
| `u_crc8` | 8 | 0x07 | mode = 0 |
| `u_crc16a` | 16 | 0x1021 | mode = 1 |
| `u_crc32` | 32 | 0x04C11DB7 | mode = 2 |
| `u_crc16b` | 16 | 0x8005 | mode = 3 |

**Logic:**
- Decode `mode` into four select signals `s8, s16a, s32, s16b`.
- Each core gets `init & sel` and `en & sel`, so **only the selected core is active**; the other three hold still and burn almost no dynamic power.
- The output is **re-packed left-aligned** (`{c8, 24'b0}`, `{c16a, 16'b0}`, ...) so the same `crc_out_stage` can be reused by all designs.

**Trade-off:** the simplest logic (constant polynomials), but it has 8+16+32+16 = **72 flip-flops** and four separate XOR networks.

### Module 6: `crc_engine_shared` (Design A and Design B)

**Purpose:** **One** 32-bit register and **one** `crc_step8` shared by all widths. The parameter `PROG` chooses the flavour:
- `PROG = 1` → **Design A** (programmable polynomial from the `poly` port).
- `PROG = 0` → **Design B** (four constant polynomials selected by `mode`).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `clk`, `rst_n`, `init`, `en`, `mode`, `d` | in | | as before |
| `poly` | in | 32 | right-aligned polynomial (used only if PROG = 1) |
| `init_val` | in | 32 | right-aligned init value |
| `state` | out | 32 | left-aligned register |

**Internal logic, step by step:**

1. **Left-aligned constants** (for Design B): `P8 = 0x07000000`, `P16A = 0x10210000`, `P32 = 0x04C11DB7`, `P16B = 0x80050000`.
2. **`poly_prog`** (Design A): left-aligns the `poly` input by width using simple bit-select muxes (`{poly[7:0], 24'b0}` etc.), which is cheaper than a barrel shifter.
3. **`poly_fix`** (Design B): picks one of the four constants by `mode`.
4. **`poly_l = (PROG != 0) ? poly_prog : poly_fix;`**. Because `PROG` is a parameter, this choice is made at **elaboration** time; the unused branch disappears completely. In Design B, each bit of `poly_l` becomes a tiny function of the two `mode` bits only, and bits that are 0 in all four polynomials vanish.
5. **`init_l`**: left-aligns `init_val` the same way.
6. **`base = init ? init_l : state_q;`** then `crc_step8` (W = 32) computes `nxt`, and `d_next = en ? nxt : base`.
7. **Segmented register for low power.** The 32-bit register is split into three groups with separate enables:

| Bits | Updated when | Used by |
|---|---|---|
| [31:24] | `init` or `en` | all widths |
| [23:16] | `init` or (`en` and `act16`) | CRC-16 and CRC-32 |
| [15:0] | `init` or (`en` and `act32`) | CRC-32 only |

`act16 = (mode != 0)`, `act32 = (mode == 2)`. In CRC-8 mode, 24 flops never toggle; in CRC-16 mode, 16 flops never toggle. On `init` all segments are loaded (unused ones get 0). Genus can turn each enable group into one **integrated clock-gating (ICG) cell**, saving power. Functionally this changes nothing, because the unused low bits would stay 0 anyway.

**Design A vs Design B in one line:** A has an AND "switch" on every polynomial bit (any polynomial works, more gates); B has fixed taps (only the 4 standards work, fewer gates). Both have only **32 flip-flops** versus 72 in the baseline.

### Module 7: `crc_ctrl` (control)

**Purpose:** Generate `crc_valid`.

**Logic:** a single flip-flop: `crc_valid <= last;`. So `crc_valid` is a copy of `last` delayed by one clock, which is exactly when the register holds the final CRC. Latency = 1 cycle, throughput = 8 bits/clock.

### Top-level designs: `crc_accel_base`, `crc_accel_a`, `crc_accel_b`

Each top module simply **wires the four stages together**:

```verilog
crc_in_stage   u_in  (.data(data), .refin(refin), .d(d));
<ENGINE>       u_eng (.clk, .rst_n, .init(init), .en(valid), .mode, ... .d(d), .state(st));
crc_out_stage  u_out (.state(st), .mode, .refout, .xor_out, .crc(crc));
crc_ctrl       u_ctl (.clk, .rst_n, .last(last), .crc_valid(crc_valid));
```

| Top | Engine used |
|---|---|
| `crc_accel_base` | `crc_engine_base` |
| `crc_accel_a` | `crc_engine_shared #(.PROG(1))` |
| `crc_accel_b` | `crc_engine_shared #(.PROG(0))` |

Note that `valid` on the top is connected to `en` inside the engine. Each top is synthesised **separately** in Genus.

### Module hierarchy tree

```
crc_accel_base                crc_accel_a / crc_accel_b
├── crc_in_stage              ├── crc_in_stage
├── crc_engine_base           ├── crc_engine_shared (PROG = 1 / 0)
│   ├── crc_fixed_core (8)    │   └── crc_step8 (W = 32)
│   │   └── crc_step8         ├── crc_out_stage
│   ├── crc_fixed_core (16a)  └── crc_ctrl
│   │   └── crc_step8
│   ├── crc_fixed_core (32)
│   │   └── crc_step8
│   └── crc_fixed_core (16b)
│       └── crc_step8
├── crc_out_stage
└── crc_ctrl
```


## 4. Data flow and control flow, cycle by cycle

Take CRC-32 Ethernet on Design A, message "123456789":

1. **Setup:** `mode = 2`, `poly = 0x04C11DB7`, `init_val = 0xFFFFFFFF`, `xor_out = 0xFFFFFFFF`, `refin = refout = 1`.
2. **Cycle 1:** `init = 1`, `valid = 1`, `data = '1'`. Input stage reverses the byte. Engine: `base = init_l = 0xFFFFFFFF` (because init), `crc_step8` processes 8 bits, and on the clock edge the register stores the result.
3. **Cycles 2-8:** `init = 0`, `valid = 1`, bytes '2'...'8'. Each cycle `base = state_q`, one byte processed per edge.
4. **Cycle 9:** `valid = 1`, `last = 1`, byte '9'. Register updated; `crc_ctrl` stores `last = 1`.
5. **Cycle 10:** `crc_valid = 1`. The output stage (combinational) reverses the 32 bits, XORs with 0xFFFFFFFF → `crc = 0xCBF43926`, the published check value.

Control is very simple: there is **no FSM**. `init` chooses the start value, `valid` enables the update, `last` is delayed one clock to become `crc_valid`.


## 5. The golden model: `crc_golden.py`

Before trusting the hardware, we need trusted correct answers. The Python file provides them.

### 5.1 `CONFIGS` and `MODE_WIDTH`
A dictionary of the six target CRCs (width, poly, init, refin, refout, xorout, check value, mode). `MODE_WIDTH` maps mode → width (0→8, 1→16, 2→32, 3→16).

### 5.2 `reflect(value, nbits)`
Reverses the lowest `nbits` bits. Used for refin/refout.

### 5.3 `crc_reference(...)`: the textbook model
Plain bit-by-bit long division exactly as on paper (section 1.2): reflect input if needed, feed bits MSB-first, feedback = top bit XOR data bit, shift, XOR poly if feedback is 1. At the end reflect if `refout` and XOR with `xorout`. It knows nothing about the hardware's internal tricks, so it is an **independent** reference.

### 5.4 `crc_hw_model(...)` and `hw_step8(...)`: the hardware twin
A bit-exact copy of what the RTL does: left-align poly and init into 32 bits, do 8 steps per byte on the 32-bit register, then do the output stage (32-bit reflection trick or shift down, XOR, mask). Comparing this with `crc_reference` proves the **hardware algorithm** (left alignment, 32-bit reflection) is mathematically right **before** any Verilog is simulated. It catches alignment/reflection bugs early.

### 5.5 `self_test()`: three independent checks
1. Both models give the **published check values** for "123456789" for all 6 configs.
2. `crc_reference` matches Python's built-in **`zlib.crc32`** (a library that real software uses) on 2000 random messages. This is a third, fully independent check.
3. `crc_reference == crc_hw_model` on 2000 random messages × 6 configs.

If anything fails, `assert` stops the script.

### 5.6 Test-vector generation
- `directed_messages()`: hand-picked tricky cases: empty message, single 0x00 and 0xFF, all zeros, all ones, 0xAA/0x55 patterns, **walking ones** (each single bit), counting bytes, and a 300-byte message.
- `write_vectors()`: for each of the 6 configs, directed messages + 2000 random messages (1-40 bytes). Computes the expected CRC with `crc_reference`, then **shuffles** all lines so the testbench switches between modes in every possible order (this tests that mode switching between messages works). Writes `vectors.txt`.
- With `--randpoly 500` (the default), it also writes `vectors_randpoly.txt`: random widths, random **odd** polynomials, random init/xor/reflection. Only Design A can pass these.

**Vector file format** (hex):
```
mode poly init xorout refin refout length expected
b0 b1 b2 ...          <- data bytes (line omitted if length = 0)
```
Example: `0 00000007 00000000 00000000 0 0 4 000000ce` then `7c cf c9 81` means CRC-8 of those 4 bytes must be 0xCE.


## 6. The testbench: `tb_crc.v`

A **self-checking** testbench: it decides PASS/FAIL itself, with no need to read waveforms.

### 6.1 Choosing the design
Compile-time defines pick the DUT (Device Under Test): `-DDESIGN_BASE` → `crc_accel_base`, `-DDESIGN_B` → `crc_accel_b`, otherwise `crc_accel_a`. The same testbench tests all three (fair comparison again).

### 6.2 Plusargs (run-time options)
| Plusarg | Effect |
|---|---|
| `+VEC=file` | which vector file to read, e.g. `vectors/vectors.txt` |
| `+GAPS` | insert random idle cycles (`valid = 0`) inside messages |
| `+VCD` | dump `crc.vcd` waveform (for GTKWave or Genus power analysis) |
| `+MAX=n` | stop after n vectors (quick runs) |

### 6.3 Clock and timing
`always #5 clk = ~clk;` → 10 ns period (100 MHz) in simulation. The task `tick` waits for the rising edge and then **1 ns more** before changing inputs. This avoids race conditions between the testbench and the DUT flip-flops.

### 6.4 Tasks
- **`set_cfg`**: sets mode, poly, init_val, xor_out, refin, refout.
- **`run_msg(len)`**: drives one message using the real protocol: `init = 1` with the first byte, `valid = 1` for every byte, `last = 1` on the final byte; empty message = `init + last` only. With `+GAPS`, it randomly inserts idle cycles (about 1 in 8). After the last byte it checks that `crc_valid` is 1 and stores `crc` in `got`.
- **`load_check_string`**: loads "123456789" into the message buffer.

### 6.5 The three test phases
1. **Golden vectors:** reads each vector from the file with `$fscanf`, runs it, compares `got` to the expected value, counts mismatches (prints the first 10).
2. **Reset in the middle of a message:** starts a CRC-32 message, pulls `rst_n` low halfway through, then runs a clean "123456789" and checks the answer is still 0xCBF43926. Proves reset fully clears the state.
3. **Error injection:** flips every single bit of "123456789" (9 bytes × 8 bits = 72 cases) and checks the CRC **changes** every time. Proves the CRC really detects all single-bit errors, which is the whole point of a CRC.

Finally it prints `RESULT: PASS` or `RESULT: FAIL`.

It also fails the run if `crc_valid` rises before the end of a message, or if the vector file is empty.

Gate-level runs use `tb_crc_gate.v`, described in [gate-level-simulation.md](gate-level-simulation.md).
