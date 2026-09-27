// Configuration and common types/interfaces/consts

// i dont like logic[a:b]. lets use rust style
typedef logic[1:0] u2;
typedef logic[7:0] u8;
typedef logic[8:0] u9;
typedef logic[9:0] u10;
typedef logic[13:0] u14;
typedef logic[14:0] u15;
typedef logic[15:0] u16;
typedef logic[16:0] u17;
typedef logic[17:0] u18;
typedef logic[31:0] u32;
typedef logic[63:0] u64;
typedef logic signed[8:0] s9;
typedef logic signed[9:0] s10;

// this is quite different from rust. size<n> means type of unsigned counter that can hold integer `n`
typedef logic[4:0] size16;
typedef logic[5:0] size32;
typedef logic[6:0] size64;

typedef logic boolean; // simple. theres `bool` but thats different from logic

package consts;
    localparam int FRAME_SIZE = 224; // not actual frame size in bytes. but pixels in row. the camera must be configured to output FRAME_SIZE x FRAME_SIZE pixels per frame

    localparam int NEAR = 2; // maximum absolute reconstruction error
    localparam int NEAR_DENOM = 2 * NEAR + 1;
    localparam int SQ_SIZE = $clog2((255 + NEAR) / NEAR_DENOM + 1) + 1;
    localparam int DPCM_QUANT_LATENCY = 4; // subtract, ROM, candidates/output FF, select

    localparam int K = 2; // RICE param K

endpackage

// NEAR-Quantized 9-bit DPCM residual size (signed)
typedef logic signed[consts::SQ_SIZE-1:0] squant;
// same as above but zig-zag encoded. so just unsigned. same bit width.
typedef logic[consts::SQ_SIZE-1:0] uquant;

// Tagged packets for the shared three-camera DPCM/entropy pipeline.
typedef struct packed {
    squant res_q;
    boolean valid;
    boolean frame_end;
    u2 sel;
} res_t;

typedef struct packed {
    u16 d;
    size16 length;
    boolean valid;
    boolean frame_end;
    u2 sel;
} var16_t;

typedef struct packed {
    u16 d;
    boolean valid;
    boolean frame_end;
    u2 sel;
} packed16_t;

// same naming as above size<n>. but that can hold consts::FRAME_SIZE 
typedef logic[$clog2(consts::FRAME_SIZE)-1:0] fsize;

// not really used? naming is also bad
// memory address size (M9K)
typedef logic[9:0] msize8;  // 8-bit word
typedef logic[8:0] msize16; // 16-bit word

// Register with an optional load enable. Synthesis may use a clock enable
// or a data mux. Reset control state; unreset payload is owned by valid bits.
module LOAD_REGISTER #(
    parameter integer WIDTH = 1,
    parameter bit RESETTABLE = 1,
    parameter logic [WIDTH-1:0] RESET_VALUE = '0
)(
    input logic clk, nrst, load,
    input logic [WIDTH-1:0] d,
    output logic [WIDTH-1:0] q
);
    if (RESETTABLE) begin : resettable
        always_ff @(posedge clk or negedge nrst)
            if (!nrst) q <= RESET_VALUE;
            else if (load) q <= d;
    end else begin : payload
        always_ff @(posedge clk)
            if (load) q <= d;
    end
endmodule
