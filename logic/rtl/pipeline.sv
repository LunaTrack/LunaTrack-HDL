module CAM_PIPELINE(
    input logic nRST,
    input logic BUSCLK,

    input boolean cam_stabilized,

    output u16 bitpack_out,
    output boolean bitpack_frame_end,
    output boolean bitpack_valid,

    dvp_if dvp,
    tdp16_port_if linebuf
);
    pixel_if pixel();

    DVP_CAPTURE dvp_cap(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );

    residual_if res();

    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nRST),
        .HSCLK(BUSCLK),
        .pixel(pixel),
        .mem(linebuf),
        .residual_out(res)
    );

    var16_if rice_codeword();

    RICE_VAR16 rice16(
        .nRST(nRST),
        .CLK(BUSCLK),
        .residual(res),
        .output_data(rice_codeword)
    );

    BITPACKER16_VAR16 bitpacker16(
        .nRST(nRST),
        .var16(rice_codeword),
        .CLK(BUSCLK),
        .packed_data(bitpack_out),
        .packed_frame_end(bitpack_frame_end),
        .packed_valid(bitpack_valid)
    );
endmodule

// Capture and spatial prediction must remain per-camera: the synchronous
// line-buffer read and MED sequence need roughly six BUSCLK edges per pixel.
// This front end intentionally ends at the residual boundary so the entropy
// codec can be shared in the faster SYSCLK domain.
module CAM_DPCM_PIPELINE(
    input logic nRST,
    input logic BUSCLK,
    input boolean cam_stabilized,
    dvp_if dvp,
    tdp16_port_if linebuf,
    residual_if residual_out
);
    pixel_if pixel();

    DVP_CAPTURE dvp_cap(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );

    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nRST),
        .HSCLK(BUSCLK),
        .pixel(pixel),
        .mem(linebuf),
        .residual_out(residual_out)
    );
endmodule

// One SYSCLK entropy engine for all three streams.  The individual stream
// contexts (bit buffer, count, end flush and AHB-facing holding register)
// preserve exactly the independent Rice bitstreams; only the combinational
// Rice encoder and append datapath are shared.
module SHARED_RICE_PACKER3(
    input logic nRST,
    input logic CLK,
    input sqsize residual_data[3],
    input boolean residual_valid[3],
    input boolean residual_frame_end[3],
    output boolean residual_ready[3],
    output u16 packed_data[3],
    output boolean packed_valid[3],
    output boolean packed_frame_end[3],
    input boolean packed_ready[3]
);
    localparam int MAX_CODE_BITS = 16;
    localparam int Q_THRESH = MAX_CODE_BITS - consts::SQ_SIZE;

    logic [31:0] buffers[3];
    logic [4:0] bit_counts[3];
    boolean flush_pending[3];
    u16 held_data[3];
    boolean held_valid[3];
    boolean held_frame_end[3];
    logic [1:0] rr_ptr;

    logic [1:0] service_channel;
    boolean service_valid, service_flush;
    sqsize selected_residual;
    boolean selected_frame_end;
    uqsize residual_u;
    logic [consts::SQ_SIZE-consts::K-1:0] quotient;
    logic [consts::K-1:0] remainder;
    u16 rice_codeword;
    size16 rice_length;
    // These values are the combinationally unrolled equivalent of the
    // original packer's nibble/tail states.  Collapsing an entire codeword
    // with one variable shift is not equivalent: when a word boundary falls
    // between two nibbles, the old packer emits the first word before it
    // appends the next nibble.  Keeping that intermediate carry is essential
    // to preserve the established byte stream.
    logic [31:0] work_buffer;
    logic [5:0] work_count;
    boolean work_emits;
    u16 work_emit_data;
    integer chunk_bit_index;
    integer chunk_bit_count;
    logic [31:0] chunk_mask;

    assign packed_data = held_data;
    assign packed_valid = held_valid;
    assign packed_frame_end = held_frame_end;

    always_comb begin
        residual_ready = '{default: 0};
        service_channel = rr_ptr;
        service_valid = 0;
        service_flush = 0;

        // A holding register is deliberately not refilled in the same edge
        // in which AHB consumes it.  The one-cycle bubble keeps the scheduler
        // and the AHB ready cone independent and is negligible at 42 Msample/s
        // on a 160 MHz clock.
        case (rr_ptr)
            0: begin
                if (flush_pending[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; service_flush = 1; end
                else if (residual_valid[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; end
                else if (flush_pending[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; service_flush = 1; end
                else if (residual_valid[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; end
                else if (flush_pending[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; service_flush = 1; end
                else if (residual_valid[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; end
            end
            1: begin
                if (flush_pending[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; service_flush = 1; end
                else if (residual_valid[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; end
                else if (flush_pending[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; service_flush = 1; end
                else if (residual_valid[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; end
                else if (flush_pending[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; service_flush = 1; end
                else if (residual_valid[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; end
            end
            default: begin
                if (flush_pending[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; service_flush = 1; end
                else if (residual_valid[2] && !held_valid[2]) begin service_channel = 2; service_valid = 1; end
                else if (flush_pending[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; service_flush = 1; end
                else if (residual_valid[0] && !held_valid[0]) begin service_channel = 0; service_valid = 1; end
                else if (flush_pending[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; service_flush = 1; end
                else if (residual_valid[1] && !held_valid[1]) begin service_channel = 1; service_valid = 1; end
            end
        endcase

        selected_residual = residual_data[service_channel];
        selected_frame_end = residual_frame_end[service_channel];
        if (service_valid && !service_flush)
            residual_ready[service_channel] = 1;

        residual_u = (selected_residual << 1) ^
                     {consts::SQ_SIZE{selected_residual[consts::SQ_SIZE-1]}};
        quotient = residual_u >> consts::K;
        remainder = residual_u[consts::K-1:0];
        if (quotient < Q_THRESH) begin
            rice_codeword = (1 << consts::K) | remainder;
            rice_length = quotient + 1 + consts::K;
        end else begin
            rice_codeword = unsigned'(residual_u);
            rice_length = MAX_CODE_BITS;
        end
        work_buffer = buffers[service_channel];
        work_count = bit_counts[service_channel];
        work_emits = 0;
        work_emit_data = 0;
        for (chunk_bit_index = 0; chunk_bit_index < 16; chunk_bit_index = chunk_bit_index + 4) begin
            if (chunk_bit_index < rice_length) begin
                chunk_bit_count = ((rice_length - chunk_bit_index) >= 4) ?
                                  4 : (rice_length - chunk_bit_index);
                chunk_mask = (32'd1 << chunk_bit_count) - 1'b1;
                work_buffer = (work_buffer << chunk_bit_count) |
                              ((rice_codeword >> chunk_bit_index) & chunk_mask);
                work_count = work_count + chunk_bit_count;
                if (work_count >= 16) begin
                    work_emit_data = work_buffer[15:0];
                    work_emits = 1;
                    work_buffer = work_buffer >> 16;
                    work_count = work_count - 16;
                end
            end
        end
    end

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            buffers <= '{default: 0};
            bit_counts <= '{default: 0};
            flush_pending <= '{default: 0};
            held_data <= '{default: 0};
            held_valid <= '{default: 0};
            held_frame_end <= '{default: 0};
            rr_ptr <= 0;
        end else begin
            for (integer i = 0; i < 3; i++) begin
                if (held_valid[i] && packed_ready[i])
                    held_valid[i] <= 0;
            end

            if (service_valid) begin
                rr_ptr <= (service_channel == 2) ? 0 : service_channel + 1'b1;
                if (service_flush) begin
                    held_data[service_channel] <= buffers[service_channel][15:0];
                    held_valid[service_channel] <= 1;
                    held_frame_end[service_channel] <= 1;
                    buffers[service_channel] <= 0;
                    bit_counts[service_channel] <= 0;
                    flush_pending[service_channel] <= 0;
                end else if (selected_frame_end) begin
                    if (work_emits && work_count == 0) begin
                        // The last codeword ended exactly on a word boundary.
                        held_data[service_channel] <= work_emit_data;
                        held_valid[service_channel] <= 1;
                        held_frame_end[service_channel] <= 1;
                        buffers[service_channel] <= 0;
                        bit_counts[service_channel] <= 0;
                    end else if (work_emits) begin
                        // The codeword crossed one boundary but left a tail.
                        // Emit the full word first, then flush that tail after
                        // the consumer accepts this holding register.
                        held_data[service_channel] <= work_emit_data;
                        held_valid[service_channel] <= 1;
                        held_frame_end[service_channel] <= 0;
                        buffers[service_channel] <= work_buffer;
                        bit_counts[service_channel] <= work_count;
                        flush_pending[service_channel] <= 1;
                    end else begin
                        held_data[service_channel] <= work_buffer[15:0];
                        held_valid[service_channel] <= 1;
                        held_frame_end[service_channel] <= 1;
                        buffers[service_channel] <= 0;
                        bit_counts[service_channel] <= 0;
                    end
                end else if (work_emits) begin
                    held_data[service_channel] <= work_emit_data;
                    held_valid[service_channel] <= 1;
                    held_frame_end[service_channel] <= 0;
                    buffers[service_channel] <= work_buffer;
                    bit_counts[service_channel] <= work_count;
                end else begin
                    buffers[service_channel] <= work_buffer;
                    bit_counts[service_channel] <= work_count;
                end
            end
        end
    end
endmodule

// The predictor is the dominant camera-side cost and is shared below.  Keep
// the proven compact Rice/bit-packer instances per stream until a shared
// entropy engine can beat them in mapping without changing the bitstream.
// DPCM guarantees at least four SYSCLKs between results from one camera, so
// this established one-stream-per-camera cadence remains sufficient at the
// proposed common 240 MHz clock.
module PER_CAM_RICE_PACKER3(
    input logic nRST,
    input logic CLK,
    input sqsize residual_data[3],
    input boolean residual_valid[3],
    input boolean residual_frame_end[3],
    output boolean residual_ready[3],
    output u16 packed_data[3],
    output boolean packed_valid[3],
    output boolean packed_frame_end[3],
    input boolean packed_ready[3]
);
    residual_if residuals[3]();
    var16_if rice_words[3]();

    generate
        for (genvar i = 0; i < 3; i++) begin : gen_entropy
            assign residuals[i].data = residual_data[i];
            assign residuals[i].valid = residual_valid[i];
            assign residuals[i].frame_end = residual_frame_end[i];
            // The legacy Rice stage captures every valid residual directly.
            // Its bit-packer has no downstream ready path, just like the
            // original per-camera pipeline.
            assign residual_ready[i] = 1'b1;

            RICE_VAR16 rice(
                .nRST(nRST),
                .CLK(CLK),
                .residual(residuals[i]),
                .output_data(rice_words[i])
            );

            BITPACKER16_VAR16 packer(
                .nRST(nRST),
                .var16(rice_words[i]),
                .CLK(CLK),
                .packed_data(packed_data[i]),
                .packed_frame_end(packed_frame_end[i]),
                .packed_valid(packed_valid[i])
            );
        end
    endgenerate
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

// Three camera contexts, one fully pipelined MED-DPCM datapath.  A token is
// admitted every SYSCLK when its camera has no outstanding read/writeback.
// The line-buffer port for a camera is never asked to read and write distinct
// addresses in the same edge: an incoming read is held when that camera owns
// the writeback stage.  Other cameras may still issue reads in that edge.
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
    // PCLK-to-SYSCLK input capture.  A 14 MHz source leaves more than sixteen
    // 240 MHz SYSCLK edges between same-camera pixels; an input slot and the
    // per-camera in-flight exclusion preserve the predictor dependency.
    (* async_reg = 1, keep = 1 *) logic req_ff1[3];
    (* async_reg = 1, keep = 1 *) logic req_ff2[3];
    logic req_prev[3];
    boolean input_pending[3];
    u8 input_data[3];
    boolean input_frame_end[3];
    u8 source_data[3];
    boolean source_frame_end[3], source_req[3];

    // Per-camera spatial state is unavoidable, but it stays outside the
    // shared token pipeline.  Only addr/x0/y0 accompany a pixel downstream.
    fsize next_addr[3];
    boolean first_row[3];

    // Predictor context is written only in the final writeback stage.
    u8 context_a[3], context_c[3];
    boolean camera_inflight[3];
    logic [1:0] rr_ptr;

    // Read-address issue stage.
    boolean read_issue;
    logic [1:0] read_channel;

    // Read-return, MED, and residual/writeback pipeline stages.
    boolean s0_valid, s1_valid, s2_valid, s3_valid;
    logic [1:0] s0_channel, s1_channel, s2_channel, s3_channel;
    fsize s0_addr, s1_addr, s2_addr, s3_addr;
    boolean s0_x0, s0_y0, s1_x0, s1_y0;
    u8 s0_data, s0_a, s0_c;
    u8 s1_data, s1_a, s1_b, s1_c;
    u8 s2_data, s2_xhat, s2_b;
    u8 s3_b;
    sqsize s3_residual_q;
    u8 s3_recon;
    boolean s0_frame_end, s1_frame_end, s2_frame_end, s3_frame_end;
    sqsize residual_data_reg[3];
    boolean residual_valid_reg[3], residual_frame_end_reg[3];
    boolean residual_ready[3];
    u8 selected_read_data;

    // Exact arithmetic used by the established per-camera implementation.
    s9 residual_now;
    sqsize residual_q_now;
    s10 residual_recon_now;
    u8 recon_now;

    always_comb begin
        source_data[0] = pixel0.data; source_frame_end[0] = pixel0.frame_end; source_req[0] = pixel0.req;
        source_data[1] = pixel1.data; source_frame_end[1] = pixel1.frame_end; source_req[1] = pixel1.req;
        source_data[2] = pixel2.data; source_frame_end[2] = pixel2.frame_end; source_req[2] = pixel2.req;
        residual_ready[0] = residual_ready0;
        residual_ready[1] = residual_ready1;
        residual_ready[2] = residual_ready2;
        case (s0_channel)
            0: selected_read_data = mem0.dout[7:0];
            1: selected_read_data = mem1.dout[7:0];
            default: selected_read_data = mem2.dout[7:0];
        endcase
        residual0.data = residual_data_reg[0]; residual0.valid = residual_valid_reg[0]; residual0.frame_end = residual_frame_end_reg[0];
        residual1.data = residual_data_reg[1]; residual1.valid = residual_valid_reg[1]; residual1.frame_end = residual_frame_end_reg[1];
        residual2.data = residual_data_reg[2]; residual2.valid = residual_valid_reg[2]; residual2.frame_end = residual_frame_end_reg[2];

        residual_now = $signed({1'b0, s2_data}) - $signed({1'b0, s2_xhat});
        residual_q_now = quantize(residual_now);
        residual_recon_now = {residual_now[consts::SQ_SIZE-1 : consts::QUANT_STRENGTH],
                              1'b1, {(consts::QUANT_STRENGTH-1){1'b0}}};
        recon_now = residual_recon_now + s2_xhat;
    end

    always_comb begin
        mem0.addr = 0; mem0.din = 0; mem0.wr_en = 0;
        mem1.addr = 0; mem1.din = 0; mem1.wr_en = 0;
        mem2.addr = 0; mem2.din = 0; mem2.wr_en = 0;

        // Writeback has priority for its one physical line-buffer port.
        if (s3_valid) case (s3_channel)
            0: begin mem0.addr = s3_addr; mem0.din = s3_recon; mem0.wr_en = 1; end
            1: begin mem1.addr = s3_addr; mem1.din = s3_recon; mem1.wr_en = 1; end
            default: begin mem2.addr = s3_addr; mem2.din = s3_recon; mem2.wr_en = 1; end
        endcase

        read_issue = 0;
        read_channel = rr_ptr;
        if (!s0_valid) case (rr_ptr)
            0: begin
                if (input_pending[0] && !camera_inflight[0] &&
                    !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin read_issue = 1; read_channel = 0; end
                else if (input_pending[1] && !camera_inflight[1] &&
                    !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin read_issue = 1; read_channel = 1; end
                else if (input_pending[2] && !camera_inflight[2] &&
                    !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin read_issue = 1; read_channel = 2; end
            end
            1: begin
                if (input_pending[1] && !camera_inflight[1] &&
                    !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin read_issue = 1; read_channel = 1; end
                else if (input_pending[2] && !camera_inflight[2] &&
                    !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin read_issue = 1; read_channel = 2; end
                else if (input_pending[0] && !camera_inflight[0] &&
                    !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin read_issue = 1; read_channel = 0; end
            end
            default: begin
                if (input_pending[2] && !camera_inflight[2] &&
                    !(s3_valid && s3_channel == 2) && !residual_valid_reg[2]) begin read_issue = 1; read_channel = 2; end
                else if (input_pending[0] && !camera_inflight[0] &&
                    !(s3_valid && s3_channel == 0) && !residual_valid_reg[0]) begin read_issue = 1; read_channel = 0; end
                else if (input_pending[1] && !camera_inflight[1] &&
                    !(s3_valid && s3_channel == 1) && !residual_valid_reg[1]) begin read_issue = 1; read_channel = 1; end
            end
        endcase

        if (s0_valid) case (s0_channel)
            0: mem0.addr = s0_addr;
            1: mem1.addr = s0_addr;
            default: mem2.addr = s0_addr;
        endcase else if (read_issue) case (read_channel)
            0: mem0.addr = next_addr[0];
            1: mem1.addr = next_addr[1];
            default: mem2.addr = next_addr[2];
        endcase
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
            rr_ptr <= 0;
            s0_valid <= 0;
            s1_valid <= 0;
            s2_valid <= 0;
            s3_valid <= 0;
            s0_channel <= 0;
            s1_channel <= 0;
            s2_channel <= 0;
            s3_channel <= 0;
            s0_addr <= 0;
            s1_addr <= 0;
            s2_addr <= 0;
            s3_addr <= 0;
            s0_x0 <= 0;
            s0_y0 <= 0;
            s1_x0 <= 0;
            s1_y0 <= 0;
            s0_data <= 0;
            s0_a <= 0;
            s0_c <= 0;
            s1_data <= 0;
            s1_a <= 0;
            s1_b <= 0;
            s1_c <= 0;
            s2_data <= 0;
            s2_xhat <= 0;
            s2_b <= 0;
            s3_b <= 0;
            s3_residual_q <= 0;
            s3_recon <= 0;
            s0_frame_end <= 0;
            s1_frame_end <= 0;
            s2_frame_end <= 0;
            s3_frame_end <= 0;
            for (integer i = 0; i < 3; i++) begin
                residual_data_reg[i] <= 0;
                residual_valid_reg[i] <= 0;
                residual_frame_end_reg[i] <= 0;
            end
        end else begin
            // Source capture and source-slot retirement. A newly observed
            // toggle wins over a simultaneous retirement for that camera.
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

            // Final stage owns the line-buffer write and commits only that
            // camera's predictor context. A later token for that camera is
            // barred until this edge has completed.
            if (s3_valid) begin
                context_a[s3_channel] <= s3_recon;
                context_c[s3_channel] <= s3_b;
                camera_inflight[s3_channel] <= 0;
                residual_data_reg[s3_channel] <= s3_residual_q;
                residual_frame_end_reg[s3_channel] <= s3_frame_end;
                residual_valid_reg[s3_channel] <= 1;
            end

            // Stage 3: residual, quantization, and exact reconstruction.
            s3_valid <= s2_valid;
            s3_channel <= s2_channel;
            s3_addr <= s2_addr;
            s3_residual_q <= residual_q_now;
            s3_recon <= recon_now;
            s3_b <= s2_b;
            s3_frame_end <= s2_frame_end;

            // Stage 2: MED predictor after the line-buffer value is stable.
            s2_valid <= s1_valid;
            s2_channel <= s1_channel;
            s2_addr <= s1_addr;
            s2_data <= s1_data;
            s2_xhat <= med_predictor_flags(s1_x0, s1_y0, s1_a, s1_b, s1_c);
            s2_b <= s1_b;
            s2_frame_end <= s1_frame_end;

            // Stage 1: capture a read after one complete RAM address cycle.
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

            // Stage 0: issue and retain the line-buffer address/token.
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
