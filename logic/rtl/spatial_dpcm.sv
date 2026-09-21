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
    u9 temp;
    begin
        if (yeq0) begin
            if (xeq0) med_predictor_flags = 8'h80;
            else      med_predictor_flags = A;
        end else if (xeq0) begin
            med_predictor_flags = B;
        end else begin
            temp = {1'b0, A} + {1'b0, B} - {1'b0, C};
            if (A > B) begin
                if (C >= A) med_predictor_flags = B;
                else if (C <= B) med_predictor_flags = A;
                else med_predictor_flags = temp[7:0];
            end else begin
                if (C >= B) med_predictor_flags = A;
                else if (C <= A) med_predictor_flags = B;
                else med_predictor_flags = temp[7:0];
            end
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
