// Fixed three-slot schedule: each camera can issue one pair of nibble appends
// every three clocks. Register both appends before the context/output commit;
// the next same-camera issue forwards that completed context on its commit
// edge. A 16-bit escape uses two slots; an optional frame flush uses one more.
// Contract: SYSCLK >= 160 MHz, equal camera PCLK <= 14 MHz, no output stalls.
// Inputs violating that rate/spacing contract have undefined overrun behavior.
module BITPACKER3_PIPELINE(
    input logic nrst,
    input logic clk,
    input var16_t codeword,
    output packed16_t packed_out
);
    typedef logic [14:0] bits15_t;
    typedef logic [3:0] count_t;
    typedef logic [2:0] chunk_t;
    typedef logic [18:0] append_t;

    // Each context holds only 0..15 bits. Codeword mailboxes absorb the three
    // consecutive outputs from Rice; no extra queue is needed at the stated rate.
    bits15_t buffers[3];
    count_t counts[3];
    u16 words[3];
    size16 lengths[3];
    logic [2:0] ends;
    logic [2:0] pending;
    logic [2:0] flush_pending;
    logic [2:0] more_pairs;
    var16_t ingress0, ingress1;
    logic [2:0] accept0, accept1;
    logic [2:0] long0, long1;
    wire [2:0] accept_now = {codeword.valid && codeword.sel == 2'd2,
                             codeword.valid && codeword.sel == 2'd1,
                             codeword.valid && codeword.sel == 2'd0};
    size16 future_lengths[3];
    count_t forecast_history[3];
    // Two input registers let an early length cache prepare the registered
    // ROM address two slots ahead of use. Mailbox cadence and
    // per-camera context recurrence remain unchanged; only input latency grows.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin accept0 <= 0; accept1 <= 0; end
        else begin
            accept0 <= accept_now;
            accept1 <= accept0;
        end
    always_ff @(posedge clk) begin
        ingress0 <= codeword;
        ingress1 <= ingress0;
        // Decode beside the first input FF, then transport a camera-specific
        // bit. Mailbox capture no longer decodes length behind ingress1.
        // accept1 owns these unreset payload flags, just like ingress1.
        long0 <= accept_now & {3{codeword.length > 8}};
        long1 <= long0;
    end
    logic [2:0] slot_hot;
    wire [2:0] next_hot = {slot_hot[1:0], slot_hot[2]};
    wire [2:0] lookup_hot = {slot_hot[0], slot_hot[2:1]};
    wire u2 slot = {slot_hot[2], slot_hot[1]};

    // One M9K holds both 16-bit control tables. Address {C[3:0], S[3:0]}
    // uses S=min(L,8), or S=9 for a predicted frame flush. The two packed
    // 256x18 halves read in parallel, retaining independent address FFs.
    typedef struct packed {
        logic [4:0] first_mask;
        logic [4:0] second_mask;
        boolean first_emit;
        boolean second_emit;
        count_t next_count;
    } control_t;
    control_t lookup_control;
    typedef struct packed {
        logic [4:0] first_keep;
        logic [2:0] first_carry;
        logic [4:0] second_keep;
        logic [2:0] second_carry;
    } context_control_t;
    context_control_t lookup_context;

    typedef struct packed {
        bits15_t buffer;
        u8 d;
        boolean valid;
        boolean flush;
        boolean last;
        boolean frame_end;
        u2 sel;
    } issue_t;
    issue_t s0;

    typedef struct packed {
        bits15_t buffer;
        count_t final_count;
        u16 emitted;
        boolean emitted_valid;
        logic [3:0] d;
        logic [4:0] keep_mask;
        logic [2:0] carry_mask;
        logic [4:0] emit_mask;
        boolean pass_first;
        boolean second_emit;
        boolean valid;
        boolean flush;
        boolean last;
        boolean frame_end;
        u2 sel;
    } append_stage_t;
    append_stage_t s1;

    typedef struct packed {
        bits15_t buffer;
        count_t count;
        u16 d;
        boolean emitted_valid;
        boolean frame_end;
        boolean valid;
        u2 sel;
    } commit_stage_t;
    commit_stage_t s2;

    // Used only to initialize ROM contents; no runtime size decoder/adder.
    function automatic logic [4:0] chunk_mask(input chunk_t bits);
        case (bits)
            3'd1: return 5'b00010;
            3'd2: return 5'b00100;
            3'd3: return 5'b01000;
            3'd4: return 5'b10000;
            default: return 5'b00001;
        endcase
    endfunction

    function automatic control_t make_control(input count_t c, input size16 l);
        integer first_bits, second_bits, first_sum, pair_sum;
        control_t result;
        if (l == 5'd31) begin
            result.first_mask = 5'b00001; // emit/retain the existing partial word
            result.second_mask = 5'b00001;
            result.first_emit = 0;
            result.second_emit = 0;
            result.next_count = 0;
            return result;
        end
        first_bits = l >= 4 ? 4 : int'(l);
        second_bits = l >= 8 ? 4 : (l > 4 ? int'(l) - 4 : 0);
        first_sum = int'(c) + first_bits;
        pair_sum = first_sum + second_bits;
        result.first_mask = chunk_mask(chunk_t'(first_bits));
        result.second_mask = chunk_mask(chunk_t'(second_bits));
        result.first_emit = first_sum >= 16;
        result.second_emit = pair_sum >= 16 && first_sum < 16;
        result.next_count = count_t'(pair_sum);
        return result;
    endfunction

    // PACKEDMODE puts port A in the lower 256x18 half and port B in the
    // upper half. This is one physical M9K, with a combined 32-bit result.
    // Static INIT_VAL avoids the inferred-RAM rules' zero-only initialization.
    function automatic logic [9215:0] make_rom_init();
        logic [9215:0] result;
        control_t control;
        context_control_t context_control;
        size16 length;
        for (integer address = 0; address < 256; address = address + 1) begin
            length = (address & 15) == 9 ? 5'd31 :
                     (address & 15) <= 8 ? size16'(address & 15) : 5'd0;
            control = make_control(count_t'(address >> 4), length);
            context_control.first_keep = control.first_emit ? 5'd0 : control.first_mask;
            context_control.first_carry = control.first_emit ? control.first_mask[4:2] : 3'd0;
            context_control.second_keep = control.second_emit ? 5'd0 : control.second_mask;
            context_control.second_carry = control.second_emit ? control.second_mask[4:2] : 3'd0;
            if (length == 31)
                context_control.second_keep = 0; // flush clears the context
            result[address*18 +: 18] = {2'b0, control};
            result[4608 + address*18 +: 18] = {2'b0, context_control};
        end
        return result;
    endfunction
    localparam logic [9215:0] CONTROL_INIT = make_rom_init();

    // Preserve the legacy emit-low-16/keep-high-bits order across a boundary
    // between the nibbles; a single byte append is not equivalent.
    function automatic append_t append_decoded(
        input bits15_t buffer, input logic [3:0] d, input logic [4:0] mask
    );
        return ({19{mask[0]}} & {4'd0, buffer}) |
               ({19{mask[1]}} & {3'd0, buffer, d[0]}) |
               ({19{mask[2]}} & {2'd0, buffer, d[1:0]}) |
               ({19{mask[3]}} & {1'd0, buffer, d[2:0]}) |
               ({19{mask[4]}} & {buffer, d});
    endfunction

    function automatic bits15_t context_decoded(
        input bits15_t buffer, input logic [3:0] d,
        input logic [4:0] keep_mask, input logic [2:0] carry_mask
    );
        append_t retained;
        retained = append_decoded(buffer, d, keep_mask);
        return retained[14:0] |
               {14'd0, (carry_mask[0] & buffer[14])} |
               {13'd0, ({2{carry_mask[1]}} & buffer[14:13])} |
               {12'd0, ({3{carry_mask[2]}} & buffer[14:12])};
    endfunction

    append_t first_append, second_emit_append;
    logic [4:0] second_count;
    assign first_append = append_decoded(s0.buffer, s0.d[3:0], lookup_control.first_mask);
    assign second_emit_append = append_decoded(s1.buffer, s1.d, s1.emit_mask);
    assign second_count = {s1.second_emit, s1.final_count};

    u2 lookup_slot;
    count_t lookup_count;
    size16 lookup_length;
    logic [3:0] lookup_size;
    bits15_t selected_buffer;
    u8 selected_data;
    boolean selected_flush, selected_last, selected_end, selected_valid;
    always_comb begin
        lookup_slot = {lookup_hot[2], lookup_hot[1]};
        selected_flush = |(slot_hot & flush_pending);
        selected_last = !(|(slot_hot & more_pairs));
        selected_end = |(slot_hot & ends);
        selected_valid = |(slot_hot & (pending | flush_pending));
        // Stage 0 belongs to the camera returning two slots from now. Use its
        // REGISTERED count/flags, separating the ROM output from this forecast.
        // The forecast revisits each camera every three clocks. Its previous
        // value is the stored C when the preceding same-camera issue was idle;
        // a valid issue replaces it with the ROM's registered resulting C.
        // Flush entries already supply next_count=0.
        lookup_count = s0.valid ? lookup_control.next_count : forecast_history[2];
        // A raw input on this edge is not yet in its mailbox at the predicted
        // issue edge. The early cache contains every input that CAN issue then;
        // a preceding nibble-pair consume already updated it on the last edge.
        lookup_length = 0;
        selected_buffer = 0;
        selected_data = 0;
        for (integer cam = 0; cam < 3; cam++) begin
            lookup_length |= {5{lookup_hot[cam]}} & future_lengths[cam];
            selected_buffer |= {15{slot_hot[cam]}} & buffers[cam];
            selected_data |= {8{slot_hot[cam]}} & words[cam][7:0];
        end
        // Compress normal length before the flush override. Avoid encoding
        // L=31 and decoding it again on the S0-count-to-ROM-address path.
        lookup_size = lookup_length >= 8 ? 4'd8 : lookup_length[3:0];
        // A last issue with a partial result schedules a flush in its next
        // camera slot. Select S=9 directly before the address FF.
        if (s0.valid && !s0.flush && s0.last && s0.frame_end && lookup_control.next_count != 0)
            lookup_size = 4'd9;
    end
    // A fixed rotating history removes the camera-select mux from the count
    // address path. It owns one predicted C per phase, including idle slots.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            forecast_history[0] <= 0;
            forecast_history[1] <= 0;
            forecast_history[2] <= 0;
        end else begin
            forecast_history[0] <= lookup_count;
            forecast_history[1] <= forecast_history[0];
            forecast_history[2] <= forecast_history[1];
        end
    // Register the prediction address before both packed M9K ports. Their
    // internal output FFs own the S0 control/context at the same edge as the
    // S0 payload below. No external control FF or extra issue clock is needed.
    wire [7:0] control_address, context_address;
    LOAD_REGISTER #(.WIDTH(8), .RESETTABLE(0)) control_address_stage(
        .clk(clk), .nrst(1'b1), .load(1'b1), .d({lookup_count, lookup_size}), .q(control_address));
    LOAD_REGISTER #(.WIDTH(8), .RESETTABLE(0)) context_address_stage(
        .clk(clk), .nrst(1'b1), .load(1'b1), .d({lookup_count, lookup_size}), .q(context_address));
    wire [17:0] lookup_word, context_word;
    assign lookup_control = lookup_word[15:0];
    assign lookup_context = context_word[15:0];
    alta_ram9k #(
        .DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
        .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
        .INIT_VAL(CONTROL_INIT), .INIT_PORT("a"),
        .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
        .PACKEDMODE("yes"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")
    ) control_rom (
        .Clk0(clk), .ClkEn0(1'b1), .AsyncReset0(1'b0),
        .AddressA({1'b0, control_address}), .AddressStallA(1'b0),
        .ReA(1'b1), .WeA(1'b0), .ByteEnA(2'b00), .DataInA(18'b0),
        .DataOutA(lookup_word),
        .Clk1(clk), .ClkEn1(1'b1), .AsyncReset1(1'b0),
        .AddressB({1'b0, context_address}), .AddressStallB(1'b0),
        .ReB(1'b1), .WeB(1'b0), .ByteEnB(2'b00), .DataInB(18'b0),
        .DataOutB(context_word)
    );

    // Fixed slot schedule. Each mailbox updates its own constant camera index;
    // avoid selected-length read/modify/write muxes in the feedback path.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) slot_hot <= 3'b001;
        else slot_hot <= next_hot;

    for (genvar cam = 0; cam < 3; cam++) begin : mailbox
        // Input replacement wins if acceptance and the last issue share an
        // edge. Flush requests return from the existing commit stage.
        wire capture = accept1[cam];
        wire early_capture = codeword.valid && codeword.sel == u2'(cam);
        wire shift_pair = slot_hot[cam] && !flush_pending[cam] &&
                          pending[cam] && more_pairs[cam];
        wire request_flush = s1.valid && !s1.flush && s1.last && s1.frame_end &&
                             s1.sel == u2'(cam) && second_count[3:0] != 0;
        // The >=11-clock per-camera input spacing prevents an early new
        // length from replacing a still-needed normal issue's length. A frame
        // flush ignores length; its forecast clears C before the next word.
        LOAD_REGISTER #(.WIDTH(5), .RESETTABLE(0)) early_length(
            .clk(clk), .nrst(1'b1), .load(early_capture || shift_pair),
            .d(early_capture ? codeword.length :
               {1'b0, future_lengths[cam][4], future_lengths[cam][2:0]}), .q(future_lengths[cam]));
        LOAD_REGISTER #(.WIDTH(2)) flags(
            .clk(clk), .nrst(nrst), .load(1'b1),
            .d({(flush_pending[cam] && !slot_hot[cam]) || request_flush,
                (pending[cam] && !(slot_hot[cam] && !flush_pending[cam] && !more_pairs[cam])) || capture}),
            .q({flush_pending[cam], pending[cam]}));
        // Input replacement still wins over a simultaneous last issue.
        // The 9..16-bit remainder after an 8-bit issue is wiring, not subtraction.
        LOAD_REGISTER #(.WIDTH(23), .RESETTABLE(0)) payload(
            .clk(clk), .nrst(1'b1), .load(capture || shift_pair),
            .d(capture ? {ingress1.d, ingress1.length, ingress1.frame_end, long1[cam]} :
               {8'd0, words[cam][15:8], 1'b0, lengths[cam][4], lengths[cam][2:0], ends[cam], 1'b0}),
            .q({words[cam], lengths[cam], ends[cam], more_pairs[cam]}));
    end

    // Stage 0: register selected context and the preceding ROM result.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) s0.valid <= 0;
        else s0.valid <= selected_valid;
    always_ff @(posedge clk) begin
        s0.flush <= selected_flush;
        s0.sel <= slot;
        // A same-camera result commits at this edge. Read its registered
        // result directly; the stored context still contains the old value.
        s0.buffer <= s2.valid ? s2.buffer : selected_buffer;
        s0.d <= selected_data;
        s0.last <= selected_last;
        s0.frame_end <= selected_end;
    end

    // Stage 1: first nibble (or a 1..3-bit tail). A flush bypasses arithmetic
    // and carries the stored partial word through the same output pipeline.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) s1.valid <= 0;
        else s1.valid <= s0.valid;
    always_ff @(posedge clk) begin
        s1.flush <= s0.flush;
        s1.sel <= s0.sel;
        s1.last <= s0.last;
        s1.frame_end <= s0.frame_end;
        s1.d <= s0.d[7:4];
        s1.keep_mask <= lookup_context.second_keep;
        s1.carry_mask <= lookup_context.second_carry;
        s1.emit_mask <= {5{lookup_control.second_emit}} & lookup_control.second_mask;
        s1.pass_first <= !lookup_control.second_emit;
        s1.final_count <= lookup_control.next_count;
        s1.second_emit <= lookup_control.second_emit;
        s1.emitted <= first_append[15:0];
        s1.emitted_valid <= lookup_control.first_emit;
        s1.buffer <= context_decoded(s0.buffer, s0.d[3:0],
                     lookup_context.first_keep, lookup_context.first_carry);
    end

    // Stage 2: second nibble and registered completed context/output payload.
    // At most one full word is emitted by the pair (it appends at most 8 bits).
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) s2.valid <= 0;
        else s2.valid <= s1.valid;
    always_ff @(posedge clk) begin
        s2.sel <= s1.sel;
        s2.buffer <= context_decoded(s1.buffer, s1.d, s1.keep_mask, s1.carry_mask);
        s2.count <= second_count[3:0];
        s2.emitted_valid <= s1.flush || second_count[4] || s1.emitted_valid;
        s2.d <= ({16{s1.pass_first}} & s1.emitted) | second_emit_append[15:0];
        s2.frame_end <= s1.flush ||
                       (s1.last && s1.frame_end && second_count[3:0] == 0);
    end

    // Stage 3: fixed-index context commit and output register. Flush requests
    // above still return from stage 2, retaining the original slot schedule.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) packed_out.valid <= 0;
        else packed_out.valid <= s2.valid && s2.emitted_valid;

    for (genvar cam = 0; cam < 3; cam++) begin : context_commit
        LOAD_REGISTER #(.WIDTH(19)) context_state(
            .clk(clk), .nrst(nrst), .load(s2.valid && s2.sel == u2'(cam)),
            .d({s2.buffer, s2.count}), .q({buffers[cam], counts[cam]}));
    end

    always_ff @(posedge clk) begin
        packed_out.sel <= s2.sel;
        packed_out.d <= s2.d;
        packed_out.frame_end <= s2.frame_end;
    end

`ifdef ENTROPY3_SIM_CHECKS
    control_t expected_issue_control;
    // The physical RAM output FF replaces the former S0 control capture.
    // Register the independent issue oracle at that SAME edge, then compare.
    always_ff @(posedge clk)
        expected_issue_control <= make_control(s2.valid ? s2.count : counts[slot],
                                               selected_flush ? 5'd31 : lengths[slot]);
    always @(posedge clk) if (nrst) begin
        if (codeword.valid)
            assert (codeword.sel < 3 && codeword.length > 0 && codeword.length <= 16)
                else $fatal(1, "BITPACKER3_PIPELINE invalid input codeword");
        assert (slot_hot == 3'b001 || slot_hot == 3'b010 || slot_hot == 3'b100)
            else $fatal(1, "BITPACKER3_PIPELINE invalid slot phase");
        if (s0.valid)
            assert (lookup_control === expected_issue_control)
                else $fatal(1, "BITPACKER3_PIPELINE ROM control does not match the issued context/length");
        assert (!s2.valid || s2.sel == slot)
            else $fatal(1, "BITPACKER3_PIPELINE buffer forwarding phase");
        assert (!s0.valid || s0.sel == lookup_slot)
            else $fatal(1, "BITPACKER3_PIPELINE count/flush forecast phase");
    end
    // Detect violations in simulation without adding hardware overrun logic.
    always @(posedge clk) if (nrst && |accept1) begin
        assert (ingress1.sel < 3 && ingress1.length > 0 && ingress1.length <= 16)
            else $fatal(1, "BITPACKER3_PIPELINE invalid tagged codeword");
        assert (!pending[ingress1.sel] ||
                (slot == ingress1.sel && !flush_pending[slot] && lengths[slot] <= 8))
            else $fatal(1, "BITPACKER3_PIPELINE input overrun");
    end
`endif
endmodule

// Connect directly to DPCM3_PIPELINE.res_out; packed_out.sel selects the
// downstream shared FIFO. Consumer must accept every packed_out.valid cycle.
module ENTROPY3_PIPELINE(
    input logic nrst,
    input logic clk,
    input res_t residual,
    output packed16_t packed_out
);
    var16_t codeword;
    RICE3_PIPELINE rice(.nrst(nrst), .clk(clk), .residual(residual), .codeword(codeword));
    BITPACKER3_PIPELINE packer(.nrst(nrst), .clk(clk), .codeword(codeword), .packed_out(packed_out));
endmodule
