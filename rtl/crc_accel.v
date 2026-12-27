//======================================================================================
// crc_accel.v  -  Configurable CRC Accelerator (CRC-8 / CRC-16 / CRC-32), 8 bits per clock
// VLSI Design project, UET Taxila
//   Muhammad Ahmad, Miral Irfan, Malaika Asghar
//
// Plain Verilog-2001: works in Icarus Verilog (iverilog -g2005), Cadence NCVerilog/Xcelium
// and Cadence Genus. No SystemVerilog, no latches, one clock, async active-low reset.
//
// Three designs with IDENTICAL top-level ports (fair-comparison rule of the proposal):
//   crc_accel_base : Baseline - four fixed cores (CRC-8, CRC-16/1021, CRC-32, CRC-16/8005)
//   crc_accel_a    : Design A - one 32-bit engine, polynomial programmable at run time
//   crc_accel_b    : Design B - one 32-bit engine, hard-wired polynomials selected by mode
//
// mode encoding (2 bits):
//   2'd0 = CRC-8   (poly 0x07)          2'd1 = CRC-16 (poly 0x1021)
//   2'd2 = CRC-32  (poly 0x04C11DB7)    2'd3 = CRC-16 (poly 0x8005, e.g. MODBUS)
//   Design A uses mode only for the WIDTH (3 behaves as 16-bit) and takes the polynomial
//   from the 'poly' port. Baseline and Design B ignore 'poly'.
//
// Protocol (one byte per clock):
//   init  : 1 on the first cycle of a message -> register starts from init_val.
//           May be high together with valid, so the first byte is processed in that cycle
//           (back-to-back messages with no idle gap).
//   valid : data byte is accepted this cycle. valid = 0 cycles may appear inside a message.
//   last  : 1 together with the final byte (or alone with init for an empty message).
//   crc_valid goes high for one cycle, ONE clock after 'last'; 'crc' is the final CRC then.
//   Config inputs (mode, poly, init_val, xor_out, refin, refout) must stay stable from
//   init until crc_valid (they come from a configuration register bank outside this block).
//======================================================================================
`timescale 1ns/1ps

//--------------------------------------------------------------------------------------
// Module 1: crc_step8
//   Pure combinational logic. 8 unrolled LFSR steps (one per data bit, MSB first) on a
//   W-bit register. fb ? p : 0 is written as ({W{fb}} & p) -> this IS the AND "switch".
//   When p is a constant, synthesis deletes every AND/XOR where p[i] = 0.
//--------------------------------------------------------------------------------------
module crc_step8 #(parameter W = 32) (
    input  wire [W-1:0] s,      // current register value
    input  wire [7:0]   d,      // data byte (already reflected if refin)
    input  wire [W-1:0] p,      // polynomial (left-aligned when W = 32 shared engine)
    output wire [W-1:0] r       // register value after 8 bits
);
    function [W-1:0] step8;
        input [W-1:0] s_in;
        input [7:0]   d_in;
        input [W-1:0] p_in;
        integer   i;
        reg [W-1:0] t;
        reg         fb;
        begin
            t = s_in;
            for (i = 7; i >= 0; i = i - 1) begin
                fb = t[W-1] ^ d_in[i];                      // feedback bit
                t  = {t[W-2:0], 1'b0} ^ ({W{fb}} & p_in);   // shift, AND-switch, XOR
            end
            step8 = t;
        end
    endfunction

    assign r = step8(s, d, p);
endmodule

//--------------------------------------------------------------------------------------
// Module 2: crc_in_stage
//   Optional input reflection: bit-reverses the byte for LSB-first standards
//   (CRC-32 Ethernet, CRC-16/MODBUS). Pure wiring + 8 muxes.
//--------------------------------------------------------------------------------------
module crc_in_stage (
    input  wire [7:0] data,
    input  wire       refin,
    output wire [7:0] d
);
    wire [7:0] data_rev;
    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1) begin : g_rev
            assign data_rev[g] = data[7-g];
        end
    endgenerate
    assign d = refin ? data_rev : data;
endmodule

//--------------------------------------------------------------------------------------
// Module 3: crc_out_stage
//   Turns the 32-bit LEFT-ALIGNED register into the final CRC:
//     - no refout : shift the top n bits down to bits [n-1:0]
//     - refout    : reverse all 32 bits. Because the lower 32-n bits of the register are
//                   zero, reversing 32 bits lands the reversed n-bit CRC exactly in
//                   [n-1:0] -> only the ACTIVE bits are reflected (risk R2 handled).
//     - XOR with xor_out, then mask to the active width.
//--------------------------------------------------------------------------------------
module crc_out_stage (
    input  wire [31:0] state,     // left-aligned CRC register
    input  wire [1:0]  mode,
    input  wire        refout,
    input  wire [31:0] xor_out,   // right-aligned final XOR value
    output wire [31:0] crc        // right-aligned result, unused upper bits = 0
);
    wire [31:0] state_rev;
    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : g_rev
            assign state_rev[g] = state[31-g];
        end
    endgenerate

    wire [31:0] right = (mode == 2'd0) ? {24'b0, state[31:24]} :
                        (mode == 2'd2) ?  state                :
                                         {16'b0, state[31:16]};     // modes 1 and 3

    wire [31:0] mask  = (mode == 2'd0) ? 32'h0000_00FF :
                        (mode == 2'd2) ? 32'hFFFF_FFFF :
                                         32'h0000_FFFF;

    assign crc = ((refout ? state_rev : right) ^ xor_out) & mask;
endmodule

//--------------------------------------------------------------------------------------
// Module 4: crc_fixed_core   (building block of the Baseline)
//   A dedicated W-bit CRC with a constant polynomial. Same crc_step8 code, but p is a
//   parameter, so Genus keeps only the XOR taps where POLY has a 1.
//--------------------------------------------------------------------------------------
module crc_fixed_core #(
    parameter         W    = 8,
    parameter [W-1:0] POLY = 8'h07
) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         init,       // load init_val (this core selected)
    input  wire         en,         // process a byte  (this core selected)
    input  wire [W-1:0] init_val,
    input  wire [7:0]   d,
    output reg  [W-1:0] state
);
    wire [W-1:0] base = init ? init_val : state;    // start value for this cycle
    wire [W-1:0] nxt;

    crc_step8 #(.W(W)) u_step (.s(base), .d(d), .p(POLY), .r(nxt));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= {W{1'b0}};
        else if (init | en)                         // idle core: no update, no toggling
            state <= en ? nxt : base;
    end
endmodule

//--------------------------------------------------------------------------------------
// Module 5: crc_engine_base   (Baseline engine = 4 fixed cores + mode mux)
//   Only the selected core receives init/en (equivalent of the low-power treatment).
//   Output is re-packed LEFT-ALIGNED so the same crc_out_stage serves every design.
//--------------------------------------------------------------------------------------
module crc_engine_base (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        en,
    input  wire [1:0]  mode,
    input  wire [31:0] init_val,
    input  wire [7:0]  d,
    output wire [31:0] state
);
    wire s8   = (mode == 2'd0);
    wire s16a = (mode == 2'd1);
    wire s32  = (mode == 2'd2);
    wire s16b = (mode == 2'd3);

    wire [7:0]  c8;
    wire [15:0] c16a, c16b;
    wire [31:0] c32;

    crc_fixed_core #(.W(8),  .POLY(8'h07)) u_crc8 (
        .clk(clk), .rst_n(rst_n), .init(init & s8), .en(en & s8),
        .init_val(init_val[7:0]), .d(d), .state(c8));

    crc_fixed_core #(.W(16), .POLY(16'h1021)) u_crc16a (
        .clk(clk), .rst_n(rst_n), .init(init & s16a), .en(en & s16a),
        .init_val(init_val[15:0]), .d(d), .state(c16a));

    crc_fixed_core #(.W(32), .POLY(32'h04C11DB7)) u_crc32 (
        .clk(clk), .rst_n(rst_n), .init(init & s32), .en(en & s32),
        .init_val(init_val), .d(d), .state(c32));

    crc_fixed_core #(.W(16), .POLY(16'h8005)) u_crc16b (
        .clk(clk), .rst_n(rst_n), .init(init & s16b), .en(en & s16b),
        .init_val(init_val[15:0]), .d(d), .state(c16b));

    assign state = s8   ? {c8,   24'b0} :
                   s16a ? {c16a, 16'b0} :
                   s16b ? {c16b, 16'b0} :
                           c32;
endmodule

//--------------------------------------------------------------------------------------
// Module 6: crc_engine_shared   (Design A when PROG = 1, Design B when PROG = 0)
//   ONE 32-bit register for all widths. Narrow CRCs are LEFT-ALIGNED:
//     CRC-8 poly 0x07 -> 0x07000000,  CRC-16 poly 0x1021 -> 0x10210000.
//   PROG = 1 : polynomial comes from the 'poly' port -> an AND switch on every bit.
//   PROG = 0 : polynomial is one of four constants picked by 'mode'. Each bit of poly_l
//              is then a tiny function of the 2 mode bits only; bits that are 0 in all four
//              polynomials vanish and taps common to several polynomials are shared.
//   Low power: the register is split into [31:24], [23:16], [15:0]. Segments not used by
//   the current width are updated only on init (which clears them to 0), so in CRC-8 mode
//   24 flops and in CRC-16 mode 16 flops hold still. Genus can turn each enable group
//   into one integrated clock-gating cell.
//--------------------------------------------------------------------------------------
module crc_engine_shared #(parameter PROG = 1) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        en,
    input  wire [1:0]  mode,
    input  wire [31:0] poly,        // right-aligned, used only when PROG = 1
    input  wire [31:0] init_val,    // right-aligned
    input  wire [7:0]  d,
    output wire [31:0] state
);
    localparam [31:0] P8   = 32'h0700_0000;   // CRC-8          left-aligned
    localparam [31:0] P16A = 32'h1021_0000;   // CRC-16 CCITT   left-aligned
    localparam [31:0] P32  = 32'h04C1_1DB7;   // CRC-32
    localparam [31:0] P16B = 32'h8005_0000;   // CRC-16 IBM     left-aligned

    reg  [31:0] state_q;

    // left-align by width (simple bit-select muxes, cheaper than a barrel shifter)
    wire [31:0] poly_prog = (mode == 2'd0) ? {poly[7:0],      24'b0} :
                            (mode == 2'd2) ?  poly                   :
                                             {poly[15:0],     16'b0};

    wire [31:0] poly_fix  = (mode == 2'd0) ? P8  :
                            (mode == 2'd1) ? P16A :
                            (mode == 2'd2) ? P32 : P16B;

    wire [31:0] poly_l = (PROG != 0) ? poly_prog : poly_fix;   // resolved at elaboration

    wire [31:0] init_l = (mode == 2'd0) ? {init_val[7:0],  24'b0} :
                         (mode == 2'd2) ?  init_val               :
                                          {init_val[15:0], 16'b0};

    wire [31:0] base = init ? init_l : state_q;
    wire [31:0] nxt;

    crc_step8 #(.W(32)) u_step (.s(base), .d(d), .p(poly_l), .r(nxt));

    wire [31:0] d_next = en ? nxt : base;

    wire act16 = (mode != 2'd0);       // bits [23:16] used by CRC-16 and CRC-32
    wire act32 = (mode == 2'd2);       // bits [15:0]  used by CRC-32 only

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q <= 32'b0;
        end else begin
            if (init | en)            state_q[31:24] <= d_next[31:24];
            if (init | (en & act16))  state_q[23:16] <= d_next[23:16];
            if (init | (en & act32))  state_q[15:0]  <= d_next[15:0];
        end
    end

    assign state = state_q;
endmodule

//--------------------------------------------------------------------------------------
// Module 7: crc_ctrl
//   crc_valid is a registered copy of 'last': high one clock after the final byte.
//   Latency = 1 cycle after the last byte; throughput = 8 bits per clock.
//--------------------------------------------------------------------------------------
module crc_ctrl (
    input  wire clk,
    input  wire rst_n,
    input  wire last,
    output reg  crc_valid
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) crc_valid <= 1'b0;
        else        crc_valid <= last;
    end
endmodule

//======================================================================================
// Top-level designs (synthesise each one separately in Genus)
//======================================================================================

// ---- Baseline --------------------------------------------------------------------
module crc_accel_base (
    input  wire        clk, rst_n,
    input  wire [1:0]  mode,
    input  wire [31:0] poly, init_val, xor_out,
    input  wire        refin, refout,
    input  wire        init, valid, last,
    input  wire [7:0]  data,
    output wire [31:0] crc,
    output wire        crc_valid
);
    wire [7:0]  d;
    wire [31:0] st;
    crc_in_stage    u_in  (.data(data), .refin(refin), .d(d));
    crc_engine_base u_eng (.clk(clk), .rst_n(rst_n), .init(init), .en(valid),
                           .mode(mode), .init_val(init_val), .d(d), .state(st));
    crc_out_stage   u_out (.state(st), .mode(mode), .refout(refout),
                           .xor_out(xor_out), .crc(crc));
    crc_ctrl        u_ctl (.clk(clk), .rst_n(rst_n), .last(last), .crc_valid(crc_valid));
endmodule

// ---- Design A: programmable polynomial -------------------------------------------
module crc_accel_a (
    input  wire        clk, rst_n,
    input  wire [1:0]  mode,
    input  wire [31:0] poly, init_val, xor_out,
    input  wire        refin, refout,
    input  wire        init, valid, last,
    input  wire [7:0]  data,
    output wire [31:0] crc,
    output wire        crc_valid
);
    wire [7:0]  d;
    wire [31:0] st;
    crc_in_stage u_in (.data(data), .refin(refin), .d(d));
    crc_engine_shared #(.PROG(1)) u_eng (.clk(clk), .rst_n(rst_n), .init(init),
                           .en(valid), .mode(mode), .poly(poly), .init_val(init_val),
                           .d(d), .state(st));
    crc_out_stage   u_out (.state(st), .mode(mode), .refout(refout),
                           .xor_out(xor_out), .crc(crc));
    crc_ctrl        u_ctl (.clk(clk), .rst_n(rst_n), .last(last), .crc_valid(crc_valid));
endmodule

// ---- Design B: hard-wired polynomials, shared register and logic -----------------
module crc_accel_b (
    input  wire        clk, rst_n,
    input  wire [1:0]  mode,
    input  wire [31:0] poly, init_val, xor_out,
    input  wire        refin, refout,
    input  wire        init, valid, last,
    input  wire [7:0]  data,
    output wire [31:0] crc,
    output wire        crc_valid
);
    wire [7:0]  d;
    wire [31:0] st;
    crc_in_stage u_in (.data(data), .refin(refin), .d(d));
    crc_engine_shared #(.PROG(0)) u_eng (.clk(clk), .rst_n(rst_n), .init(init),
                           .en(valid), .mode(mode), .poly(poly), .init_val(init_val),
                           .d(d), .state(st));
    crc_out_stage   u_out (.state(st), .mode(mode), .refout(refout),
                           .xor_out(xor_out), .crc(crc));
    crc_ctrl        u_ctl (.clk(clk), .rst_n(rst_n), .last(last), .crc_valid(crc_valid));
endmodule
