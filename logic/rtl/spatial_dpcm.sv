module PIXEL_CDC(
	input logic nrst,
    input logic clk,

	input pixel_t pixel,
    output pixel_t pixel_sync
);
    (* async_reg = 1, keep = 1 *) logic req_ff1;
    (* async_reg = 1, keep = 1 *) logic req_ff2;

    // We dont need to reset data and other things. req is guard. This can reduce logic element usage
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            req_ff1 <= 0;
            req_ff2 <= 0;

            pixel_sync.req_valid <= 0;
        end else begin
            req_ff1 <= pixel.req_valid;
            req_ff2 <= req_ff1;

            pixel_sync.req_valid <= req_ff2;
        end

    always_ff @(posedge clk)
        if (pixel_sync.req_valid != req_ff2) begin
            pixel_sync.data <= pixel.data;
            pixel_sync.x <= pixel.x;
            pixel_sync.yeq0 <= pixel.yeq0;
            pixel_sync.frame_end <= pixel.frame_end;
            pixel_sync.frame_bad <= pixel.frame_bad;
        end
endmodule

module PIXEL_ARBITER(
    input logic nrst,
    input logic clk,

    input pixel_t pixels[3],

    output u2 sel,
    output boolean sel_valid
);
    boolean[2:0] req_prev;
    boolean[2:0] pend;
    u2 grant;

    always_comb begin
        for (int i = 0; i < 3; i++) begin
            pend[i] = pixels[i].req_valid ^ req_prev[i];
        end

        grant = 2'd2;
        if (pend[1]) grant = 2'd1;
        if (pend[0]) grant = 2'd0;
    end

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            req_prev  <= 0;
            sel_valid <= 0;
        end else begin
            sel_valid <= |pend;
            sel <= grant;

            if (|pend) req_prev[grant] <= pixels[grant].req_valid; // clears that pend next clock
        end
endmodule

module LINEBUF_FETCHER(
    input logic nrst,
    input logic clk,

    input u2 sel,
    input boolean valid_in,
    input fsize pixel_x,

    sdp8_port_if mem_ro,

    output u8 dout,
    output boolean valid_out,
    output u2 sel_out
);
    generate
        if ($bits(pixel_x) > 8) ERR_FRAME_SIZE_TOO_BIG err();
    endgenerate

    boolean valid_out_ff;
    u2 sel_out_ff;

    assign dout = mem_ro.d;

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            mem_ro.rw_en <= 0;

            valid_out <= 0;
            valid_out_ff <= 0;
        end else begin
            mem_ro.rw_en <= valid_in;

            valid_out_ff <= valid_in;
            valid_out <= valid_out_ff;
        end

    always_ff @(posedge clk) begin
        mem_ro.addr <= { sel, u8'(pixel_x) };
        sel_out_ff <= sel;
        sel_out <= sel_out_ff;
    end
endmodule

// Optimized. maybe not very readable.
module MED_PREDICTOR(
    input logic nrst,
    input logic clk,

    input u2 sel_in,
    input boolean valid_in,
    input u8 a,
    input u8 b,
    input u8 c,
    input boolean xeq0,
    input boolean yeq0,

    output u8 x_hat,
    output boolean valid_out,
    output u2 sel_out
);
    // Capture the selected contexts before subtract/compare arithmetic. C is
    // sampled at the same edge as DPCM3 updates it, so NBA preserves old C.
    typedef struct packed {
        u8 a;
        u8 b;
        u8 c;
        boolean xeq0;
        boolean yeq0;
    } sample_t;
    sample_t sample;
    always_ff @(posedge clk) begin
        sample.a <= a;
        sample.b <= b;
        sample.c <= c;
        sample.xeq0 <= xeq0;
        sample.yeq0 <= yeq0;
    end

    typedef struct packed {
        u8 a;
        u8 b;
        u9 bmc;
        boolean c_gt_a;
        boolean a_ge_b;
        boolean border;
        boolean yeq0;
    } s0_t;

    s0_t s0;

    always_ff @(posedge clk) begin
        // Only the stored A candidate is overridden. The subtract/compare
        // inputs stay unchanged, so border selection is not before arithmetic.
        s0.a <= (sample.xeq0 && sample.yeq0) ? 8'h80 : sample.a;
        s0.b <= sample.b;

        s0.bmc <= {1'b0, sample.b} - {1'b0, sample.c}; // no need to be signed.
        s0.c_gt_a <= (sample.a < sample.c);
        s0.a_ge_b <= (sample.a >= sample.b);
        s0.border <= sample.xeq0 || sample.yeq0;
        s0.yeq0 <= sample.yeq0;
    end

    // <<<<<<<<<<<<<<<<<<<<<<<<<< STAGE 1

    typedef struct packed {
        u8 grad;
        u8 m;
        boolean use_grad;
    } s1_t;

    s1_t s1;

    always_ff @(posedge clk) begin
        s1.grad <= s0.a + s0.bmc[7:0]; // = a + b - c (mod 256)
        // Reuse the MED A/B candidate register for borders: the first row
        // uses A (128 at the first pixel), and later first columns use B.
        s1.m <= (s0.border ? s0.yeq0 : (s0.c_gt_a ^ s0.a_ge_b)) ? s0.a : s0.b;
        // bmc[8] means C > B. Borders always select the candidate above.
        s1.use_grad <= !s0.border && (s0.c_gt_a ^ s0.bmc[8]);
    end

    // <<<<<<<<<<<<<<<<<<<<<<<<<< STAGE 2

    always_ff @(posedge clk) begin
        x_hat <= s1.use_grad ? s1.grad : s1.m;
    end

    // <<<<<<<<<<<<<<<<<<<<<<<<<< STAGE 3

    boolean[3:0] valid_chain;
    u2[3:0] sel_chain;

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            valid_chain <= 0;
        end else begin
            valid_chain <= { valid_chain[2:0], valid_in };
        end

    always_ff @(posedge clk)
        sel_chain <= { sel_chain[2:0], sel_in };

    assign valid_out = valid_chain[3];
    assign sel_out = sel_chain[3];
endmodule

module DPCM_QUANT(
	input logic nrst,
    input logic clk,

    input boolean valid_in,
    input u2 sel_in,
	input u8 x,
	input u8 x_hat,

    output boolean valid_out,
    output squant res_q,
    output u8 x_recon,
    output u2 sel_out
);
    localparam int CANDIDATES = 2 * consts::NEAR + 1;
    typedef logic [CANDIDATES-1:0] correction_mask_t;
    generate
        if (consts::SQ_SIZE + CANDIDATES > 18)
            ERR_QUANT_ROM_CONFIGURATION err();
    endgenerate

    // All bin arithmetic is constant-folded into one M9K. The unused -256
    // input also gets a deterministic, representable entry.
    function automatic logic [9215:0] make_quant_init();
        logic [9215:0] result;
        integer residual_value, magnitude, quantized, correction;
        for (integer address = 0; address < 512; address = address + 1) begin
            residual_value = address < 256 ? address : address - 512;
            magnitude = consts::quant_magnitude(residual_value < 0 ? -residual_value : residual_value);
            quantized = residual_value < 0 ? -magnitude : magnitude;
            correction = residual_value - (residual_value < 0 ?
                -consts::quant_offset(magnitude) : consts::quant_offset(magnitude));
            result[address*18 +: 18] =
                {squant'(quantized), (correction_mask_t'(1) << (correction + consts::NEAR))};
        end
        return result;
    endfunction
    localparam logic [9215:0] QUANT_INIT = make_quant_init();

    // The candidates cover corrections -NEAR..NEAR only; an entry outside
    // that range would have an all-zero mask and reconstruct to 0.
    function automatic boolean quant_corrections_in_range();
        integer magnitude;
        for (integer residual_magnitude = 0; residual_magnitude <= 256; residual_magnitude = residual_magnitude + 1) begin
            magnitude = consts::quant_magnitude(residual_magnitude);
            if (magnitude > consts::QUANT_MAX ||
                residual_magnitude - consts::quant_offset(magnitude) > consts::NEAR ||
                consts::quant_offset(magnitude) - residual_magnitude > consts::NEAR)
                return 0;
        end
        return 1;
    endfunction
    generate
        if (!quant_corrections_in_range())
            ERR_QUANT_CORRECTION_RANGE err_correction();
    endgenerate

    u9 residual;
    u8 x_chain[2];
    u2 sel_chain[3];
    logic [3:0] valid_chain;
    wire [17:0] quant_word;
    u8 candidates[CANDIDATES];
    u8 selected_reconstruction;

    function automatic u8 clamp_pixel(input s10 value);
        return value[9] ? 8'd0 : value[8] ? 8'd255 : value[7:0];
    endfunction

    // The ROM and fixed-offset arithmetic run in parallel. Each candidate
    // is clamped before its FF, so neither an adder nor clamp follows M9K.
    for (genvar i = 0; i < CANDIDATES; i++) begin : reconstruction_candidates
        always_ff @(posedge clk)
            candidates[i] <= clamp_pixel($signed({2'b0, x_chain[1]}) - s10'(i - consts::NEAR));
    end
    always_comb begin
        selected_reconstruction = 0;
        for (integer i = 0; i < CANDIDATES; i = i + 1)
            selected_reconstruction |= candidates[i] & {8{quant_word[i]}};
    end

    alta_ram9k #(
        .DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
        .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
        .INIT_VAL(QUANT_INIT), .INIT_PORT("a"),
        .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
        .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("no")
    ) quant_rom (
        .Clk0(clk), .ClkEn0(1'b1), .AsyncReset0(1'b0),
        .AddressA(residual), .AddressStallA(1'b0),
        .ReA(1'b1), .WeA(1'b0), .ByteEnA(2'b00), .DataInA(18'b0),
        .DataOutA(quant_word),
        .Clk1(clk), .ClkEn1(1'b1), .AsyncReset1(1'b0),
        .AddressB(9'b0), .AddressStallB(1'b0),
        .ReB(1'b0), .WeB(1'b0), .ByteEnB(2'b00), .DataInB(18'b0),
        .DataOutB()
    );

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) valid_chain <= 0;
        else valid_chain <= {valid_chain[2:0], valid_in};
    assign valid_out = valid_chain[3];

    // 1: subtraction/address, 2: synchronous ROM, 3: ROM output FF and
    // clamped candidates, 4: one-hot selection/result FF.
    // P + sign(q)*offset(|q|) = X - c.
    always_ff @(posedge clk) begin
        residual <= {1'b0, x} - {1'b0, x_hat};
        x_chain[0] <= x;
        x_chain[1] <= x_chain[0];
        sel_chain[0] <= sel_in;
        sel_chain[1] <= sel_chain[0];
        sel_chain[2] <= sel_chain[1];
        sel_out <= sel_chain[2];
        res_q <= squant'(quant_word[CANDIDATES +: consts::SQ_SIZE]);
        x_recon <= selected_reconstruction;
    end
endmodule

module DPCM3_PIPELINE(
	input logic nrst,
    input logic clk,

	input pixel_t pixel_in[3],
    sdp8_port_if mem_ro,
    sdp8_port_if mem_wo,

    output res_t res_out
);
    pixel_t pixels[3];

    generate
        for (genvar i = 0; i < 3; i++) begin : cdc_instances
            PIXEL_CDC cdc(
                .nrst(nrst),
                .clk(clk),
                .pixel(pixel_in[i]),
                .pixel_sync(pixels[i])
            );
        end
    endgenerate

    boolean sel_valid;
    u2 sel;

    PIXEL_ARBITER pixel_arbiter(
        .nrst(nrst),
        .clk(clk),
        .pixels(pixels),

        .sel(sel),
        .sel_valid(sel_valid)
    );

    // Packed fixed lanes keep A as ordinary registers. An unpacked memory
    // plus write-first bypass lets memory_dff remove MED's A sample FFs.
    u8[2:0] a;
    u8 b_dout_comb;
    u8 c[3];
    boolean lbuf_valid;
    u2 sel1;
    logic [1:0] camera_border[3]; // {first row, first column}
    logic [1:0] selected_border;
    fsize selected_x;
    u2[1:0] border_chain;

    // Fixed field accesses let the zero tests run before camera selection.
    // An explicit small mux avoids packed-pixel variable-index arithmetic.
    for (genvar i = 0; i < 3; i++) begin : border_flags
        assign camera_border[i] = {pixels[i].yeq0, (pixels[i].x == 0)};
    end
    always_comb begin
        case (sel)
            2'd0: begin selected_border = camera_border[0]; selected_x = pixels[0].x; end
            2'd1: begin selected_border = camera_border[1]; selected_x = pixels[1].x; end
            default: begin selected_border = camera_border[2]; selected_x = pixels[2].x; end
        endcase
    end
    // Pixel metadata belongs here. Match LINEBUF_FETCHER's two tag stages;
    // lbuf_valid guards unreset flags at the MED input.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) border_chain <= '0;
        else border_chain <= {border_chain[0], selected_border};

    LINEBUF_FETCHER lbuf_fetcher(
        .nrst(nrst),
        .clk(clk),
        .sel(sel),
        .valid_in(sel_valid),
        .pixel_x(selected_x),
        .mem_ro(mem_ro),
        .dout(b_dout_comb),
        .valid_out(lbuf_valid),
        .sel_out(sel1)
    );

    always_ff @(posedge clk)
        if (lbuf_valid) begin
            c[sel1] <= b_dout_comb; // It is safe to do this because at the edge<lbuf_valid=1> MED_PREDICTOR reads c[sel1] and because of NBA actual write is done at N+1
        end

    u8 x_hat;
    boolean med_valid;
    u2 sel2;
    u8 quant_data;
    fsize quant_x, writeback_x;
    boolean quant_frame_end, writeback_frame_end;
    boolean quant_frame_bad, writeback_frame_bad;
    u8 quant_input_data, quant_input_predictor;
    fsize quant_input_x;
    boolean quant_input_frame_end, quant_input_frame_bad, quant_input_valid;
    u2 quant_input_sel;
    fsize writeback_x_chain[consts::DPCM_QUANT_LATENCY];
    logic [consts::DPCM_QUANT_LATENCY-1:0] writeback_end_chain;
    logic [consts::DPCM_QUANT_LATENCY-1:0] writeback_bad_chain;
    assign writeback_x = writeback_x_chain[consts::DPCM_QUANT_LATENCY-1];
    assign writeback_frame_end = writeback_end_chain[consts::DPCM_QUANT_LATENCY-1];
    assign writeback_frame_bad = writeback_bad_chain[consts::DPCM_QUANT_LATENCY-1];

    // Use fixed field accesses instead of packed-pixel variable part selects.
    // Snapshot the selected live pixel before quantizer arithmetic. The last
    // live-slot use is unchanged; only registered data feeds the subtractor.
    always_comb begin
        case (sel2)
            2'd0: begin
                quant_data = pixels[0].data;
                quant_x = pixels[0].x;
                quant_frame_end = pixels[0].frame_end;
                quant_frame_bad = pixels[0].frame_bad;
            end
            2'd1: begin
                quant_data = pixels[1].data;
                quant_x = pixels[1].x;
                quant_frame_end = pixels[1].frame_end;
                quant_frame_bad = pixels[1].frame_bad;
            end
            default: begin
                quant_data = pixels[2].data;
                quant_x = pixels[2].x;
                quant_frame_end = pixels[2].frame_end;
                quant_frame_bad = pixels[2].frame_bad;
            end
        endcase
    end
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) quant_input_valid <= 0;
        else quant_input_valid <= med_valid;
    always_ff @(posedge clk) begin
        quant_input_data <= quant_data;
        quant_input_predictor <= x_hat;
        quant_input_sel <= sel2;
        quant_input_x <= quant_x;
        quant_input_frame_end <= quant_frame_end;
        quant_input_frame_bad <= quant_frame_bad;
        // Match all quantizer stages for WRBACK/residual metadata.
        writeback_x_chain[0] <= quant_input_x;
        for (integer i = 1; i < consts::DPCM_QUANT_LATENCY; i = i + 1)
            writeback_x_chain[i] <= writeback_x_chain[i-1];
        writeback_end_chain <=
            {writeback_end_chain[consts::DPCM_QUANT_LATENCY-2:0], quant_input_frame_end};
        writeback_bad_chain <=
            {writeback_bad_chain[consts::DPCM_QUANT_LATENCY-2:0], quant_input_frame_bad};
    end

    MED_PREDICTOR med_predictor(
        .nrst(nrst),
        .clk(clk),

        .valid_in(lbuf_valid),
        .sel_in(sel1),
        // Arbitration may shorten same-camera read spacing to 9 clocks.
        // If reconstruction commits on this MED sampling edge, forward its
        // registered value instead of sampling the pre-NBA A-context.
        .a((dpcm_valid && sel3 == sel1) ? x_recon : a[sel1]),
        .b(b_dout_comb),
        .c(c[sel1]),
        .xeq0(border_chain[1][0]),
        .yeq0(border_chain[1][1]),

        .x_hat(x_hat),
        .valid_out(med_valid),
        .sel_out(sel2)
    );

    boolean dpcm_valid;
    squant res_q;
    u8 x_recon;
    u2 sel3;

    DPCM_QUANT dpcm_quant(
        .nrst(nrst),
        .clk(clk),
        .valid_in(quant_input_valid),
        .sel_in(quant_input_sel),
        .x(quant_input_data),
        .x_hat(quant_input_predictor),
        .valid_out(dpcm_valid),
        .res_q(res_q),
        .x_recon(x_recon),
        .sel_out(sel3)
    );

    for (genvar cam = 0; cam < 3; cam++) begin : a_context
        always_ff @(posedge clk)
            if (dpcm_valid && sel3 == u2'(cam)) a[cam] <= x_recon;
    end

    // Quant-Recon now ends in an 8-bit clamped-result FF. Drive the RAM's
    // input registers directly from that FF and the aligned registered tag/X.
    // An extra WRBACK FF would extend physical latency to 11 clocks, while
    // arbitration can place two same-camera reads only 10 clocks apart.
    // dpcm_valid is already async-reset; no extra reset term needed.
    assign mem_wo.rw_en = dpcm_valid;
    assign mem_wo.d = x_recon;
    assign mem_wo.addr = {sel3, u8'(writeback_x)};

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            res_out.valid <= 0;
        end else begin
            res_out.valid <= dpcm_valid;
        end

    always_ff @(posedge clk) begin
        res_out.frame_end <= writeback_frame_end;
        res_out.frame_bad <= writeback_frame_bad;
        res_out.res_q <= res_q;
        res_out.sel <= sel3;
    end
endmodule
