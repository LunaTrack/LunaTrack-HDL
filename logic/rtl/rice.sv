// Variable-length Rice codeword.  The codec caps each codeword at sixteen
// bits, including the fixed-width escape, so no 32-bit transport is needed.
interface var16_if;
    u16 d;
    size16 length;
    boolean valid;
    boolean frame_end;
endinterface

/* 
    RICE encode module
    inputs NEAR-quantized residual
    outputs only up to 16 bits (clamps to 16 bits with an escape code)

    JPEG-LS style RICE. q bits of 0, 1 as separator, and r
    000...000|1|rrr...rrrr (q + 1 + K bits)
*/
module RICE_VAR16(
    input logic nRST,
    input logic CLK,

    residual_if residual,

    var16_if output_data
);
    uqsize residual_u;

    // Zig-Zag encoding. RICE only accepts positive integer.
    // << 1 multiplies residual by two, and last term xor is to set even/odd (-1 when negative, 0 when positive)
    // So it maps positive to even numbers, negative to odd numbers
    assign residual_u =
        (residual.data << 1) ^
        {consts::SQ_SIZE{residual.data[consts::SQ_SIZE-1]}};

    logic[consts::SQ_SIZE-consts::K-1:0] q;
    logic[consts::K-1:0] r;

    assign q = residual_u >> consts::K;
    assign r = residual_u[consts::K-1:0];

    // We will use escape code to avoid codewords bigger than 16 bits.
    // if q < Q_THRESH, just rice-code it. otherwise, just output Q_THRESH bits of 0, and SQ_SIZE bits of raw residual
    localparam int MAX_CODE_BITS = 16;
    localparam int Q_THRESH = MAX_CODE_BITS - consts::SQ_SIZE;

    u16 rice_codeword;
    size16 rice_len;

    always_comb begin
        if (q < Q_THRESH) begin
            // we dont need to generate bunch of 0 with mask or something. just do it and other bits are 0
            rice_codeword = (1 << consts::K) | r;
            rice_len = q + 1 + consts::K;
        end else begin
            // The raw zig-zag residual occupies the low SQ_SIZE bits; the
            // remaining escape bits are zero.  Since normal lengths stop
            // below MAX_CODE_BITS, the fixed length identifies an escape.
            rice_codeword = unsigned'(residual_u); // prevent sign extend
            rice_len = MAX_CODE_BITS;
        end
    end

    u16 buf_reg;
    size16 buf_len;
    boolean buf_valid;
    boolean buf_frame_end;
    
    // we buffer here. why? because of TIMINGGGGGGGGGGGGGGGGGGG VIOLAAAAAAATIONNNNNNNNN
    // i have some stress issues
    always_ff @(posedge CLK or negedge nRST)
        if (!nRST) begin
            buf_reg <= 0;
            buf_len <= 0;
            buf_valid <= 0;
            buf_frame_end <= 0;

            output_data.d <= 0;
            output_data.length <= 0;
            output_data.valid <= 0;
            output_data.frame_end <= 0;
        end else begin
            buf_reg <= rice_codeword;
            buf_len <= rice_len;
            buf_valid <= residual.valid;
            buf_frame_end <= residual.frame_end;

            output_data.d <= buf_reg;
            output_data.length <= buf_len;
            output_data.valid <= buf_valid;
            output_data.frame_end <= buf_frame_end;
        end
endmodule

// Named contracts for the shared serialized entropy path.
interface rice_work_if;
    logic valid;
    logic [1:0] stream_id;
    sqsize residual;
    boolean frame_end;
endinterface

interface rice_code_if;
    logic valid;
    logic [1:0] stream_id;
    u16 bits;
    size16 length;
    boolean frame_end;
endinterface

// One shared combinational Rice encoder. The controller in bitpacker.sv
// schedules one work item at a time and retains stream-local packing state.
module RICE_ENCODE_STAGE(
    rice_work_if input_work,
    rice_code_if output_code
);
    localparam int MAX_CODE_BITS = 16;
    localparam int Q_THRESH = MAX_CODE_BITS - consts::SQ_SIZE;
    uqsize zigzag;
    logic [consts::SQ_SIZE-consts::K-1:0] quotient;
    logic [consts::K-1:0] remainder;

    always_comb begin
        zigzag = (input_work.residual << 1) ^
                 {consts::SQ_SIZE{input_work.residual[consts::SQ_SIZE-1]}};
        quotient = zigzag >> consts::K;
        remainder = zigzag[consts::K-1:0];
        output_code.valid = input_work.valid;
        output_code.stream_id = input_work.stream_id;
        output_code.frame_end = input_work.frame_end;
        if (quotient < Q_THRESH) begin
            output_code.bits = (1 << consts::K) | remainder;
            output_code.length = quotient + 1 + consts::K;
        end else begin
            output_code.bits = unsigned'(zigzag);
            output_code.length = MAX_CODE_BITS;
        end
    end
endmodule
