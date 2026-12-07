// -----------------------------------------------------------------------------
// IO-reduced top for ordinary (non out-of-context) synthesis / implementation.
// dct2d_tsc has 262 ports (64 in_row + 96 out_row + 3x32 statistics + 6 control),
// which exceeds the 200 bonded IOs of xc7z020clg484 ("Bonded IOB 131%").
// This wrapper exposes only the data/handshake ports (166 ports) and leaves the
// statistics counters unconnected, so they are removed during synthesis.
// The DCT design inside is unchanged.
// -----------------------------------------------------------------------------
module dct2d_top (
    input          clk,
    input          rst_n,
    input          in_valid,
    output         in_ready,
    input  [63:0]  in_row,
    output         out_valid,
    output         out_last,
    output [95:0]  out_row
);
    dct2d_tsc u_core (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_row(in_row),
        .out_valid(out_valid), .out_last(out_last), .out_row(out_row),
        .stat_dct_ops(), .stat_blocks(), .stat_bypass_blocks());
endmodule
