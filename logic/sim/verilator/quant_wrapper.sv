`timescale 1ps/1ps

module quant_wrapper(
    input logic clk, nrst, valid_in,
    input logic [1:0] sel_in,
    input logic [7:0] x, predictor,
    output logic valid_out,
    output logic signed [31:0] quantized,
    output logic [7:0] reconstructed,
    output logic [1:0] sel_out,
    output logic [31:0] near_value, near_denom, latency, sq_size
);
    squant res_q;
    assign quantized = 32'($signed(res_q));
    assign near_value = consts::NEAR;
    assign near_denom = consts::NEAR_DENOM;
    assign latency = consts::DPCM_QUANT_LATENCY;
    assign sq_size = consts::SQ_SIZE;

    DPCM_QUANT dut(
        .nrst(nrst), .clk(clk), .valid_in(valid_in), .sel_in(sel_in),
        .x(x), .x_hat(predictor), .valid_out(valid_out), .res_q(res_q),
        .x_recon(reconstructed), .sel_out(sel_out)
    );
endmodule
