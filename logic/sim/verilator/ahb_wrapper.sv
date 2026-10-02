`timescale 1ns/1ps

module ahb_wrapper(
    input logic clk,
    input logic nrst,
    input logic stop_request,
    input logic [15:0] word_data,
    input logic word_valid,
    input logic word_frame_end,
    input logic [1:0] word_sel,
    input logic hreadyout,
    output wire hready,
    output wire hsel,
    output wire [1:0] htrans,
    output wire [2:0] hsize,
    output wire [2:0] hburst,
    output wire hwrite,
    output wire [31:0] haddr,
    output wire [31:0] hwdata,
    output wire [2:0] interrupts,
    output wire [2:0] frame_ends,
    output wire [8:0] wr_ptr,
    output wire [8:0] rd_ptr,
    output wire enqueue_valid,
    output wire drain_done,
    output wire reset_clean
);
    packed16_t word_in;
    ahb_master_if ahb();
    assign word_in = {word_data, word_valid, word_frame_end, word_sel};
    assign ahb.hreadyout = hreadyout;
    assign ahb.hresp = 1'b0;
    assign ahb.hrdata = 32'd0;

    AHB_MEM32_PIPELINE dut(
        .nRST(nrst), .SYSCLK(clk), .stop_request(stop_request),
        .word_in(word_in), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_ends),
        .drain_done(drain_done)
    );

    assign hready = ahb.hready;
    assign hsel = ahb.hsel;
    assign htrans = ahb.htrans;
    assign hsize = ahb.hsize;
    assign hburst = ahb.hburst;
    assign hwrite = ahb.hwrite;
    assign haddr = ahb.haddr;
    assign hwdata = ahb.hwdata;
    assign wr_ptr = dut.wr_ptr;
    assign rd_ptr = dut.rd_ptr;
    assign enqueue_valid = dut.enqueue_valid;
    // Observe resettable ownership only; payload registers deliberately have no reset.
    assign reset_clean = dut.wr_ptr == 0 && dut.rd_ptr == 0 &&
                         !dut.enqueue_valid && !dut.pending_valid0 &&
                         !dut.pending_valid1 && !dut.pending_valid2 &&
                         !dut.read_wait0 && !dut.read_wait1 && !dut.read_delivery &&
                         !dut.fetch_valid && !dut.dispatch_valid && !dut.command_valid &&
                         dut.bus_state == 0 && interrupts == 0 && frame_ends == 0;
endmodule
