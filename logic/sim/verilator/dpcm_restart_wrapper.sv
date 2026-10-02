`timescale 1ns/1ps

module dpcm_restart_wrapper(
    input logic clk,
    input logic nrst,
    input logic [7:0] data0,
    input logic [7:0] x0,
    input logic yeq0_0,
    input logic frame_end0,
    input logic req0,
    output wire residual_valid,
    output wire signed [consts::SQ_SIZE-1:0] residual_q,
    output wire [1:0] residual_sel,
    output wire line_write_en,
    output wire [9:0] line_write_addr
);
    pixel_t pixels[3];
    assign pixels[0].data = data0;
    assign pixels[0].x = x0;
    assign pixels[0].yeq0 = yeq0_0;
    assign pixels[0].frame_end = frame_end0;
    assign pixels[0].req_valid = req0;
    assign pixels[1] = '0;
    assign pixels[2] = '0;

    sdp8_port_if mem_ro();
    sdp8_port_if mem_wo();
    SDP8x1024 linebuf(
        .clk_r(clk), .port_r(mem_ro), .clk_w(clk), .port_w(mem_wo)
    );
    res_t residual;
    DPCM3_PIPELINE dut(
        .nrst(nrst), .clk(clk), .pixel_in(pixels),
        .mem_ro(mem_ro), .mem_wo(mem_wo), .res_out(residual)
    );
    assign residual_valid = residual.valid;
    assign residual_q = residual.res_q;
    assign residual_sel = residual.sel;
    assign line_write_en = mem_wo.rw_en;
    assign line_write_addr = mem_wo.addr;
endmodule
