// -----------------------------------------------------------------------------
// Threshold Set and Comparison (TSC) unit - PIPELINED (7 register stages).
//   similar = ( SAD(y,rep) * 2^16  <=  thr * sum|rep| )     (thr in Q16)
// The unit is FREE-RUNNING: y_flat and rep_flat must stay constant for 7 cycles;
// then 'similar' is valid.  (dct2d_tsc.v delays its y_valid by TSC_LAT = 7.)
//   T1 y-rep, |rep|      T2 |y-rep|        T3 pair sums     T4 quad sums
//   T5 SAD, sum|rep|     T6 thr*sum|rep|   T7 compare  -> 'similar'
// The sum|rep| branch only depends on rep (stable long before y), so it needs no
// delay registers.  Bit-exact with dct_model.py::similar()  (check_stages.py).
// Threshold register: reset to THR_DEF on the first row of a block, +THR_STEP
// (max THR_MAX) every time a row is NOT similar.
// -----------------------------------------------------------------------------
module tsc_unit #(
    parameter W        = 16,
    parameter THR_DEF  = 328,    // 0.005 (Q16)
    parameter THR_STEP = 66,     // 0.001
    parameter THR_MAX  = 655,    // 0.010
    parameter USE_TSC  = 1
)(
    input                  clk,
    input                  rst_n,
    input                  dec,        // decision pulse (row result consumed)
    input                  first,      // first row of block -> reset threshold
    input  [8*W-1:0]       y_flat,
    input  [8*W-1:0]       rep_flat,
    output                 similar,
    output reg [15:0]      thr
);
    integer i, j;                      // separate loop variables per always block
    reg signed [W-1:0] rm;             // temp of the mag branch
    reg signed [W-1:0] yv, rs;         // temps of the SAD branch
    reg signed [W:0]   dd   [0:7];     // y - rep
    reg        [W:0]   ra   [0:7];     // |rep|
    reg        [W:0]   ad   [0:7];     // |y - rep|
    reg        [W+1:0] sadA [0:3];
    reg        [W+1:0] magA [0:3];
    reg        [W+2:0] sadB [0:1];
    reg        [W+2:0] magB [0:1];
    reg        [W+3:0] sad, mag, sad_d;
    (* use_dsp = "yes" *) reg [W+19:0] prod;
    reg                sim_q;

    // mag branch (depends only on rep): 4 stages
    always @(posedge clk) begin
        for (i = 0; i < 8; i = i + 1) begin
            rm = rep_flat[i*W +: W];
            ra[i] <= rm[W-1] ? -rm : rm;
        end
        for (i = 0; i < 4; i = i + 1) magA[i] <= ra[2*i] + ra[2*i+1];
        magB[0] <= magA[0] + magA[1];
        magB[1] <= magA[2] + magA[3];
        mag     <= magB[0] + magB[1];
    end

    // SAD branch: T1..T5 (+ multiply T6, compare T7)
    always @(posedge clk) begin
        for (j = 0; j < 8; j = j + 1) begin
            yv = y_flat[j*W +: W];
            rs = rep_flat[j*W +: W];
            dd[j] <= yv - rs;                                   // T1
            ad[j] <= dd[j][W] ? -dd[j] : dd[j];                 // T2
        end
        for (j = 0; j < 4; j = j + 1) sadA[j] <= ad[2*j] + ad[2*j+1];   // T3
        sadB[0] <= sadA[0] + sadA[1];                           // T4
        sadB[1] <= sadA[2] + sadA[3];
        sad     <= sadB[0] + sadB[1];                           // T5
        sad_d   <= sad;
        prod    <= thr * mag;                                   // T6
        sim_q   <= ({sad_d, 16'd0} <= prod) && (USE_TSC != 0);  // T7
    end
    assign similar = sim_q;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) thr <= THR_DEF;
        else if (dec) begin
            if (first)         thr <= THR_DEF;
            else if (!similar) thr <= (thr + THR_STEP > THR_MAX) ? THR_MAX : thr + THR_STEP;
        end
    end
endmodule
