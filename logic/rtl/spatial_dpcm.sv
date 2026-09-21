interface residual_if;
	sqsize data;
    boolean valid;
    boolean frame_end;
endinterface

/* 
    JPEG-LS style MED predictor for DPCM
    inputs pixel position and neighbor pixels and the pixel itself
    returns X_hat
*/
function automatic u8 med_predictor(input fsize pixel_x, pixel_y, input u8 X, A, B, C);
    u8 max_AB, min_AB;
    u9 med_temp;

    if (pixel_y == 0) begin
        if (pixel_x == 0) begin
            return 8'h80; // 0 is maybe fine? but i'd use 0x80.
        end else begin
            return A;
        end
    end else begin
        if (pixel_x == 0) begin
            return B;
        end else begin
            if (A > B) begin
                max_AB = A;
                min_AB = B;
            end else begin
                max_AB = B;
                min_AB = A;
            end

            if (C >= max_AB) begin
                return min_AB;
            end else if (C <= min_AB) begin
                return max_AB;
            end else begin
                // Intermediate overflow could happen so use u9, not u8.
                // MED guarantees this calculation is always positive. thus unsigned operation is fine here.

                med_temp = {1'b0, A} + {1'b0, B} - {1'b0, C};
                
                return med_temp[7:0];
            end
        end
    end
endfunction

// Shared-DPCM token stages need only the border predicates, not both original
// 8-bit DVP coordinates.  The arbiter derives these from its per-camera line
// counter before the token enters the global fetch/MED/quant/writeback pipe.
function automatic u8 med_predictor_flags(input boolean xeq0, yeq0, input u8 A, B, C);
    u8 max_ab;
    u8 min_ab;
    u9 temp;
    begin
        if (yeq0) begin
            if (xeq0) med_predictor_flags = 8'h80;
            else      med_predictor_flags = A;
        end else if (xeq0) begin
            med_predictor_flags = B;
        end else begin
            max_ab = (A > B) ? A : B;
            min_ab = (A > B) ? B : A;
            temp = {1'b0, A} + {1'b0, B} - {1'b0, C};
            if (C >= max_ab)      med_predictor_flags = min_ab;
            else if (C <= min_ab) med_predictor_flags = max_ab;
            else                  med_predictor_flags = temp[7:0];
        end
    end
endfunction

/* 
    quantization logic
    gets signed 9-bit residual and returns signed 9-bit quantized residual
*/
function automatic sqsize quantize(input s9 residual);
    s10 magnitude;
    s10 quantized;

    magnitude = (residual < 0) ? -residual : residual;
    
    // THIS JPEG-LS NEAR IS WAY TOO EXPENSIVEEEEEEE
    // quantized = (magnitude + consts::NEAR) / consts::NEAR_DENOM;
    
    // quantized = (magnitude + (1 << (consts::QUANT_STRENGTH - 1))) >> consts::QUANT_STRENGTH;
    quantized = magnitude >> consts::QUANT_STRENGTH;

    if (residual < 0)
        quantized = -quantized;

    return quantized[consts::SQ_SIZE-1:0];
endfunction

function automatic u8 reconstruct(input sqsize residual_q, input u8 X_hat);
    s10 recon_pixel_tmp;

    // THIS JPEG-LS NEAR IS WAY TOO EXPENSIVEEEEEEE
    // recon_pixel_tmp = $signed({2'b00, X_hat}) + residual_q * consts::NEAR_DENOM;

    s10 residual_recon;
    residual_recon = (s10'(residual_q) <<< consts::QUANT_STRENGTH) + (1 << (consts::QUANT_STRENGTH - 1));
    recon_pixel_tmp = $signed({2'b00, X_hat}) + residual_recon;

    // if (recon_pixel_tmp < 0)
    //     recon_pixel_tmp = 0;
    // else if (recon_pixel_tmp > 255)
    //     recon_pixel_tmp = 255;

    // return recon_pixel_tmp[7:0];

    return recon_pixel_tmp[9] ? 8'd0 : (recon_pixel_tmp[8] ? 8'd255 : recon_pixel_tmp[7:0]);
endfunction

// mem port should run at HSCLK
module SPATIAL_MED_DPCM_NEAR(
	input logic nRST,

    input logic HSCLK,

	pixel_if pixel,
    tdp16_port_if mem,
	
    residual_if residual_out
);
    // why so many split-up PROC states? because of timing huh.
    typedef enum logic[2:0] { READY, LOAD, PROC_MED_L0, PROC_MED_L2, PROC_MED_L3, PROC_WRITE } state_t;

    u8 pixel_data;

    state_t state;

    u8 A, B, C, X;
        
    // basically alias
    // C | B
    // A | X
    assign X = pixel_data;

    u8 X_hat;
    s9 residual;
    sqsize residual_q;
    u8 recon_pixel;

    u9 med_temp;
    u9 med_temp_minus_c;
    sqsize residual_q_tmp;
    sqsize residual_recon;
    s9 residual_now;
    sqsize residual_q_now;
    s10 residual_recon_now;

    u8 max_AB, min_AB;

    boolean AgtB;
    boolean CgteA;
    boolean CgteB;
    boolean ClteA;
    boolean ClteB;
    s9 CmA;
    s9 CmB;
    boolean xeq0;
    boolean yeq0;

    // two-ff sync regs. use (* keep *) to prevent compiler from optimizing this away. though i dont really think it will.
    (* async_reg = 1, keep = 1 *) logic req_ff1;
    (* async_reg = 1, keep = 1 *) logic req_ff2; 
    logic req_prev;

    fsize pixel_x_reg;
    boolean xeq0_reg;
    boolean yeq0_reg;
    u8 pixel_data_reg;
    boolean frame_end_reg;
    boolean pending;
    boolean pending_ack;

    always_ff @(posedge HSCLK or negedge nRST)
        if (!nRST) begin
            req_ff1 <= 0;
            req_ff2 <= 0;
            req_prev <= 0;

            xeq0_reg <= 0;
            yeq0_reg <= 0;
            pixel_data_reg <= 0;
            frame_end_reg <= 0;
            pending <= 0;
            pixel_x_reg <= 0;
        end else begin
            req_ff1 <= pixel.req;
            req_ff2 <= req_ff1;

            if (pending_ack) begin
                pending <= 0;
            end

            if (req_prev != req_ff2) begin
                req_prev <= req_ff2;

                pixel_x_reg <= pixel.x;
                xeq0_reg <= pixel.x == 0;
                yeq0_reg <= pixel.y == 0;
                pixel_data_reg <= pixel.data;
                frame_end_reg <= pixel.frame_end;

                pending <= 1;
            end 
        end

	always_ff @(posedge HSCLK or negedge nRST)
		if (!nRST) begin
            mem.addr <= 0;
            mem.wr_en <= 0;

            state <= READY;
			residual_out.valid <= 0;
            residual_out.data <= 0;
            residual_out.frame_end <= 0; // this case, we do not use assign. frame_end is driven by pclk, and this logic is on HSCLK. it needs to be synchronized. so latch it by req.
            pending_ack <= 0;
        end else unique case (state)
            READY: begin
                residual_out.valid <= 0;

                mem.wr_en <= 0;

                if (pending) begin
                    pending_ack <= 1;

                    mem.addr <= pixel_x_reg;

                    xeq0 <= xeq0_reg;
                    yeq0 <= yeq0_reg;
                    pixel_data <= pixel_data_reg;
                    residual_out.frame_end <= frame_end_reg;

                    state <= LOAD;
                end
            end

            // Waiting state for the line-buffer RAM read. The M9K model and
            // the codec reference both require this full registered interval.
            LOAD: begin
                pending_ack <= 0;
                state <= PROC_MED_L0;
            end

            PROC_MED_L0: begin
                B <= mem.dout;

                if (yeq0) begin
                    if (xeq0) begin
                        X_hat <= 8'h80; // 0 is maybe fine? but i'd use 0x80.
                    end else begin
                        X_hat <= A;
                    end
                    // Border pixels already have their predictor. Do not
                    // enter the interior MED compare stage, which would
                    // otherwise overwrite X_hat with stale comparator bits.
                    state <= PROC_MED_L3;
                end else begin
                    if (xeq0) begin
                        X_hat <= mem.dout;
                        state <= PROC_MED_L3;
                    end else begin
                        // Register A+B while B is captured. L2 completes
                        // the MED comparisons and subtraction in one state.
                        med_temp <= {1'b0, A} + {1'b0, mem.dout}; // B = mem.dout
                        state <= PROC_MED_L2;
                    end
                end
            end

            PROC_MED_L2: begin
                med_temp_minus_c = med_temp - {1'b0, C};
                if (A > B) begin
                    if (C >= A) begin
                        X_hat <= B;
                    end else if (C <= B) begin
                        X_hat <= A;
                    end else begin
                        X_hat <= med_temp_minus_c[7:0];
                    end
                end else begin
                    if (C >= B) begin
                        X_hat <= A;
                    end else if (C <= A) begin
                        X_hat <= B;
                    end else begin
                        X_hat <= med_temp_minus_c[7:0];
                    end
                end

                state <= PROC_MED_L3;
            end

            PROC_MED_L3: begin
                // Residual generation and quantization are both small fixed
                // arithmetic operations.  Keeping them in one state removes
                // a whole SYSCLK from the per-pixel service time (the old
                // separate PROC_QUANT state was the reason the design needed
                // essentially eight clocks per pixel at 14 MHz PCLK).
                residual_now = $signed({ 1'b0, X }) - $signed({ 1'b0, X_hat });
                residual <= residual_now;
                residual_q_now = quantize(residual_now);
                residual_q <= residual_q_now;
                // Preserve the established RTL reconstruction rule: it uses
                // the original residual bits (with the fixed rounding
                // suffix), while residual_q is the separately encoded value.
                residual_recon_now = { residual_now[consts::SQ_SIZE-1 : consts::QUANT_STRENGTH],
                                       1'b1, {(consts::QUANT_STRENGTH-1){1'b0}} };
                recon_pixel <= residual_recon_now + X_hat;

                state <= PROC_WRITE;
            end

            PROC_WRITE: begin
                A <= recon_pixel;
                C <= B;

                residual_out.valid <= 1;
                residual_out.data <= residual_q;

                mem.din <= recon_pixel;
                mem.wr_en <= 1;

                state <= READY;
            end
        endcase
endmodule

// The shared datapath keeps only one transient MED datapath.  Camera-specific
// state remains in unpacked arrays because each line buffer has an independent
// predictor history.  These small stage modules make the pipeline boundaries
// explicit without duplicating the arithmetic for the three cameras.
module DPCM_MED_STAGE(
    input  boolean x0,
    input  boolean y0,
    input  u8       A,
    input  u8       B,
    input  u8       C,
    output u8       predictor
);
    always_comb predictor = med_predictor_flags(x0, y0, A, B, C);
endmodule

module DPCM_QUANT_STAGE(
    input  u8       pixel,
    input  u8       predictor,
    output sqsize   residual_q,
    output u8       reconstructed
);
    s9  residual;
    s10 residual_recon;

    always_comb begin
        residual = $signed({1'b0, pixel}) - $signed({1'b0, predictor});
        residual_q = quantize(residual);
        residual_recon = {residual[consts::SQ_SIZE-1 : consts::QUANT_STRENGTH],
                          1'b1,
                          {(consts::QUANT_STRENGTH-1){1'b0}}};
        reconstructed = residual_recon + predictor;
    end
endmodule

// Capture remains in the PCLK domain.  The shared predictor below transfers
// pixel requests into SYSCLK with a per-camera toggle synchronizer.
module CAM_CAPTURE_ONLY(
    input logic nRST,
    input boolean cam_stabilized,
    dvp_if dvp,
    pixel_if pixel
);
    DVP_CAPTURE capture(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );
endmodule

// Three camera contexts, one pipelined MED-DPCM datapath.  The only replicated
// state is camera context and scheduling metadata; fetch, MED, quantization,
// and writeback are single shared stages.
module SHARED_SPATIAL_MED_DPCM3(
    input logic nRST,
    input logic CLK,
    pixel_if pixel0,
    pixel_if pixel1,
    pixel_if pixel2,
    tdp16_port_if mem0,
    tdp16_port_if mem1,
    tdp16_port_if mem2,
    residual_if residual0,
    residual_if residual1,
    residual_if residual2,
    input boolean residual_ready0,
    input boolean residual_ready1,
    input boolean residual_ready2
);
    (* async_reg = 1, keep = 1 *) logic req_ff1[3];
    (* async_reg = 1, keep = 1 *) logic req_ff2[3];
    logic req_prev[3];

    boolean input_pending[3];
    u8      input_data[3];
    boolean input_frame_end[3];
    u8      source_data[3];
    boolean source_frame_end[3];
    boolean source_req[3];

    fsize   next_addr[3];
    boolean first_row[3];
    u8      context_a[3];
    u8      context_c[3];
    boolean camera_inflight[3];
    logic [1:0] rr_ptr;

    boolean read_issue;
    logic [1:0] read_channel;
    u8 selected_read_data;

    boolean s0_valid, s1_valid, s2_valid, s3_valid;
    logic [1:0] s0_channel, s1_channel, s2_channel, s3_channel;
    fsize s0_addr, s1_addr, s2_addr, s3_addr;
    boolean s0_x0, s0_y0, s1_x0, s1_y0;
    u8 s0_data, s0_a, s0_c;
    u8 s1_data, s1_a, s1_b, s1_c;
    u8 s2_data, s2_xhat, s2_b;
    u8 s3_b, s3_recon;
    sqsize s3_residual_q;
    boolean s0_frame_end, s1_frame_end, s2_frame_end, s3_frame_end;

    sqsize residual_data_reg[3];
    boolean residual_valid_reg[3];
    boolean residual_frame_end_reg[3];
    boolean residual_ready[3];

    u8 med_predictor;
    sqsize quantized_residual;
    u8 reconstructed_pixel;

    DPCM_MED_STAGE med_stage(
        .x0(s1_x0), .y0(s1_y0),
        .A(s1_a), .B(s1_b), .C(s1_c),
        .predictor(med_predictor)
    );

    DPCM_QUANT_STAGE quant_stage(
        .pixel(s2_data),
        .predictor(s2_xhat),
        .residual_q(quantized_residual),
        .reconstructed(reconstructed_pixel)
    );

    always_comb begin
        source_data[0] = pixel0.data;
        source_data[1] = pixel1.data;
        source_data[2] = pixel2.data;
        source_frame_end[0] = pixel0.frame_end;
        source_frame_end[1] = pixel1.frame_end;
        source_frame_end[2] = pixel2.frame_end;
        source_req[0] = pixel0.req;
        source_req[1] = pixel1.req;
        source_req[2] = pixel2.req;

        residual_ready[0] = residual_ready0;
        residual_ready[1] = residual_ready1;
        residual_ready[2] = residual_ready2;

        residual0.data = residual_data_reg[0];
        residual0.valid = residual_valid_reg[0];
        residual0.frame_end = residual_frame_end_reg[0];
        residual1.data = residual_data_reg[1];
        residual1.valid = residual_valid_reg[1];
        residual1.frame_end = residual_frame_end_reg[1];
        residual2.data = residual_data_reg[2];
        residual2.valid = residual_valid_reg[2];
        residual2.frame_end = residual_frame_end_reg[2];

        case (s0_channel)
            2'd0: selected_read_data = mem0.dout[7:0];
            2'd1: selected_read_data = mem1.dout[7:0];
            default: selected_read_data = mem2.dout[7:0];
        endcase
    end

    // Fixed three-way round-robin arbiter.  It contains no modulo or variable
    // array indexing in the priority cone, which keeps mapping predictable.
    always_comb begin
        read_issue = 1'b0;
        read_channel = rr_ptr;

        if (!s0_valid) begin
            case (rr_ptr)
                2'd0: begin
                    if (input_pending[0] && !camera_inflight[0] &&
                        !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin
                        read_issue = 1'b1; read_channel = 0;
                    end else if (input_pending[1] && !camera_inflight[1] &&
                                 !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin
                        read_issue = 1'b1; read_channel = 1;
                    end else if (input_pending[2] && !camera_inflight[2] &&
                                 !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin
                        read_issue = 1'b1; read_channel = 2;
                    end
                end
                2'd1: begin
                    if (input_pending[1] && !camera_inflight[1] &&
                        !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin
                        read_issue = 1'b1; read_channel = 1;
                    end else if (input_pending[2] && !camera_inflight[2] &&
                                 !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin
                        read_issue = 1'b1; read_channel = 2;
                    end else if (input_pending[0] && !camera_inflight[0] &&
                                 !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin
                        read_issue = 1'b1; read_channel = 0;
                    end
                end
                default: begin
                    if (input_pending[2] && !camera_inflight[2] &&
                        !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin
                        read_issue = 1'b1; read_channel = 2;
                    end else if (input_pending[0] && !camera_inflight[0] &&
                                 !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin
                        read_issue = 1'b1; read_channel = 0;
                    end else if (input_pending[1] && !camera_inflight[1] &&
                                 !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin
                        read_issue = 1'b1; read_channel = 1;
                    end
                end
            endcase
        end
    end

    always_comb begin
        mem0.addr = 0; mem0.din = 0; mem0.wr_en = 0;
        mem1.addr = 0; mem1.din = 0; mem1.wr_en = 0;
        mem2.addr = 0; mem2.din = 0; mem2.wr_en = 0;

        if (s3_valid) begin
            case (s3_channel)
                2'd0: begin mem0.addr = s3_addr; mem0.din = s3_recon; mem0.wr_en = 1; end
                2'd1: begin mem1.addr = s3_addr; mem1.din = s3_recon; mem1.wr_en = 1; end
                default: begin mem2.addr = s3_addr; mem2.din = s3_recon; mem2.wr_en = 1; end
            endcase
        end

        if (s0_valid) begin
            case (s0_channel)
                2'd0: mem0.addr = s0_addr;
                2'd1: mem1.addr = s0_addr;
                default: mem2.addr = s0_addr;
            endcase
        end else if (read_issue) begin
            case (read_channel)
                2'd0: mem0.addr = next_addr[0];
                2'd1: mem1.addr = next_addr[1];
                default: mem2.addr = next_addr[2];
            endcase
        end
    end

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            req_ff1 <= '{default: 0};
            req_ff2 <= '{default: 0};
            req_prev <= '{default: 0};
            input_pending <= '{default: 0};
            input_data <= '{default: 0};
            input_frame_end <= '{default: 0};
            next_addr <= '{default: 0};
            first_row <= '{default: 1};
            context_a <= '{default: 0};
            context_c <= '{default: 0};
            camera_inflight <= '{default: 0};
            residual_data_reg <= '{default: 0};
            residual_valid_reg <= '{default: 0};
            residual_frame_end_reg <= '{default: 0};
            rr_ptr <= 0;
            s0_valid <= 0; s1_valid <= 0; s2_valid <= 0; s3_valid <= 0;
            s0_channel <= 0; s1_channel <= 0; s2_channel <= 0; s3_channel <= 0;
            s0_addr <= 0; s1_addr <= 0; s2_addr <= 0; s3_addr <= 0;
            s0_x0 <= 0; s0_y0 <= 0; s1_x0 <= 0; s1_y0 <= 0;
            s0_data <= 0; s0_a <= 0; s0_c <= 0;
            s1_data <= 0; s1_a <= 0; s1_b <= 0; s1_c <= 0;
            s2_data <= 0; s2_xhat <= 0; s2_b <= 0;
            s3_b <= 0; s3_residual_q <= 0; s3_recon <= 0;
            s0_frame_end <= 0; s1_frame_end <= 0;
            s2_frame_end <= 0; s3_frame_end <= 0;
        end else begin
            for (integer i = 0; i < 3; i++) begin
                req_ff1[i] <= source_req[i];
                req_ff2[i] <= req_ff1[i];

                if (read_issue && read_channel == i)
                    input_pending[i] <= 0;
                if (req_prev[i] != req_ff2[i]) begin
                    req_prev[i] <= req_ff2[i];
                    input_data[i] <= source_data[i];
                    input_frame_end[i] <= source_frame_end[i];
                    input_pending[i] <= 1;
                end
                if (residual_valid_reg[i] && residual_ready[i])
                    residual_valid_reg[i] <= 0;
            end

            if (s3_valid) begin
                context_a[s3_channel] <= s3_recon;
                context_c[s3_channel] <= s3_b;
                camera_inflight[s3_channel] <= 0;
                residual_data_reg[s3_channel] <= s3_residual_q;
                residual_frame_end_reg[s3_channel] <= s3_frame_end;
                residual_valid_reg[s3_channel] <= 1;
            end

            // Stage 3: quantization and exact legacy reconstruction.
            s3_valid <= s2_valid;
            s3_channel <= s2_channel;
            s3_addr <= s2_addr;
            s3_residual_q <= quantized_residual;
            s3_recon <= reconstructed_pixel;
            s3_b <= s2_b;
            s3_frame_end <= s2_frame_end;

            // Stage 2: MED predictor.
            s2_valid <= s1_valid;
            s2_channel <= s1_channel;
            s2_addr <= s1_addr;
            s2_data <= s1_data;
            s2_xhat <= med_predictor;
            s2_b <= s1_b;
            s2_frame_end <= s1_frame_end;

            // Stage 1: registered RAM read return.
            s1_valid <= s0_valid;
            s1_channel <= s0_channel;
            s1_addr <= s0_addr;
            s1_data <= s0_data;
            s1_a <= s0_a;
            s1_b <= selected_read_data;
            s1_c <= s0_c;
            s1_x0 <= s0_x0;
            s1_y0 <= s0_y0;
            s1_frame_end <= s0_frame_end;

            // Stage 0: issue one line-buffer address and token.
            s0_valid <= read_issue;
            s0_channel <= read_channel;
            s0_addr <= next_addr[read_channel];
            s0_x0 <= (next_addr[read_channel] == 0);
            s0_y0 <= first_row[read_channel];
            s0_data <= input_data[read_channel];
            s0_a <= context_a[read_channel];
            s0_c <= context_c[read_channel];
            s0_frame_end <= input_frame_end[read_channel];

            if (read_issue) begin
                camera_inflight[read_channel] <= 1;
                if (input_frame_end[read_channel]) begin
                    next_addr[read_channel] <= 0;
                    first_row[read_channel] <= 1;
                end else if (next_addr[read_channel] == consts::FRAME_SIZE - 1) begin
                    next_addr[read_channel] <= 0;
                    first_row[read_channel] <= 0;
                end else begin
                    next_addr[read_channel] <= next_addr[read_channel] + 1'b1;
                end
                rr_ptr <= (read_channel == 2) ? 0 : read_channel + 1'b1;
            end
        end
    end
endmodule
