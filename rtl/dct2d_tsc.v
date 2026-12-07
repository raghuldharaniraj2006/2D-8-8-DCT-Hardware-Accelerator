// -----------------------------------------------------------------------------
// 8x8 2-D DCT with TSC row-similarity approximation - TIMING-OPTIMISED version.
// Same ports and same 24-state controller (Fig. 4) as before; bit-exact output
// (dct_model.py / vectors_gold.hex).
//
//   00000-00111 Read x(0..7)        sample per state into xbuf; 00111 launches the engine
//   01000-01111 Read x'(i)/Write X  waits for the engine+TSC result, then one coefficient
//                                   per state in Fig. 3 order X0,X4,X2,X6,X7,X3,X5,X1
//   10000-10111 Read x''(0..7)      column pass: one bank word per state; 10111 waits 3
//                                   extra cycles (read pipeline) and then launches
//
// What changed for timing (nothing in the algorithm):
//  * engine (dct8_pipe) and TSC (tsc_unit) are deeply pipelined; the TSC result is
//    registered and y_valid is delayed by TSC_LAT cycles in the row pass
//  * bank is 12 bit (row-pass DCT values never exceed +-1024) and the column pass is
//    written back IN PLACE, so the 64x12 output buffer of the old design is gone
//  * bank writes go through a 3-stage register pipeline (select, scale, clamp)
//  * column reads go through a 2-stage register pipeline (address, data)
//  * the previous row's representative (for the TSC) is read through a register
//  * address generator: a similar row shares the previous row's bank address
// -----------------------------------------------------------------------------
module dct2d_tsc #(
    parameter W        = 16,
    parameter WO       = 12,
    parameter THR_DEF  = 328,
    parameter THR_STEP = 66,
    parameter THR_MAX  = 655,
    parameter USE_TSC  = 1
)(
    input                      clk,
    input                      rst_n,
    input                      in_valid,
    output                     in_ready,
    input  [63:0]              in_row,
    output                     out_valid,
    output                     out_last,
    output [8*WO-1:0]          out_row,
    output reg [31:0]          stat_dct_ops,
    output reg [31:0]          stat_blocks,
    output reg [31:0]          stat_bypass_blocks
);
    localparam TSC_LAT = 7;

    // ---------------- the 24 states of Fig. 4 ----------------
    localparam [4:0] S_RDX0  = 5'b00000;   // Read x(0)
    localparam [4:0] S_RDX7  = 5'b00111;   // Read x(7)
    localparam [4:0] S_WR0   = 5'b01000;   // Read x'(0) / Write X(0)
    localparam [4:0] S_RDXX0 = 5'b10000;   // Read x''(0)
    localparam [4:0] S_RDXX7 = 5'b10111;   // Read x''(7)

    reg  [4:0] state;
    wire [1:0] grp = state[4:3];
    wire [2:0] idx = state[2:0];

    reg        pass;          // 0 = row pass, 1 = column pass
    reg        out_active;    // block result being emitted (outside the 24 states)
    reg        bypass_blk;    // rows 4..7 skipped -> only the DC row is non-zero
    reg [3:0]  rowi;          // row index in the block (0..8)
    reg [2:0]  colj;          // column index in the column pass
    reg [3:0]  out_cnt;
    reg [2:0]  out_wait;      // write pipeline drain before the first output row
    reg [1:0]  dly;           // read-pipeline wait inside state 10111
    reg        allsim;        // every computed row so far similar to its predecessor
    reg        sim_r;         // the 'Similarity' register of the paper
    reg [3:0]  wr_ptr;        // address generator: next free bank row
    reg [2:0]  cur_addr_r;    // bank row of the row being written
    reg [2:0]  prev_addr_q;   // bank row of the previous (representative) row
    reg [2:0]  addr_map [0:7];// address generator: bank row used by each block row
    reg [63:0] rowreg;
    reg signed [W-1:0]  xbuf [0:7];
    reg signed [WO-1:0] bank [0:63];     // bank[row_addr*8 + c], also holds the final result

    // Fig. 3 output order: X(0),X(4),X(2),X(6),X(7),X(3),X(5),X(1)
    function [2:0] ord;
        input [2:0] j;
        case (j)
            3'd0: ord = 3'd0;  3'd1: ord = 3'd4;  3'd2: ord = 3'd2;  3'd3: ord = 3'd6;
            3'd4: ord = 3'd7;  3'd5: ord = 3'd3;  3'd6: ord = 3'd5;  default: ord = 3'd1;
        endcase
    endfunction

    // clamp a (W+1)-bit value to WO bits
    function signed [WO-1:0] clampwo;
        input signed [W:0] r;
        begin
            if (r > ((1 <<< (WO-1)) - 1))      clampwo = (1 <<< (WO-1)) - 1;
            else if (r < -(1 <<< (WO-1)))      clampwo = -(1 <<< (WO-1));
            else                               clampwo = r[WO-1:0];
        end
    endfunction

    // ---------------- engine ----------------
    wire                 eng_in_valid;
    wire [8*W-1:0]       eng_x;
    wire                 yv_eng;
    wire [8*W-1:0]       eng_y;
    wire                 eng_busy;

    dct8_pipe #(.W(W)) u_eng (
        .clk(clk), .rst_n(rst_n), .in_valid(eng_in_valid), .x_flat(eng_x),
        .busy(eng_busy), .y_valid(yv_eng), .y_flat(eng_y));

    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1) begin : G_IN
            assign eng_x[g*W +: W] = xbuf[g];
        end
    endgenerate

    // y_valid seen by the controller: row pass waits for the TSC pipeline as well
    reg [TSC_LAT-1:0] yvd;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) yvd <= 0;
        else        yvd <= {yvd[TSC_LAT-2:0], yv_eng};
    end
    wire y_valid = pass ? yv_eng : yvd[TSC_LAT-1];

    // launch: state 00111 (row) or state 10111 after the read pipeline has drained
    assign eng_in_valid = !out_active &&
                          ((state == S_RDX7) || ((state == S_RDXX7) && (dly == 2'd3)));

    // ---------------- input handshake ----------------
    assign in_ready = (state == S_RDX0) && !out_active;
    wire in_fire  = in_ready && in_valid;
    wire skip_row = (USE_TSC != 0) && (rowi >= 4'd4) && allsim;

    // ---------------- TSC unit ----------------
    wire [8*W-1:0] rep_flat;
    generate
        for (g = 0; g < 8; g = g + 1) begin : G_REP
            reg signed [W-1:0] repg;                       // registered read of the previous row
            always @(posedge clk) repg <= bank[{prev_addr_q, 3'b000} + g];
            assign rep_flat[g*W +: W] = repg;
        end
    endgenerate

    wire first_state = (state == S_WR0);
    wire dec         = !out_active && first_state && y_valid && !pass;
    wire sim_now;
    wire [15:0] thr_unused;

    tsc_unit #(.W(W), .THR_DEF(THR_DEF), .THR_STEP(THR_STEP), .THR_MAX(THR_MAX),
               .USE_TSC(USE_TSC)) u_tsc (
        .clk(clk), .rst_n(rst_n), .dec(dec), .first(rowi == 4'd0),
        .y_flat(eng_y), .rep_flat(rep_flat), .similar(sim_now), .thr(thr_unused));

    // similarity of the row being written, and its bank address
    wire       sim_cur  = !pass && (rowi != 4'd0) && (first_state ? sim_now : sim_r);
    wire [2:0] addr_cur = sim_cur ? prev_addr_q : wr_ptr[2:0];
    wire [2:0] addr_use = first_state ? addr_cur : cur_addr_r;

    // ---------------- write request (one coefficient per Write state) ----------------
    wire       wr_state = (grp == 2'b01) && !out_active && !(first_state && !y_valid);
    wire [2:0] l_c      = ord(idx);
    wire       wr_req   = wr_state && (pass || !sim_cur);
    wire [5:0] wr_addr  = pass ? {l_c, colj} : {addr_use, l_c};
    wire signed [W-1:0] wr_data = eng_y[l_c*W +: W];

    // write pipeline: wq1 select | wq2 scale (column pass: (v+4)>>3) | wq3 clamp | bank
    reg                wq1_v, wq2_v, wq3_v, wq1_p;
    reg [5:0]          wq1_a, wq2_a, wq3_a;
    reg signed [W-1:0] wq1_d;
    reg signed [W:0]   wq2_d;
    reg signed [WO-1:0] wq3_d;
    wire signed [W:0]  wq1_ext = wq1_d;                      // sign-extend
    wire signed [W:0]  wq1_sc  = (wq1_ext + 4) >>> 3;

    // column read pipeline: ra_q (address) | rd_q (bank data) | xbuf
    wire issue = (grp == 2'b10) && !out_active && ((idx != 3'd7) || (dly == 2'd0));
    reg [5:0]           ra_q;
    reg [2:0]           ri1, ri2;
    reg                 rv1, rv2;
    reg signed [WO-1:0] rd_q;

    // ---------------- outputs ----------------
    assign out_valid = out_active && (out_wait == 3'd0);
    assign out_last  = out_valid && (out_cnt == 4'd7);
    generate
        for (g = 0; g < 8; g = g + 1) begin : G_OUT
            assign out_row[g*WO +: WO] = bypass_blk ? ((out_cnt == 4'd0) ? bank[g] : {WO{1'b0}})
                                                    : bank[{out_cnt[2:0], 3'b000} + g];
        end
    endgenerate

    // ---------------- controller + datapath registers ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_RDX0; pass <= 1'b0; out_active <= 1'b0; bypass_blk <= 1'b0;
            rowi <= 0; colj <= 0; out_cnt <= 0; out_wait <= 0; dly <= 0;
            allsim <= 1'b1; sim_r <= 1'b0; wr_ptr <= 0; cur_addr_r <= 0; prev_addr_q <= 0;
            rowreg <= 64'd0;
            wq1_v <= 1'b0; wq2_v <= 1'b0; wq3_v <= 1'b0; rv1 <= 1'b0; rv2 <= 1'b0;
            stat_dct_ops <= 0; stat_blocks <= 0; stat_bypass_blocks <= 0;
        end else begin
            // ---------- datapath pipelines (always running) ----------
            wq1_v <= wr_req;  wq1_a <= wr_addr;  wq1_d <= wr_data;  wq1_p <= pass;
            wq2_v <= wq1_v;   wq2_a <= wq1_a;    wq2_d <= wq1_p ? wq1_sc : wq1_ext;
            wq3_v <= wq2_v;   wq3_a <= wq2_a;    wq3_d <= clampwo(wq2_d);
            if (wq3_v) bank[wq3_a] <= wq3_d;

            ra_q <= {addr_map[idx], colj};  ri1 <= idx;  rv1 <= issue;
            rd_q <= bank[ra_q];             ri2 <= ri1;  rv2 <= rv1;
            if (rv2) xbuf[ri2] <= rd_q;

            if (eng_in_valid) stat_dct_ops <= stat_dct_ops + 1;

            // ---------- controller ----------
            if (out_active) begin
                // result emission (not part of the 24 states)
                if (out_wait != 3'd0) begin
                    out_wait <= out_wait - 1;
                end else begin
                    out_cnt <= out_cnt + 1;
                    if (out_cnt == 4'd7) begin
                        out_active <= 1'b0; out_cnt <= 0; bypass_blk <= 1'b0;
                        stat_blocks <= stat_blocks + 1;
                    end
                end
            end else begin
                case (grp)
                // ===================== 00000-00111 : Read x(0..7) =====================
                2'b00: begin
                    if (idx == 3'd0) begin
                        if (in_fire) begin
                            if (skip_row) begin
                                // rows 4..7 of a similar block are accepted but never computed
                                if (rowi == 4'd7) begin
                                    // column shortcut: identical rows -> only the DC row is non-zero
                                    bypass_blk <= 1'b1;
                                    stat_bypass_blocks <= stat_bypass_blocks + 1;
                                    out_active <= 1'b1; out_cnt <= 0; out_wait <= 0;
                                    rowi <= 0; wr_ptr <= 0;
                                end else begin
                                    rowi <= rowi + 1;
                                end
                            end else begin
                                rowreg  <= in_row;
                                xbuf[0] <= {{(W-8){in_row[7]}}, in_row[7:0]};
                                state   <= state + 1;
                            end
                        end
                    end else begin
                        if (idx != 3'd7)
                            xbuf[idx] <= {{(W-8){rowreg[idx*8+7]}}, rowreg[idx*8 +: 8]};
                        if (idx == 3'd6)
                            xbuf[7] <= {{(W-8){rowreg[63]}}, rowreg[63:56]};
                        state <= (idx == 3'd7) ? S_WR0 : state + 1;
                    end
                end
                // ============ 01000-01111 : Read x'(i) / Write X(ord(i)) ============
                2'b01: begin
                    if (first_state && !y_valid) begin
                        // wait for engine + TSC pipelines
                    end else begin
                        if (!pass && first_state) begin
                            sim_r       <= (rowi != 4'd0) && sim_now;      // Similarity register
                            addr_map[rowi[2:0]] <= addr_cur;               // address generator
                            cur_addr_r  <= addr_cur;
                            prev_addr_q <= addr_cur;
                            if (!sim_cur) wr_ptr <= wr_ptr + 1;
                            if (rowi == 4'd0)  allsim <= 1'b1;
                            else if (!sim_now) allsim <= 1'b0;
                        end

                        if (idx != 3'd7) begin
                            state <= state + 1;
                        end else if (!pass) begin
                            rowi <= rowi + 1;
                            if (rowi == 4'd7) begin
                                pass <= 1'b1; colj <= 0; state <= S_RDXX0;
                            end else begin
                                state <= S_RDX0;
                            end
                        end else begin
                            if (colj == 3'd7) begin
                                pass <= 1'b0; rowi <= 0; wr_ptr <= 0;
                                out_active <= 1'b1; out_cnt <= 0; out_wait <= 3'd5;
                                state <= S_RDX0;
                            end else begin
                                colj <= colj + 1; state <= S_RDXX0;
                            end
                        end
                    end
                end
                // ================ 10000-10111 : Read x''(0..7) ================
                2'b10: begin
                    if (idx != 3'd7) begin
                        state <= state + 1;
                    end else if (dly == 2'd3) begin
                        dly <= 2'd0; state <= S_WR0;          // engine launched in this cycle
                    end else begin
                        dly <= dly + 1;                       // wait for the read pipeline
                    end
                end
                default: state <= S_RDX0;
                endcase
            end
        end
    end
endmodule
