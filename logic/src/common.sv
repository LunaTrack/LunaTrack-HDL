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

    // localparam int NEAR = 2; // quantization parameter
	// localparam int NEAR_DENOM = 2 * NEAR + 1;
    // localparam int SQ_SIZE = $clog2((255 + NEAR) / NEAR_DENOM + 1) + 1;

    localparam int QUANT_STRENGTH = 2;
    localparam int SQ_SIZE = $clog2(((255 + (1 << (consts::QUANT_STRENGTH - 1))) >> consts::QUANT_STRENGTH) + 1) + 1; // +1 because signed. +1 in the clog2 term because it is max "valid" value. not boundary.

    localparam int K = 2; // RICE param K

    // legacy
    // localparam int ROWBUFFER_SIZE = 256; // >= FRAME_SIZE
    // localparam int DMA_FIFO_SIZE = 256; // + 1 is just here for ceil division
    // localparam int DMAC_BURST_SIZE = 4;
endpackage

// NEAR-Quantized 9-bit DPCM residual size (signed)
typedef logic signed[consts::SQ_SIZE-1:0] sqsize;
// same as above but zig-zag encoded. so just unsigned. same bit width.
typedef logic[consts::SQ_SIZE-1:0] uqsize;

// same naming as above size<n>. but that can hold consts::FRAME_SIZE 
typedef logic[$clog2(consts::FRAME_SIZE)-1:0] fsize;

// not really used? naming is also bad
// memory address size (M9K)
typedef logic[9:0] msize8;  // 8-bit word
typedef logic[8:0] msize16; // 16-bit word
