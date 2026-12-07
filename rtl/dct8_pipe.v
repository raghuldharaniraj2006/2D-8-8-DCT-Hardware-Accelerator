// -----------------------------------------------------------------------------
// Deeply pipelined 8-point Loeffler DCT engine (paper Fig. 3): 11 multipliers, 29 adders.
// Timing-optimised: every register stage contains AT MOST ONE adder or ONE multiplier.
//   * multipliers: product registered right after the multiplier (DSP48 MREG)
//   * the +2048 rounding is moved after the multiply:  (x+2048)>>12 == ((x>>11)+1)>>1
//   * SSU (Safe Scaling Unit) = register + cheap saturation (sign-extension test)
// Ports identical to the previous version; only the latency changed (y_valid at T+9).
//
//   R0 inputs | R1 s,d | R2 a, odd pre-adds | R3 even X0,X4 + odd products
//   R4 even products + odd sums | R5 even sums + odd u | R6 X2,o1e + odd p,q,e3,e5
//   R7 X6,X1,X7 + sqrt2 products | R8 X3,X5          y_valid = cycle after R8 loads
// Stage registers load only when a valid token passes, so every output keeps its
// value until the next token reaches that stage (>= 25 cycles later in this design).
// Bit-exact with dct_model.py::dct8()  (checked by check_stages.py).
// -----------------------------------------------------------------------------
module dct8_pipe #(
    parameter W = 16
)(
    input                        clk,
    input                        rst_n,
    input                        in_valid,
    input  signed [8*W-1:0]      x_flat,
    output                       busy,
    output                       y_valid,
    output signed [8*W-1:0]      y_flat       // y_flat[k*W +: W] = X[k]
);
    localparam PW = W + 20;                 // product width
    localparam XW = W + 3;                  // bits [29:11] of a product sum
    localparam signed [W-1:0] MAXV = {1'b0, {(W-1){1'b1}}};
    localparam signed [W-1:0] MINV = {1'b1, {(W-1){1'b0}}};

    // Q12 constants (see dct_model.py)
    localparam signed [17:0] MCA = 3406;   localparam signed [17:0] M1A = -5681; localparam signed [17:0] M2A = 1130;   // 3pi/16
    localparam signed [17:0] MCB = 4017;   localparam signed [17:0] M1B = -4816; localparam signed [17:0] M2B = 3218;   // 1pi/16
    localparam signed [17:0] MCE = 5352;   localparam signed [17:0] M1E = -3135; localparam signed [17:0] M2E = 7568;   // sqrt2*2pi/16
    localparam signed [17:0] SQ2 = 5793;

    // ---------------- SSU saturation (sign-extension tests, 1 LUT level) ----------------
    function signed [W-1:0] sat1;           // W+1 bit input
        input signed [W:0] v;
        begin
            if (v[W] != v[W-1]) sat1 = v[W] ? MINV : MAXV;
            else                sat1 = v[W-1:0];
        end
    endfunction
    function signed [W-1:0] sat2;           // W+2 bit input
        input signed [W+1:0] v;
        begin
            if ((v[W+1] == v[W]) && (v[W] == v[W-1])) sat2 = v[W-1:0];
            else                                      sat2 = v[W+1] ? MINV : MAXV;
        end
    endfunction
    function signed [W-1:0] sat3;           // W+3 bit input
        input signed [W+2:0] v;
        begin
            if ((v[W+2] == v[W+1]) && (v[W+1] == v[W]) && (v[W] == v[W-1])) sat3 = v[W-1:0];
            else                                                            sat3 = v[W+2] ? MINV : MAXV;
        end
    endfunction

    // ---------------- valid tokens ----------------
    reg [8:0] v;                            // v[k] : stage-k register holds valid data
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) v <= 9'd0;
        else        v <= {v[7:0], in_valid};
    end
    assign busy    = |v;
    assign y_valid = v[8];

    // ---------------- R0 : inputs ----------------
    reg signed [W-1:0] q0, q1, q2, q3, q4, q5, q6, q7;
    always @(posedge clk) if (in_valid) begin
        q0 <= x_flat[0*W +: W];  q1 <= x_flat[1*W +: W];
        q2 <= x_flat[2*W +: W];  q3 <= x_flat[3*W +: W];
        q4 <= x_flat[4*W +: W];  q5 <= x_flat[5*W +: W];
        q6 <= x_flat[6*W +: W];  q7 <= x_flat[7*W +: W];
    end

    // ---------------- R1 : input butterflies ----------------
    wire signed [W:0] s0w = q0 + q7;
    wire signed [W:0] s1w = q1 + q6;
    wire signed [W:0] s2w = q2 + q5;
    wire signed [W:0] s3w = q3 + q4;
    wire signed [W:0] d0w = q0 - q7;
    wire signed [W:0] d1w = q1 - q6;
    wire signed [W:0] d2w = q2 - q5;
    wire signed [W:0] d3w = q3 - q4;
    reg signed [W-1:0] s0, s1, s2, s3, d0, d1, d2, d3;
    always @(posedge clk) if (v[0]) begin
        s0 <= sat1(s0w); s1 <= sat1(s1w); s2 <= sat1(s2w); s3 <= sat1(s3w);
        d0 <= sat1(d0w); d1 <= sat1(d1w); d2 <= sat1(d2w); d3 <= sat1(d3w);
    end

    // ---------------- R2 : even butterflies, odd rotator pre-adds ----------------
    wire signed [W:0] a0w = s0 + s3;
    wire signed [W:0] a1w = s1 + s2;
    wire signed [W:0] a2w = s1 - s2;
    wire signed [W:0] a3w = s0 - s3;
    reg signed [W-1:0] a0, a1, a2, a3;
    reg signed [W-1:0] dA0, dA3, dB1, dB2;
    reg signed [W:0]   sabA, sabB;
    always @(posedge clk) if (v[1]) begin
        a0 <= sat1(a0w); a1 <= sat1(a1w); a2 <= sat1(a2w); a3 <= sat1(a3w);
        sabA <= d0 + d3;  sabB <= d1 + d2;
        dA0 <= d0; dA3 <= d3; dB1 <= d1; dB2 <= d2;
    end

    // ---------------- R3 : even X0,X4 final, even pre-add, odd products ----------------
    wire signed [W:0] x0w = a0 + a1;
    wire signed [W:0] x4w = a0 - a1;
    reg signed [W-1:0] X0r, X4r, ea3, ea2;
    reg signed [W:0]   sabE;
    (* use_dsp = "yes" *) reg signed [PW-1:0] mAt, mAp0, mAp1, mBt, mBp0, mBp1;
    always @(posedge clk) if (v[2]) begin
        X0r <= sat1(x0w); X4r <= sat1(x4w);
        sabE <= a3 + a2;  ea3 <= a3; ea2 <= a2;
        mAt  <= MCA * sabA;   mAp0 <= M1A * dA3;   mAp1 <= M2A * dA0;     // rotator A (d0,d3)
        mBt  <= MCB * sabB;   mBp0 <= M1B * dB2;   mBp1 <= M2B * dB1;     // rotator B (d1,d2)
    end

    // ---------------- R4 : even products, odd product sums (bits [29:11]) ----------------
    wire signed [PW-1:0] sumA0 = mAt + mAp0;
    wire signed [PW-1:0] sumA1 = mAt - mAp1;
    wire signed [PW-1:0] sumB0 = mBt + mBp0;
    wire signed [PW-1:0] sumB1 = mBt - mBp1;
    (* use_dsp = "yes" *) reg signed [PW-1:0] mEt, mEp0, mEp1;
    reg signed [XW-1:0] xA0, xA1, xB0, xB1;
    always @(posedge clk) if (v[3]) begin
        mEt <= MCE * sabE;  mEp0 <= M1E * ea2;  mEp1 <= M2E * ea3;        // even rotator
        xA0 <= sumA0[11 +: XW];  xA1 <= sumA1[11 +: XW];
        xB0 <= sumB0[11 +: XW];  xB1 <= sumB1[11 +: XW];
    end

    // ---------------- R5 : even product sums, odd rounding + SSU -> u0..u3 ----------------
    wire signed [PW-1:0] sumE0 = mEt + mEp0;
    wire signed [PW-1:0] sumE1 = mEt - mEp1;
    wire signed [XW-1:0] rA0 = xA0 + 1;
    wire signed [XW-1:0] rA1 = xA1 + 1;
    wire signed [XW-1:0] rB0 = xB0 + 1;
    wire signed [XW-1:0] rB1 = xB1 + 1;
    wire signed [W+1:0]  u0w = rA0 >>> 1;
    wire signed [W+1:0]  u1w = rA1 >>> 1;
    wire signed [W+1:0]  u2w = rB0 >>> 1;
    wire signed [W+1:0]  u3w = rB1 >>> 1;
    reg signed [XW-1:0] xE0, xE1;
    reg signed [W-1:0]  u0, u1, u2, u3;
    always @(posedge clk) if (v[4]) begin
        xE0 <= sumE0[11 +: XW];  xE1 <= sumE1[11 +: XW];
        u0 <= sat2(u0w); u1 <= sat2(u1w); u2 <= sat2(u2w); u3 <= sat2(u3w);
    end

    // ---------------- R6 : X2, o1e ; odd butterflies ----------------
    wire signed [XW-1:0] rE0 = xE0 + 1;
    wire signed [XW-1:0] rE1 = xE1 + 1;
    wire signed [W+1:0]  x2w = rE0 >>> 1;
    wire signed [W+1:0]  o1w = rE1 >>> 1;
    reg signed [W-1:0] X2r;
    reg signed [W+1:0] o1e;
    reg signed [W:0]   pe, qo, e3, e5;
    always @(posedge clk) if (v[5]) begin
        X2r <= sat2(x2w);  o1e <= o1w;
        pe <= u0 + u3;  qo <= u1 + u2;  e3 <= u0 - u3;  e5 <= u1 - u2;
    end

    // ---------------- R7 : X6, X1, X7 ; sqrt2 products ----------------
    wire signed [W+2:0] x6w = -o1e;
    wire signed [W+1:0] x1w = pe + qo;
    wire signed [W+1:0] x7w = pe - qo;
    reg signed [W-1:0] X6r, X1r, X7r;
    (* use_dsp = "yes" *) reg signed [PW-1:0] mS3, mS5;
    always @(posedge clk) if (v[6]) begin
        X6r <= sat3(x6w);  X1r <= sat2(x1w);  X7r <= sat2(x7w);
        mS3 <= SQ2 * e3;   mS5 <= SQ2 * e5;
    end

    // ---------------- R8 : X3, X5 ----------------
    wire signed [XW-1:0] hS3 = mS3[11 +: XW];
    wire signed [XW-1:0] hS5 = mS5[11 +: XW];
    wire signed [XW-1:0] rS3 = hS3 + 1;
    wire signed [XW-1:0] rS5 = hS5 + 1;
    wire signed [W+1:0]  x3w = rS3 >>> 1;
    wire signed [W+1:0]  x5w = rS5 >>> 1;
    reg signed [W-1:0] X3r, X5r;
    always @(posedge clk) if (v[7]) begin
        X3r <= sat2(x3w);  X5r <= sat2(x5w);
    end

    assign y_flat = {X7r, X6r, X5r, X4r, X3r, X2r, X1r, X0r};
endmodule
