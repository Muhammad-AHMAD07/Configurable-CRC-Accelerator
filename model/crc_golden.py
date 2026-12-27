#!/usr/bin/env python3
"""
crc_golden.py  -  Python golden (reference) model for the Configurable CRC Accelerator
VLSI Design project, UET Taxila  (Muhammad Ahmad, Miral Irfan, Malaika Asghar)

What this file does
  1. crc_reference()  : textbook bit-by-bit CRC (Rocksoft / RevEng parameter model).
  2. crc_hw_model()   : bit-exact copy of what the RTL does (32-bit left-aligned register,
                        8 unrolled steps per byte, reflect/xor in the output stage).
  3. self_test()      : proves both models give the published check values for "123456789",
                        match zlib.crc32, and match each other on thousands of random messages.
  4. write_vectors()  : writes vectors.txt that the Verilog testbench (tb_crc.v) reads.

Usage
  python3 crc_golden.py                 # self-test, vectors.txt and vectors_randpoly.txt
  python3 crc_golden.py --random 2000   # number of random messages per configuration
  python3 crc_golden.py --randpoly 500  # random-polynomial vectors, Design A only (0 = none)
"""
import argparse
import random
import zlib

# --------------------------------------------------------------------------------------
# 1. The six target configurations (Table 1 of the proposal)
#    mode = the 2-bit value driven on the RTL 'mode' port:
#       0 = CRC-8 (0x07)      1 = CRC-16 (0x1021)
#       2 = CRC-32 (0x04C11DB7)   3 = CRC-16 (0x8005)
# --------------------------------------------------------------------------------------
CONFIGS = {
    #  name                 width  poly        init        refin  refout xorout      check       mode
    "CRC-8":              (8,  0x07,       0x00,       False, False, 0x00,       0xF4,       0),
    "CRC-16/XMODEM":      (16, 0x1021,     0x0000,     False, False, 0x0000,     0x31C3,     1),
    "CRC-16/CCITT-FALSE": (16, 0x1021,     0xFFFF,     False, False, 0x0000,     0x29B1,     1),
    "CRC-16/MODBUS":      (16, 0x8005,     0xFFFF,     True,  True,  0x0000,     0x4B37,     3),
    "CRC-32/MPEG-2":      (32, 0x04C11DB7, 0xFFFFFFFF, False, False, 0x00000000, 0x0376E6E7, 2),
    "CRC-32":             (32, 0x04C11DB7, 0xFFFFFFFF, True,  True,  0xFFFFFFFF, 0xCBF43926, 2),
}
MODE_WIDTH = {0: 8, 1: 16, 2: 32, 3: 16}


def reflect(value, nbits):
    """Reverse the order of the lowest nbits of value (bit 0 <-> bit nbits-1)."""
    out = 0
    for i in range(nbits):
        if value & (1 << i):
            out |= 1 << (nbits - 1 - i)
    return out


# --------------------------------------------------------------------------------------
# 2. Reference model: plain long division, one bit at a time (what you do on paper)
# --------------------------------------------------------------------------------------
def crc_reference(data, width, poly, init, refin, refout, xorout):
    top  = 1 << (width - 1)          # MSB of a width-bit register
    mask = (1 << width) - 1
    reg = init & mask
    for byte in data:
        if refin:
            byte = reflect(byte, 8)  # LSB-first standards (Ethernet, Modbus)
        for i in range(7, -1, -1):   # feed the byte MSB first
            bit = (byte >> i) & 1
            fb = ((reg & top) != 0) ^ bit        # feedback = top bit XOR data bit
            reg = (reg << 1) & mask
            if fb:
                reg ^= poly                       # "subtract" the generator (XOR)
    if refout:
        reg = reflect(reg, width)
    return (reg ^ xorout) & mask


# --------------------------------------------------------------------------------------
# 3. Hardware model: exactly the RTL algorithm (used to catch alignment / reflection bugs)
# --------------------------------------------------------------------------------------
M32 = 0xFFFFFFFF


def hw_step8(state, d, poly_l):
    """One clock of the RTL: 8 unrolled LFSR steps on the 32-bit left-aligned register."""
    r = state
    for i in range(7, -1, -1):
        fb = ((r >> 31) & 1) ^ ((d >> i) & 1)
        r = ((r << 1) & M32) ^ (poly_l if fb else 0)
    return r


def crc_hw_model(data, mode, poly, init, refin, refout, xorout):
    width = MODE_WIDTH[mode]
    sh = 32 - width
    poly_l = (poly << sh) & M32          # left-align polynomial  (0x07 -> 0x07000000)
    state  = (init << sh) & M32          # left-align initial value
    for byte in data:
        d = reflect(byte, 8) if refin else byte   # input stage
        state = hw_step8(state, d, poly_l)        # engine
    # output stage: reflect32 of a left-aligned value = reflected CRC, already right-aligned
    raw = reflect(state, 32) if refout else (state >> sh)
    mask = (1 << width) - 1
    return (raw ^ (xorout & mask)) & mask


# --------------------------------------------------------------------------------------
# 4. Self test
# --------------------------------------------------------------------------------------
def self_test(n_random=2000, seed=1):
    check = b"123456789"
    print("Published check values on \"123456789\":")
    for name, (w, p, i, ri, ro, x, chk, mode) in CONFIGS.items():
        ref = crc_reference(check, w, p, i, ri, ro, x)
        hw = crc_hw_model(check, mode, p, i, ri, ro, x)
        ok = (ref == chk == hw)
        print(f"  {name:20s} expected 0x{chk:0{w//4}X}  ref 0x{ref:0{w//4}X}  "
              f"hw 0x{hw:0{w//4}X}  {'PASS' if ok else 'FAIL'}")
        assert ok, name

    rng = random.Random(seed)
    # independent library cross-check: zlib.crc32 is CRC-32 (Ethernet)
    w, p, i, ri, ro, x, _, mode = CONFIGS["CRC-32"]
    for _ in range(n_random):
        msg = bytes(rng.getrandbits(8) for _ in range(rng.randint(0, 64)))
        assert crc_reference(msg, w, p, i, ri, ro, x) == zlib.crc32(msg), "zlib mismatch"
    print(f"zlib.crc32 cross-check: {n_random} random messages PASS")

    # reference model vs hardware model, every config, random lengths 0..64
    for name, (w, p, i, ri, ro, x, _, mode) in CONFIGS.items():
        for _ in range(n_random):
            msg = bytes(rng.getrandbits(8) for _ in range(rng.randint(0, 64)))
            assert crc_reference(msg, w, p, i, ri, ro, x) == \
                   crc_hw_model(msg, mode, p, i, ri, ro, x), name
    print(f"reference vs hardware model: {n_random} random messages x 6 configs PASS")


# --------------------------------------------------------------------------------------
# 5. Test-vector generation for the Verilog testbench
#    File format (all hex, one message per two lines):
#       mode poly init xorout refin refout length expected
#       b0 b1 b2 ...            (this line is omitted when length = 0)
# --------------------------------------------------------------------------------------
def directed_messages():
    msgs = [b"", b"\x00", b"\xff", b"\x00\x00", b"123456789",
            bytes(32), bytes([0xFF] * 32), bytes([0xAA] * 17), bytes([0x55] * 17)]
    msgs += [bytes([1 << k]) for k in range(8)]                 # walking ones
    msgs += [bytes(range(n)) for n in (2, 3, 5, 64, 255)]
    msgs.append(bytes(i & 0xFF for i in range(300)))            # several hundred bytes
    return msgs


def vector_line(mode, poly, init, xorout, refin, refout, msg, expected):
    head = (f"{mode:x} {poly:08x} {init:08x} {xorout:08x} {int(refin):x} {int(refout):x} "
            f"{len(msg):x} {expected:08x}")
    if not msg:
        return head + "\n"                      # empty message: header line only
    return head + "\n" + " ".join(f"{b:02x}" for b in msg) + "\n"


def write_vectors(path, n_random, n_randpoly, seed=2):
    rng = random.Random(seed)
    lines = []
    for name, (w, p, i, ri, ro, x, _, mode) in CONFIGS.items():
        msgs = directed_messages()
        msgs += [bytes(rng.getrandbits(8) for _ in range(rng.randint(1, 40)))
                 for _ in range(n_random)]
        for m in msgs:
            exp = crc_reference(m, w, p, i, ri, ro, x)
            lines.append(vector_line(mode, p, i, x, ri, ro, m, exp))
    rng.shuffle(lines)            # mixed order => mode switches between messages in every order
    with open(path, "w") as f:
        f.writelines(lines)
    print(f"wrote {len(lines)} vectors to {path}")

    if n_randpoly:
        rp = path.replace(".txt", "_randpoly.txt")
        with open(rp, "w") as f:
            for _ in range(n_randpoly):
                mode = rng.choice([0, 1, 2])
                w = MODE_WIDTH[mode]
                mask = (1 << w) - 1
                p = rng.getrandbits(w) | 1           # any odd polynomial
                i = rng.getrandbits(w)
                x = rng.getrandbits(w)
                ri, ro = rng.choice([False, True]), rng.choice([False, True])
                m = bytes(rng.getrandbits(8) for _ in range(rng.randint(0, 40)))
                exp = crc_reference(m, w, p & mask, i, ri, ro, x)
                f.write(vector_line(mode, p, i, x, ri, ro, m, exp))
        print(f"wrote {n_randpoly} random-polynomial vectors to {rp} (Design A only)")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--random", type=int, default=2000, help="random messages per config")
    ap.add_argument("--randpoly", type=int, default=500, help="random-poly vectors (Design A)")
    ap.add_argument("--out", default="vectors.txt")
    a = ap.parse_args()
    self_test()
    write_vectors(a.out, a.random, a.randpoly)
