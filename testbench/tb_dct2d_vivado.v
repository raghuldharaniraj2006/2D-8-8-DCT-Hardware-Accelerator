`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Vivado (xsim) testbench for dct2d_tsc  -  prints and checks the DCT output.
//
// For every 8x8 block it prints  INPUT / EXPECTED / CALCULATED / DIFFERENCE
// and a verdict  MATCH / MISMATCH,  then a summary with PASS / FAIL.
//
//   USE_TSC = 1 (default): EXPECTED = vectors_gold.hex (golden model of the design,
//                          bit-exact; includes the TSC approximation)
//   USE_TSC = 0          : EXPECTED = true floating-point DCT, tolerance +/-TOL
//
// Vivado setup:  design sources  dct2d_tsc.v dct8_pipe.v tsc_unit.v
//                simulation sources  tb_dct2d_vivado.v  vectors_in.hex  vectors_gold.hex
//                (set tb_dct2d_vivado as simulation top)
// Then Run Simulation > Run Behavioral Simulation and type   run all   in the Tcl
// console (the default run time is only 1000 ns).
// -----------------------------------------------------------------------------
module tb_dct2d_vivado;
    parameter NBLK       = 256;
    parameter USE_TSC    = 1;                  // 1 = approximate (golden file), 0 = exact DCT
    parameter TOL        = 2;                  // tolerance for the exact (USE_TSC=0) mode
    parameter NPRINT     = 3;                  // first N blocks printed in full
    parameter NFAILPRINT = 3;                  // also the first N mismatching blocks
    parameter IN_FILE    = "vectors_in.hex";   // use an absolute path (forward slashes) if needed
    parameter GOLD_FILE  = "vectors_gold.hex";

    reg         clk = 0, rst_n = 0;
    reg         in_valid = 0;
    reg  [63:0] in_row = 0;
    wire        in_ready, out_valid, out_last;
    wire [95:0] out_row;
    wire [31:0] stat_dct_ops, stat_blocks, stat_bypass_blocks;

    reg [63:0] in_mem   [0:NBLK*8-1];
    reg [95:0] gold_mem [0:NBLK*8-1];
    real       cm   [0:63];
    integer    pix  [0:63];
    integer    expv [0:63];
    integer    got  [0:63];

    integer drv_b, drv_r, ki, kj, gi;
    integer blk_cnt = 0, row_cnt = 0, n_ok = 0, n_bad = 0, n_failprinted = 0;
    integer cyc = 0, running = 0, tol_used;
    reg signed [11:0] c12;
    reg signed [7:0]  p8;
    real acc;

    dct2d_tsc #(.USE_TSC(USE_TSC)) dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_row(in_row),
        .out_valid(out_valid), .out_last(out_last), .out_row(out_row),
        .stat_dct_ops(stat_dct_ops), .stat_blocks(stat_blocks),
        .stat_bypass_blocks(stat_bypass_blocks));

    always #5 clk = ~clk;                      // 100 MHz simulation clock

    // ---------------------------------------------------------------- stimulus
    task send_row(input [63:0] d);
        begin
            @(negedge clk);
            while (!in_ready) @(negedge clk);
            in_row = d; in_valid = 1'b1;       // accepted at the next rising edge
        end
    endtask

    initial begin
        tol_used = (USE_TSC != 0) ? 0 : TOL;
        for (ki = 0; ki < 8; ki = ki + 1)
            for (kj = 0; kj < 8; kj = kj + 1)
                cm[ki*8+kj] = $sqrt(((ki == 0) ? 0.5 : 1.0) * 2.0 / 8.0)
                              * $cos((2.0*kj + 1.0) * ki * 3.14159265358979323846 / 16.0);
        $readmemh(IN_FILE,   in_mem);
        $readmemh(GOLD_FILE, gold_mem);
        if (^in_mem[0] === 1'bx) begin
            $display("ERROR: cannot read %0s - add it as a simulation source or use an absolute path", IN_FILE);
            $finish;
        end
        if (USE_TSC != 0 && ^gold_mem[0] === 1'bx) begin
            $display("ERROR: cannot read %0s - add it as a simulation source or use an absolute path", GOLD_FILE);
            $finish;
        end
        $display("=================================================================");
        $display("dct2d_tsc simulation: %0d blocks, USE_TSC=%0d", NBLK, USE_TSC);
        if (USE_TSC != 0) $display("EXPECTED = golden file %0s (bit-exact)", GOLD_FILE);
        else              $display("EXPECTED = true floating-point DCT (tolerance +/-%0d)", TOL);
        $display("=================================================================");
        repeat (3) @(negedge clk);
        rst_n = 1;
        running = 1;
        for (drv_b = 0; drv_b < NBLK; drv_b = drv_b + 1)
            for (drv_r = 0; drv_r < 8; drv_r = drv_r + 1)
                send_row(in_mem[drv_b*8 + drv_r]);
        @(negedge clk); in_valid = 1'b0;
    end

    // ------------------------------------------- compare one finished block
    task check_block;
        integer cu, cv, cr, cc, base, maxerr, e, show;
        reg signed [11:0] g12;
        begin
            base = blk_cnt * 8;
            for (cr = 0; cr < 8; cr = cr + 1)
                for (cc = 0; cc < 8; cc = cc + 1) begin
                    p8 = in_mem[base + cr][8*cc +: 8];
                    pix[cr*8+cc] = p8;
                end
            if (USE_TSC != 0) begin
                for (cr = 0; cr < 8; cr = cr + 1)
                    for (cc = 0; cc < 8; cc = cc + 1) begin
                        g12 = gold_mem[base + cr][12*cc +: 12];
                        expv[cr*8+cc] = g12;
                    end
            end else begin
                for (cu = 0; cu < 8; cu = cu + 1)
                    for (cv = 0; cv < 8; cv = cv + 1) begin
                        acc = 0.0;
                        for (cr = 0; cr < 8; cr = cr + 1)
                            for (cc = 0; cc < 8; cc = cc + 1)
                                acc = acc + cm[cu*8+cr] * pix[cr*8+cc] * cm[cv*8+cc];
                        expv[cu*8+cv] = (acc >= 0.0) ? $rtoi(acc + 0.5) : $rtoi(acc - 0.5);
                    end
            end
            maxerr = 0;
            for (cu = 0; cu < 64; cu = cu + 1) begin
                e = got[cu] - expv[cu];
                if (e < 0) e = -e;
                if (e > maxerr) maxerr = e;
            end
            if (maxerr <= tol_used) n_ok = n_ok + 1; else n_bad = n_bad + 1;

            show = (blk_cnt < NPRINT) || ((maxerr > tol_used) && (n_failprinted < NFAILPRINT));
            if (maxerr > tol_used) n_failprinted = n_failprinted + 1;
            if (show) begin
                $display("");
                $display("================ Block %0d ================", blk_cnt);
                $display("INPUT pixels:");
                for (cr = 0; cr < 8; cr = cr + 1) begin
                    for (cc = 0; cc < 8; cc = cc + 1) $write("%6d", pix[cr*8+cc]);
                    $write("\n");
                end
                $display("EXPECTED DCT output:");
                for (cr = 0; cr < 8; cr = cr + 1) begin
                    for (cc = 0; cc < 8; cc = cc + 1) $write("%6d", expv[cr*8+cc]);
                    $write("\n");
                end
                $display("CALCULATED DCT output (from the Verilog design):");
                for (cr = 0; cr < 8; cr = cr + 1) begin
                    for (cc = 0; cc < 8; cc = cc + 1) $write("%6d", got[cr*8+cc]);
                    $write("\n");
                end
                $display("DIFFERENCE (calculated - expected):");
                for (cr = 0; cr < 8; cr = cr + 1) begin
                    for (cc = 0; cc < 8; cc = cc + 1) $write("%6d", got[cr*8+cc] - expv[cr*8+cc]);
                    $write("\n");
                end
            end
            $display("Block %3d: max|diff| = %4d  ->  %s", blk_cnt, maxerr,
                     (maxerr <= tol_used) ? "MATCH" : "MISMATCH");
        end
    endtask

    // --------------------------------------------------- capture DUT output
    always @(posedge clk) begin
        if (running) cyc = cyc + 1;
        if (running && cyc > NBLK*3000 + 20000) begin
            $display("TIMEOUT after %0d cycles: %0d of %0d blocks received - the design did not finish",
                     cyc, blk_cnt, NBLK);
            $finish;
        end
        if (out_valid) begin
            for (gi = 0; gi < 8; gi = gi + 1) begin
                c12 = out_row[12*gi +: 12];
                got[row_cnt*8 + gi] = c12;
            end
            row_cnt = row_cnt + 1;
            if (row_cnt == 8) begin
                row_cnt = 0;
                check_block;
                blk_cnt = blk_cnt + 1;
                if (blk_cnt == NBLK) begin
                    $display("");
                    $display("==================== SUMMARY ====================");
                    $display("Blocks where calculated = expected : %0d / %0d", n_ok, NBLK);
                    $display("Blocks that differ                  : %0d", n_bad);
                    $display("1-D DCT operations                  : %0d (baseline %0d)", stat_dct_ops, NBLK*16);
                    $display("Bypassed blocks (rows 4-7 skipped)  : %0d", stat_bypass_blocks);
                    $display("Clock cycles used                   : %0d (about %0d per block)", cyc, cyc/NBLK);
                    if (n_bad == 0) $display("RESULT: PASS - calculated output equals expected output");
                    else            $display("RESULT: FAIL - %0d block(s) differ from expected", n_bad);
                    $finish;
                end
            end
        end
    end
endmodule
