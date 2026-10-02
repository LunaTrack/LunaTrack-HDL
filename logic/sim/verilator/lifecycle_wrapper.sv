`timescale 1ns/1ps

// Standalone lifecycle probe. The camera clock is intentionally tied low so
// STOP must complete from SYSCLK alone and capture reset assertion cannot rely
// on a PCLK edge.
module lifecycle_wrapper(
    input logic clk,
    input logic nrst,
    input logic stabilized,
    input logic drain_done,
    output wire capture_nrst,
    output wire writer_nrst,
    output wire stop_request,
    output wire capture_running,
    output wire capture_stopped,
    output wire [1:0] capture_state,
    output wire pixel_req_valid
);
    dvp_if camera();
    assign camera.PCLK = 1'b0;
    assign camera.VSYNC = 1'b0;
    assign camera.HSYNC = 1'b0;
    assign camera.D = 8'h00;

    pixel_t pixel;
    CAPTURE_LIFECYCLE lifecycle(
        .SYSCLK(clk),
        .resetn(nrst),
        .cam_stabilized(stabilized),
        .drain_done(drain_done),
        .capture_nrst(capture_nrst),
        .writer_nrst(writer_nrst),
        .stop_request(stop_request),
        .capture_running(capture_running),
        .capture_stopped(capture_stopped),
        .capture_state(capture_state)
    );
    DVP_CAPTURE capture(
        .nRST(capture_nrst),
        .frame_stabilized(capture_running),
        .dvp(camera),
        .pixel(pixel)
    );
    assign pixel_req_valid = pixel.req_valid;
endmodule
