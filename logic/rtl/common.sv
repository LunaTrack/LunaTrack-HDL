// Configuration and common types/interfaces/consts

// i dont like logic[a:b]. lets use rust style
typedef logic[1:0] u2;
typedef logic[7:0] u8;
typedef logic[8:0] u9;
typedef logic[9:0] u10;
typedef logic[12:0] u13;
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

    localparam int NEAR = 3; // maximum absolute reconstruction error, not a quantizer step
    localparam int QUANT_MAX = 38; // largest |q|, for |X - P| = 255
    localparam int SQ_SIZE = $clog2(QUANT_MAX + 1) + 1;
    localparam int DPCM_QUANT_LATENCY = 4; // subtract, ROM, candidates/output FF, select

    localparam int K = 0; // RICE param K

    // Non-uniform quantizer bins (docs/SHARED_IMAGE_CODEC.md): |X - P| of
    // 0-1, 2-4 and 5-9 map to |q| 0, 1 and 2, then every 7 values to the next
    // |q|. The fine bins near zero keep smooth gradients from banding.
    function automatic int quant_magnitude(input int residual_magnitude);
        if (residual_magnitude <= 1) return 0;
        if (residual_magnitude <= 4) return 1;
        if (residual_magnitude <= 9) return 2;
        return (residual_magnitude + 11) / 7;
    endfunction

    // Reconstruction offset of |q|: the bin centre, at most NEAR from any
    // residual in the bin.
    function automatic int quant_offset(input int magnitude);
        if (magnitude == 0) return 0;
        if (magnitude == 1) return 3;
        if (magnitude == 2) return 7;
        return 7 * magnitude - 8;
    endfunction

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
    boolean frame_bad; // with frame_end: end the frame with the long delimiter
    u2 sel;
} res_t;

typedef struct packed {
    u16 d;
    size16 length;
    boolean valid;
    u2 sel;
} var16_t;

typedef struct packed {
    u16 d;
    boolean valid;
    u2 sel;
} packed16_t;

typedef struct packed {
    u32 d;
    boolean valid;
    u2 sel;
} packed32_t;

// same naming as above size<n>. but that can hold consts::FRAME_SIZE 
typedef logic[$clog2(consts::FRAME_SIZE)-1:0] fsize;