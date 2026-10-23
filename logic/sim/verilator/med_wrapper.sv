`timescale 1ps/1ps

// Scalar ports only; stimulus, clocking and scoreboarding live in test_med.cpp.
module med_wrapper(
    input logic clk, nrst,
    input logic [7:0] a, b, c,
    input logic xeq0, yeq0, valid_in,
    input logic [1:0] sel_in,
    output logic [7:0] x_hat,
    output logic valid_out,
    output logic [1:0] sel_out,
    output int unsigned latency
);
    MED_PREDICTOR dut(
        .nrst(nrst), .clk(clk), .sel_in(sel_in), .valid_in(valid_in),
        .a(a), .b(b), .c(c), .xeq0(xeq0), .yeq0(yeq0),
        .x_hat(x_hat), .valid_out(valid_out), .sel_out(sel_out)
    );
    assign latency = $bits(dut.valid_chain);
endmodule
