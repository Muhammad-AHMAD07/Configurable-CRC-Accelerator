//======================================================================================
// tb_crc_gate.v - GATE-LEVEL version of tb_crc.v (same tests, same vector files)
//
// Differences from tb_crc.v:
//   1. Inputs are driven, and outputs sampled, 4 ns after the clock edge instead of 1 ns,
//      so real gate delays (clock-to-Q + output logic) have settled before 'crc' is read.
//   2. With +define+SDF the Genus SDF delays are back-annotated onto the netlist.
// Pick the design exactly as before: +define+DESIGN_BASE, +define+DESIGN_B, default = A.
//
// Run it with scripts/run_gls.sh (Genus netlist) or scripts/run_yosys.sh (open-source netlist).
//======================================================================================
`timescale 1ns/1ps

`ifndef TB_SKEW
  `define TB_SKEW 4      // ns after the rising edge (clock period is 10 ns)
`endif
`ifdef DESIGN_BASE
  `define SDF_FILE "out/crc_accel_base_map.sdf"
`elsif DESIGN_B
  `define SDF_FILE "out/crc_accel_b_map.sdf"
`else
  `define SDF_FILE "out/crc_accel_a_map.sdf"
`endif

module tb_crc;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg  [1:0]  mode = 2'd0;
    reg  [31:0] poly = 32'd0, init_val = 32'd0, xor_out = 32'd0;
    reg         refin = 1'b0, refout = 1'b0;
    reg         init = 1'b0, valid = 1'b0, last = 1'b0;
    reg  [7:0]  data = 8'd0;
    wire [31:0] crc;
    wire        crc_valid;

    always #5 clk = ~clk;      // 100 MHz in simulation; real timing comes from Genus

`ifdef DESIGN_BASE
    crc_accel_base dut (
`elsif DESIGN_B
    crc_accel_b    dut (
`else
    crc_accel_a    dut (
`endif
        .clk(clk), .rst_n(rst_n), .mode(mode), .poly(poly), .init_val(init_val),
        .xor_out(xor_out), .refin(refin), .refout(refout), .init(init),
        .valid(valid), .last(last), .data(data), .crc(crc), .crc_valid(crc_valid));

    // ------------------------------------------------------------------ bookkeeping
    integer fd, rc, k, n_vec, n_err, max_vec, gaps;
    reg [31:0] v_mode, v_poly, v_init, v_xor, v_ri, v_ro, v_len, v_exp, v_b;
    reg [7:0]  msg [0:1023];
    reg [1023:0] vecfile;

    // drive inputs TB_SKEW ns after the rising edge (gate delays settle, no race)
    task tick; begin @(posedge clk); #(`TB_SKEW); end endtask

    // crc_valid must stay low until the clock after 'last'
    task check_not_valid; begin
        if (crc_valid !== 1'b0) begin
            $display("ERROR: crc_valid high before the end of a message"); n_err = n_err + 1;
        end
    end endtask

    // run one message through the DUT and return its CRC in 'got'
    reg [31:0] got;
    task run_msg(input integer len);
        integer i;
        begin
            init = 1'b1;
            if (len == 0) begin                 // empty message: init + last only
                valid = 1'b0; last = 1'b1;
                tick;
            end else begin
                for (i = 0; i < len; i = i + 1) begin
                    if (gaps && i > 0 && ($random & 7) == 0) begin   // idle cycle
                        init = 1'b0; valid = 1'b0; last = 1'b0;
                        tick;
                        check_not_valid;
                    end
                    data  = msg[i];
                    valid = 1'b1;
                    last  = (i == len - 1);
                    tick;
                    init = 1'b0;
                    if (i != len - 1) check_not_valid;
                end
            end
            init = 1'b0; valid = 1'b0; last = 1'b0;
            // crc_valid is high now (one clock after 'last')
            if (crc_valid !== 1'b1) begin
                $display("ERROR: crc_valid not asserted"); n_err = n_err + 1;
            end
            got = crc;
        end
    endtask

    task set_cfg(input [1:0] m, input [31:0] p, input [31:0] iv, input [31:0] xo,
                 input ri, input ro);
        begin mode = m; poly = p; init_val = iv; xor_out = xo; refin = ri; refout = ro; end
    endtask

    task load_check_string; begin   // "123456789"
        msg[0]="1"; msg[1]="2"; msg[2]="3"; msg[3]="4"; msg[4]="5";
        msg[5]="6"; msg[6]="7"; msg[7]="8"; msg[8]="9";
    end endtask

    initial begin
        n_vec = 0; n_err = 0;
`ifdef SDF
        $sdf_annotate(`SDF_FILE, tb_crc.dut);
        $display("SDF back-annotation: %0s", `SDF_FILE);
`else
        $display("No SDF: zero-delay (functional) gate-level run");
`endif
        if (!$value$plusargs("VEC=%s", vecfile)) vecfile = "vectors.txt";
        if (!$value$plusargs("MAX=%d", max_vec)) max_vec = 32'h7fffffff;
        gaps = $test$plusargs("GAPS");
        if ($test$plusargs("VCD")) begin
            $dumpfile("crc.vcd");
            $dumpvars(0, tb_crc.dut);
        end

        repeat (3) tick;
        rst_n = 1'b1;
        tick;

        // ---------------- 1. vectors from the Python golden model
        fd = $fopen(vecfile, "r");
        if (fd == 0) begin $display("FATAL: cannot open %0s", vecfile); $finish; end
        while (!$feof(fd) && n_vec < max_vec) begin
            rc = $fscanf(fd, "%h %h %h %h %h %h %h %h\n",
                         v_mode, v_poly, v_init, v_xor, v_ri, v_ro, v_len, v_exp);
            if (rc == 8) begin
                for (k = 0; k < v_len; k = k + 1) begin
                    rc = $fscanf(fd, "%h", v_b);
                    msg[k] = v_b[7:0];
                end
                set_cfg(v_mode[1:0], v_poly, v_init, v_xor, v_ri[0], v_ro[0]);
                run_msg(v_len);
                n_vec = n_vec + 1;
                if (got !== v_exp) begin
                    n_err = n_err + 1;
                    if (n_err <= 10)
                        $display("MISMATCH vec %0d mode=%0d len=%0d exp=%h got=%h",
                                 n_vec, v_mode, v_len, v_exp, got);
                end
            end
        end
        $fclose(fd);
        if (n_vec == 0) begin
            n_err = n_err + 1; $display("ERROR: no vectors were read from %0s", vecfile);
        end
        $display("vectors: %0d run, %0d mismatches", n_vec, n_err);

        // ---------------- 2. reset in the middle of a message, then a clean message
        set_cfg(2'd2, 32'h04C11DB7, 32'hFFFFFFFF, 32'hFFFFFFFF, 1'b1, 1'b1);
        load_check_string;
        init = 1'b1; valid = 1'b1; data = 8'hA5; tick; init = 1'b0; tick; tick;
        valid = 1'b0; rst_n = 1'b0; tick; rst_n = 1'b1; tick;
        run_msg(9);
        if (got !== 32'hCBF43926) begin
            n_err = n_err + 1; $display("ERROR: reset-mid-message test got %h", got);
        end else $display("reset mid-message: PASS");

        // ---------------- 3. error injection: every single-bit flip must change the CRC
        k = 0;
        begin : inj
            integer byte_i, bit_i;
            for (byte_i = 0; byte_i < 9; byte_i = byte_i + 1)
                for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                    load_check_string;
                    msg[byte_i] = msg[byte_i] ^ (8'd1 << bit_i);
                    run_msg(9);
                    if (got === 32'hCBF43926) k = k + 1;
                end
        end
        if (k != 0) begin n_err = n_err + 1; $display("ERROR: %0d undetected flips", k); end
        else $display("error injection: 72/72 single-bit errors detected");

        $display("==================================================");
        if (n_err == 0) $display("RESULT: PASS (%0d vectors, 0 mismatches)", n_vec);
        else            $display("RESULT: FAIL (%0d errors)", n_err);
        $display("==================================================");
        $finish;
    end
endmodule
