`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Image testbench for dct2d_tsc
//
//   IN : IN_FILE  (image_in.hex)  - 512x512 8-bit grayscale image, one pixel per
//                                   line as 2 hex digits, raster order (row by row).
//                                   Made by  img2hex.py
//   OUT: OUT_RAW  (dct_coeff_raw.txt) - ALL DCT coefficients, 512x512 signed integers.
//                                   Every 8x8 tile of this "image" is the DCT block of
//                                   the matching 8x8 pixel block.
//        OUT_PGM  (dct_lowfreq.pgm)   - viewable 512x512 image of the LOW-FREQUENCY
//                                   coefficients only: inside each 8x8 tile only the
//                                   top-left KEEPxKEEP coefficients are kept, the rest
//                                   are set to 0 (mid-grey).
//
// Conventions taken from dct2d_tsc.v:
//   * in_row  = one image row of a block, pixel c in bits [8c +: 8], SIGNED 8-bit.
//               The design does NOT level-shift, so this testbench does  pixel - 128
//               (same as XOR 0x80 on the 8-bit value).
//   * blocks are sent in raster order of 8x8 blocks, 8 rows per block.
//   * out_row = one coefficient row u of the block, coefficient v in bits [12v +: 12],
//               SIGNED 12-bit. 8 out_valid cycles = one block, out_last on the 8th.
//     coefficient (u,v): u = vertical frequency (row), v = horizontal frequency (column);
//     (0,0) is the DC term = 8 x block mean (of pixel-128).
//
// PGM visual scaling (only affects the picture, not the raw file):
//   DC     : (coef >>> DC_SHIFT) + 128     -> equals the block's mean grey level
//   other  : coef*AC_GAIN + 128            -> 128 means "zero"
//   all clamped to 0..255
//
// Vivado: design sources  dct2d_tsc.v dct8_pipe.v tsc_unit.v
//         simulation top  tb_dct2d_image   (+ copy image_in.hex somewhere, or use IN_FILE
//         with an absolute path and forward slashes, e.g. "C:/work/image_in.hex")
// Then: Run Behavioral Simulation, and type  run all  in the Tcl console.
// For a quick smoke test use a small image:  IMG_W = 64, IMG_H = 64.
// -----------------------------------------------------------------------------
module tb_dct2d_image;
    parameter IMG_W    = 512;
    parameter IMG_H    = 512;
    parameter KEEP     = 4;                       // keep top-left KEEP x KEEP coefficients (1..8)
    parameter USE_TSC  = 1;                       // 1 = paper design (approximate), 0 = plain DCT
    parameter DC_SHIFT = 3;
    parameter AC_GAIN  = 2;
    parameter IN_FILE  = "image_in.hex";          // use absolute paths with / if the files are not found
    parameter OUT_PGM  = "dct_lowfreq.pgm";
    parameter OUT_RAW  = "dct_coeff_raw.txt";

    localparam BW   = IMG_W / 8;                  // blocks per image row
    localparam NBLK = (IMG_W / 8) * (IMG_H / 8);
    localparam NPIX = IMG_W * IMG_H;

    reg         clk = 0, rst_n = 0;
    reg         in_valid = 0;
    reg  [63:0] in_row = 0;
    wire        in_ready, out_valid, out_last;
    wire [95:0] out_row;
    wire [31:0] stat_dct_ops, stat_blocks, stat_bypass_blocks;

    reg [7:0]         pix_mem  [0:NPIX-1];        // input image
    reg signed [11:0] coef_mem [0:NPIX-1];        // DCT coefficients, same raster layout

    dct2d_tsc #(.USE_TSC(USE_TSC)) dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_row(in_row),
        .out_valid(out_valid), .out_last(out_last), .out_row(out_row),
        .stat_dct_ops(stat_dct_ops), .stat_blocks(stat_blocks),
        .stat_bypass_blocks(stat_bypass_blocks));

    always #5 clk = ~clk;                         // 100 MHz simulation clock

    // ---------------------------------------------------------------- stimulus
    task send_row(input [63:0] d);
        begin
            @(negedge clk);
            while (!in_ready) @(negedge clk);
            in_row = d; in_valid = 1'b1;          // accepted at the next rising edge
        end
    endtask

    reg [63:0] rowtmp;
    integer drv_b, drv_r, drv_c, br, bc;
    integer cyc = 0, running = 0;

    initial begin
        $readmemh(IN_FILE, pix_mem);
        if ((^pix_mem[0] === 1'bx) || (^pix_mem[NPIX-1] === 1'bx)) begin
            $display("ERROR: cannot read %0s (or it has fewer than %0d pixels).", IN_FILE, NPIX);
            $display("       Use an absolute path with forward slashes in IN_FILE.");
            $finish;
        end
        $display("=================================================================");
        $display("dct2d_tsc image test: %0dx%0d image, %0d blocks, USE_TSC=%0d, KEEP=%0d",
                 IMG_W, IMG_H, NBLK, USE_TSC, KEEP);
        $display("=================================================================");
        repeat (3) @(negedge clk);
        rst_n = 1;
        running = 1;
        for (drv_b = 0; drv_b < NBLK; drv_b = drv_b + 1) begin
            br = drv_b / BW;
            bc = drv_b % BW;
            for (drv_r = 0; drv_r < 8; drv_r = drv_r + 1) begin
                for (drv_c = 0; drv_c < 8; drv_c = drv_c + 1)
                    rowtmp[8*drv_c +: 8] = pix_mem[(br*8 + drv_r)*IMG_W + bc*8 + drv_c] ^ 8'h80; // pixel-128
                send_row(rowtmp);
            end
        end
        @(negedge clk); in_valid = 1'b0;
    end

    // ------------------------------------------------- write the result files
    task write_outputs;
        integer fd, x, y, u, v, cv, val;
        begin
            // raw coefficients (all 64 per block)
            fd = $fopen(OUT_RAW, "w");
            for (y = 0; y < IMG_H; y = y + 1) begin
                for (x = 0; x < IMG_W; x = x + 1) begin
                    cv = coef_mem[y*IMG_W + x];
                    $fwrite(fd, "%0d ", cv);
                end
                $fwrite(fd, "\n");
            end
            $fclose(fd);

            // low-frequency coefficient image (ASCII PGM, "P2")
            fd = $fopen(OUT_PGM, "w");
            $fwrite(fd, "P2\n%0d %0d\n255\n", IMG_W, IMG_H);
            for (y = 0; y < IMG_H; y = y + 1) begin
                for (x = 0; x < IMG_W; x = x + 1) begin
                    u  = y % 8;
                    v  = x % 8;
                    cv = coef_mem[y*IMG_W + x];
                    if (u < KEEP && v < KEEP) begin
                        if (u == 0 && v == 0) val = (cv >>> DC_SHIFT) + 128;
                        else                  val = cv * AC_GAIN + 128;
                    end else
                        val = 128;                 // discarded high-frequency coefficient
                    if (val < 0)   val = 0;
                    if (val > 255) val = 255;
                    $fwrite(fd, "%0d ", val);
                end
                $fwrite(fd, "\n");
            end
            $fclose(fd);
        end
    endtask

    // --------------------------------------------------- capture DUT output
    integer blk_cnt = 0, row_cnt = 0, gi, bx, by, n_x = 0;
    reg signed [11:0] c12;

    always @(posedge clk) begin
        if (running) cyc = cyc + 1;
        if (running && cyc > NBLK*3000 + 20000) begin
            $display("TIMEOUT after %0d cycles: %0d of %0d blocks received - design did not finish",
                     cyc, blk_cnt, NBLK);
            $finish;
        end
        if (out_valid) begin
            by = blk_cnt / BW;
            bx = blk_cnt % BW;
            if (^out_row === 1'bx) n_x = n_x + 1;
            for (gi = 0; gi < 8; gi = gi + 1) begin
                c12 = out_row[12*gi +: 12];
                coef_mem[(by*8 + row_cnt)*IMG_W + bx*8 + gi] = c12;
            end
            if (row_cnt == 7) begin
                row_cnt = 0;
                blk_cnt = blk_cnt + 1;
                if (blk_cnt % 256 == 0)
                    $display("  %0d / %0d blocks done  (cycle %0d)", blk_cnt, NBLK, cyc);
                if (blk_cnt == NBLK) begin
                    write_outputs;
                    $display("");
                    $display("==================== DONE ====================");
                    $display("Blocks processed         : %0d", NBLK);
                    $display("Output rows containing X : %0d", n_x);
                    $display("1-D DCT operations       : %0d (baseline %0d)", stat_dct_ops, NBLK*16);
                    $display("Bypassed blocks          : %0d", stat_bypass_blocks);
                    $display("Clock cycles used        : %0d (about %0d per block)", cyc, cyc/NBLK);
                    $display("Wrote %0s  and  %0s", OUT_PGM, OUT_RAW);
                    $finish;
                end
            end else
                row_cnt = row_cnt + 1;
        end
    end
endmodule
