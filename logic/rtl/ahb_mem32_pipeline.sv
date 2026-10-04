interface ahb_master_if;
    logic hsel;
    logic hready;
    logic hreadyout;
    logic [1:0] htrans;
    logic [2:0] hsize;
    logic [2:0] hburst;
    logic hwrite;
    logic [31:0] haddr;
    logic [31:0] hwdata;
    logic hresp;
    logic [31:0] hrdata;
endinterface

// Three tagged streams share one 256 x 36 simple-dual-port M9K. The camera
// producer cannot stall; exceeding the shared FIFO capacity remains UB.
//
// Consecutive halfwords are grouped per stream before entering the FIFO. The
// drain side deliberately uses registered boundaries between the M9K output,
// stream decode, address reservation, and AHB transaction. HREADYOUT only
// controls the final AHB state machine and never feeds RAM or counter control.
module AHB_MEM32_PIPELINE #(
    parameter integer CHUNK_BYTES = 1400,
    parameter integer CHUNK_COUNT = 15
)(
    input logic nRST,
    input logic SYSCLK,
    input logic stop_request,
    input packed16_t word_in,
    ahb_master_if ahb,
    output logic [2:0] interrupts_out,
    output logic [2:0] frame_end_out,
    output logic drain_done
);
    localparam integer CHUNK_HALFWORDS = CHUNK_BYTES / 2;
    localparam logic [9:0] INITIAL_CHUNK_REMAINING = CHUNK_HALFWORDS[9:0];
    localparam integer CHANNEL_HALFWORDS = CHUNK_HALFWORDS * CHUNK_COUNT;

    localparam logic [14:0] BASE0 = CHANNEL_HALFWORDS * 0;
    localparam logic [14:0] LAST0 = CHANNEL_HALFWORDS * 1 - 1;
    localparam logic [14:0] BASE1 = CHANNEL_HALFWORDS * 1;
    localparam logic [14:0] LAST1 = CHANNEL_HALFWORDS * 2 - 1;
    localparam logic [14:0] BASE2 = CHANNEL_HALFWORDS * 2;
    localparam logic [14:0] LAST2 = CHANNEL_HALFWORDS * 3 - 1;

    localparam logic [1:0] BUS_IDLE = 2'd0;
    localparam logic [1:0] BUS_ADDRESS = 2'd1;
    localparam logic [1:0] BUS_DATA = 2'd2;

    typedef struct packed {
        u16 low;
        u16 high;
        u2 sel;
        boolean frame_end;
        boolean single;
    } fifo_group_t;

    typedef struct packed {
        logic [14:0] offset;
        u16 low;
        u16 high;
        u2 sel;
        boolean frame_end;
        boolean single;
        boolean chunk_end;
    } command_t;

    fifo_group_t group_word;
    fifo_group_t enqueue_word;
    fifo_group_t ram_snapshot;
    fifo_group_t fetch_word;
    fifo_group_t dispatch_word;
    command_t command_word;
    command_t bus_word;
    wire [35:0] ram_output;

    logic [15:0] pending_data0;
    logic [15:0] pending_data1;
    logic [15:0] pending_data2;
    logic pending_frame_end0;
    logic pending_frame_end1;
    logic pending_frame_end2;
    logic pending_valid0;
    logic pending_valid1;
    logic pending_valid2;
    logic input_offset_parity0;
    logic input_offset_parity1;
    logic input_offset_parity2;
    logic [15:0] selected_pending_data;
    logic selected_pending_frame_end;
    logic selected_pending_valid;
    logic selected_input_offset_parity;
    logic group_valid;
    logic group_single;

    // Keep each pending capture independent of the selected-stream mux.
    // Procedural tests retain the original unknown-input branch behavior.
    function automatic logic pending_single_word(
        input logic pending_valid,
        input logic offset_parity,
        input logic frame_end
    );
        begin
            pending_single_word = 1'b0;
            if (pending_valid) begin
                pending_single_word = 1'b0;
            end else if (offset_parity || frame_end) begin
                pending_single_word = 1'b1;
            end
        end
    endfunction

    wire pending_single0 = pending_single_word(
        pending_valid0, input_offset_parity0, word_in.frame_end);
    wire pending_single1 = pending_single_word(
        pending_valid1, input_offset_parity1, word_in.frame_end);
    wire pending_single2 = pending_single_word(
        pending_valid2, input_offset_parity2, word_in.frame_end);

    logic [8:0] wr_ptr;
    logic [8:0] rd_ptr;
    logic enqueue_valid;
    logic read_wait0;
    logic read_wait1;
    logic read_delivery;
    logic fetch_valid;
    logic dispatch_valid;
    logic command_valid;
    logic [2:0] dispatch_onehot;
    logic [1:0] bus_state;
    logic [2:0] frame_phase;
    logic [1:0] drain_idle_count;

    wire fetch_to_dispatch = fetch_valid && !dispatch_valid;
    wire dispatch_to_command = dispatch_valid && !command_valid;
    wire command_to_bus = command_valid && bus_state == BUS_IDLE;
    wire fetch_space = !fetch_valid || fetch_to_dispatch;
    wire read_busy = read_wait0 || read_wait1 || read_delivery;
    wire read_issue = !read_busy && fetch_space && rd_ptr != wr_ptr;
    wire ownership_idle = (wr_ptr == rd_ptr) && !enqueue_valid &&
                          !read_wait0 && !read_wait1 && !read_delivery &&
                          !fetch_valid && !dispatch_valid && !command_valid &&
                          bus_state == BUS_IDLE;
    wire drain_candidate = stop_request && ownership_idle;

    wire reserve0 = dispatch_to_command && dispatch_onehot[0];
    wire reserve1 = dispatch_to_command && dispatch_onehot[1];
    wire reserve2 = dispatch_to_command && dispatch_onehot[2];

    logic [14:0] address_offset0;
    logic [14:0] address_offset1;
    logic [14:0] address_offset2;
    logic offset0_wrap_single;
    logic offset0_wrap_pair;
    logic offset1_wrap_single;
    logic offset1_wrap_pair;
    logic offset2_wrap_single;
    logic offset2_wrap_pair;
    logic [9:0] chunk_remaining0;
    logic [9:0] chunk_remaining1;
    logic [9:0] chunk_remaining2;
    logic chunk_one0, chunk_two0;
    logic chunk_one1, chunk_two1;
    logic chunk_one2, chunk_two2;
    wire chunk_end0 = dispatch_word.single ? chunk_one0 : chunk_two0;
    wire chunk_end1 = dispatch_word.single ? chunk_one1 : chunk_two1;
    wire chunk_end2 = dispatch_word.single ? chunk_one2 : chunk_two2;

    alta_ram9k #(
        .DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")
    ) fifo_ram (
        .Clk0(SYSCLK), .ClkEn0(1'b1), .AsyncReset0(1'b0),
        .AddressA(wr_ptr[7:0]), .AddressStallA(1'b0),
        .ReA(1'b0), .WeA(nRST && enqueue_valid),
        .ByteEnA(4'b1111), .DataInA(enqueue_word), .DataOutA(),
        .Clk1(SYSCLK), .ClkEn1(1'b1), .AsyncReset1(1'b0),
        .AddressB(rd_ptr[7:0]), .AddressStallB(1'b0),
        .ReB(read_issue), .WeB(1'b0), .ByteEnB(4'b0000), .DataInB(36'b0),
        .DataOutB(ram_output)
    );
    assign ram_snapshot = fifo_group_t'(ram_output);

    // Pair words independently because the serialized producer interleaves
    // camera tags. A lone word is emitted when required for alignment or at a
    // frame boundary; otherwise it waits for the next word of the same stream.
    always_comb begin
        group_valid = 1'b0;
        group_single = 1'b0;
        group_word = '0;
        selected_pending_data = '0;
        selected_pending_frame_end = 1'b0;
        selected_pending_valid = 1'b0;
        selected_input_offset_parity = 1'b0;
        case (word_in.sel)
            2'd0: begin
                selected_pending_data = pending_data0;
                selected_pending_frame_end = pending_frame_end0;
                selected_pending_valid = pending_valid0;
                selected_input_offset_parity = input_offset_parity0;
            end
            2'd1: begin
                selected_pending_data = pending_data1;
                selected_pending_frame_end = pending_frame_end1;
                selected_pending_valid = pending_valid1;
                selected_input_offset_parity = input_offset_parity1;
            end
            2'd2: begin
                selected_pending_data = pending_data2;
                selected_pending_frame_end = pending_frame_end2;
                selected_pending_valid = pending_valid2;
                selected_input_offset_parity = input_offset_parity2;
            end
            default: ;
        endcase

        if (word_in.valid && word_in.sel < 2'd3) begin
            if (selected_pending_valid) begin
                group_valid = 1'b1;
                group_word = {
                    selected_pending_data,
                    word_in.d,
                    word_in.sel,
                    selected_pending_frame_end | word_in.frame_end,
                    1'b0
                };
            end else if (selected_input_offset_parity || word_in.frame_end) begin
                group_valid = 1'b1;
                group_single = 1'b1;
                group_word = {
                    word_in.d,
                    16'd0,
                    word_in.sel,
                    word_in.frame_end,
                    1'b1
                };
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            enqueue_valid <= 1'b0;
            pending_valid0 <= 1'b0;
            pending_valid1 <= 1'b0;
            pending_valid2 <= 1'b0;
            input_offset_parity0 <= 1'b0;
            input_offset_parity1 <= 1'b0;
            input_offset_parity2 <= 1'b0;
        end else begin
            enqueue_valid <= group_valid && !stop_request;
            enqueue_word <= group_word;

            if (!stop_request && word_in.valid) begin
                case (word_in.sel)
                    2'd0: begin
                        input_offset_parity0 <= ~input_offset_parity0;
                        pending_valid0 <= !(pending_valid0 || pending_single0);
                        if (!pending_valid0 && !pending_single0) begin
                            pending_data0 <= word_in.d;
                            pending_frame_end0 <= word_in.frame_end;
                        end
                    end
                    2'd1: begin
                        input_offset_parity1 <= ~input_offset_parity1;
                        pending_valid1 <= !(pending_valid1 || pending_single1);
                        if (!pending_valid1 && !pending_single1) begin
                            pending_data1 <= word_in.d;
                            pending_frame_end1 <= word_in.frame_end;
                        end
                    end
                    2'd2: begin
                        input_offset_parity2 <= ~input_offset_parity2;
                        pending_valid2 <= !(pending_valid2 || pending_single2);
                        if (!pending_valid2 && !pending_single2) begin
                            pending_data2 <= word_in.d;
                            pending_frame_end2 <= word_in.frame_end;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

    // The M9K output register has two clocks of latency in the AGM model. A
    // third ownership FF captures that stable output before any tag decode.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            read_wait0 <= 1'b0;
            read_wait1 <= 1'b0;
            read_delivery <= 1'b0;
            fetch_valid <= 1'b0;
            dispatch_valid <= 1'b0;
            command_valid <= 1'b0;
        end else begin
            read_wait0 <= read_issue;
            read_wait1 <= read_wait0;
            read_delivery <= read_wait1;

            fetch_valid <= (fetch_valid && !fetch_to_dispatch) || read_delivery;
            if (read_delivery)
                fetch_word <= ram_snapshot;

            if (fetch_to_dispatch) begin
                dispatch_word <= fetch_word;
                case (fetch_word.sel)
                    2'd0: dispatch_onehot <= 3'b001;
                    2'd1: dispatch_onehot <= 3'b010;
                    2'd2: dispatch_onehot <= 3'b100;
                    default: dispatch_onehot <= 3'b000;
                endcase
            end
            dispatch_valid <= (dispatch_valid && !dispatch_to_command) ||
                              fetch_to_dispatch;

            command_valid <= (command_valid && !command_to_bus) ||
                             dispatch_to_command;
            if (dispatch_to_command) begin
                command_word.low <= dispatch_word.low;
                command_word.high <= dispatch_word.high;
                command_word.sel <= dispatch_word.sel;
                command_word.frame_end <= dispatch_word.frame_end;
                command_word.single <= dispatch_word.single;
                case (dispatch_onehot)
                    3'b001: begin
                        command_word.offset <= address_offset0;
                        command_word.chunk_end <= chunk_end0;
                    end
                    3'b010: begin
                        command_word.offset <= address_offset1;
                        command_word.chunk_end <= chunk_end1;
                    end
                    3'b100: begin
                        command_word.offset <= address_offset2;
                        command_word.chunk_end <= chunk_end2;
                    end
                    default: begin
                        command_word.offset <= 15'd0;
                        command_word.chunk_end <= 1'b0;
                    end
                endcase
            end
        end
    end

    LOAD_REGISTER #(.WIDTH(9)) write_pointer(
        .clk(SYSCLK),
        .nrst(nRST),
        .load(enqueue_valid),
        .d(wr_ptr + 9'd1),
        .q(wr_ptr)
    );
    LOAD_REGISTER #(.WIDTH(9)) read_pointer(
        .clk(SYSCLK),
        .nrst(nRST),
        .load(read_issue),
        .d(rd_ptr + 9'd1),
        .q(rd_ptr)
    );

    // Cache raw arithmetic during the reservation ownership bubble. Wrap
    // selection remains outside the sum FFs: using a registered wrap flag
    // inside them would delay a new wrap decision by another clock.
    logic [14:0] offset0_raw_single, offset0_raw_pair;
    logic [14:0] offset1_raw_single, offset1_raw_pair;
    logic [14:0] offset2_raw_single, offset2_raw_pair;
    wire [14:0] offset0_single =
        offset0_wrap_single ? BASE0 : offset0_raw_single;
    wire [14:0] offset0_pair =
        offset0_wrap_pair ? BASE0 : offset0_raw_pair;
    wire [14:0] offset1_single =
        offset1_wrap_single ? BASE1 : offset1_raw_single;
    wire [14:0] offset1_pair =
        offset1_wrap_pair ? BASE1 : offset1_raw_pair;
    wire [14:0] offset2_single =
        offset2_wrap_single ? BASE2 : offset2_raw_single;
    wire [14:0] offset2_pair =
        offset2_wrap_pair ? BASE2 : offset2_raw_pair;

    logic [9:0] remaining0_single, remaining0_pair;
    logic [9:0] remaining1_single, remaining1_pair;
    logic [9:0] remaining2_single, remaining2_pair;

    // Cache raw decrements, retaining the original outer chunk_end ternary
    // at reservation. Folding reset into single/pair candidates would change
    // the nested ternary's merge behavior for an X/Z single selector.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            offset0_raw_single <= BASE0 + 15'd1;
            offset0_raw_pair <= BASE0 + 15'd2;
            offset1_raw_single <= BASE1 + 15'd1;
            offset1_raw_pair <= BASE1 + 15'd2;
            offset2_raw_single <= BASE2 + 15'd1;
            offset2_raw_pair <= BASE2 + 15'd2;
            remaining0_single <= INITIAL_CHUNK_REMAINING - 10'd1;
            remaining0_pair <= INITIAL_CHUNK_REMAINING - 10'd2;
            remaining1_single <= INITIAL_CHUNK_REMAINING - 10'd1;
            remaining1_pair <= INITIAL_CHUNK_REMAINING - 10'd2;
            remaining2_single <= INITIAL_CHUNK_REMAINING - 10'd1;
            remaining2_pair <= INITIAL_CHUNK_REMAINING - 10'd2;
        end else begin
            offset0_raw_single <= address_offset0 + 15'd1;
            offset0_raw_pair <= address_offset0 + 15'd2;
            offset1_raw_single <= address_offset1 + 15'd1;
            offset1_raw_pair <= address_offset1 + 15'd2;
            offset2_raw_single <= address_offset2 + 15'd1;
            offset2_raw_pair <= address_offset2 + 15'd2;
            remaining0_single <= chunk_remaining0 - 10'd1;
            remaining0_pair <= chunk_remaining0 - 10'd2;
            remaining1_single <= chunk_remaining1 - 10'd1;
            remaining1_pair <= chunk_remaining1 - 10'd2;
            remaining2_single <= chunk_remaining2 - 10'd1;
            remaining2_pair <= chunk_remaining2 - 10'd2;
        end
    end

    // A reservation is followed by a command/bus ownership bubble. Register
    // the wrap decisions during that bubble so the reservation mux selects a
    // flag instead of placing a wide compare on the address advance path.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            offset0_wrap_single <= (BASE0 == LAST0);
            offset0_wrap_pair <= (BASE0 == (LAST0 - 15'd1));
            offset1_wrap_single <= (BASE1 == LAST1);
            offset1_wrap_pair <= (BASE1 == (LAST1 - 15'd1));
            offset2_wrap_single <= (BASE2 == LAST2);
            offset2_wrap_pair <= (BASE2 == (LAST2 - 15'd1));
        end else begin
            offset0_wrap_single <= (address_offset0 == LAST0);
            offset0_wrap_pair <= (address_offset0 == (LAST0 - 15'd1));
            offset1_wrap_single <= (address_offset1 == LAST1);
            offset1_wrap_pair <= (address_offset1 == (LAST1 - 15'd1));
            offset2_wrap_single <= (address_offset2 == LAST2);
            offset2_wrap_pair <= (address_offset2 == (LAST2 - 15'd1));
        end
    end

    // Counter changes occur only on reservations. The command ownership
    // bubble forbids another reservation on the next edge, allowing these
    // local predicates to refresh before they are consumed again. Keep the
    // ternary above so an unknown single selector retains its merge behavior.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            chunk_one0 <= (INITIAL_CHUNK_REMAINING == 10'd1);
            chunk_two0 <= (INITIAL_CHUNK_REMAINING == 10'd2);
            chunk_one1 <= (INITIAL_CHUNK_REMAINING == 10'd1);
            chunk_two1 <= (INITIAL_CHUNK_REMAINING == 10'd2);
            chunk_one2 <= (INITIAL_CHUNK_REMAINING == 10'd1);
            chunk_two2 <= (INITIAL_CHUNK_REMAINING == 10'd2);
        end else begin
            chunk_one0 <= (chunk_remaining0 == 10'd1);
            chunk_two0 <= (chunk_remaining0 == 10'd2);
            chunk_one1 <= (chunk_remaining1 == 10'd1);
            chunk_two1 <= (chunk_remaining1 == 10'd2);
            chunk_one2 <= (chunk_remaining2 == 10'd1);
            chunk_two2 <= (chunk_remaining2 == 10'd2);
        end
    end

    // Reservation consumes only registered dispatch metadata. Each stream has
    // a local enable, so address and chunk arithmetic do not share a tag mux.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            address_offset0 <= BASE0;
            address_offset1 <= BASE1;
            address_offset2 <= BASE2;
            chunk_remaining0 <= INITIAL_CHUNK_REMAINING;
            chunk_remaining1 <= INITIAL_CHUNK_REMAINING;
            chunk_remaining2 <= INITIAL_CHUNK_REMAINING;
        end else begin
            if (reserve0) begin
                address_offset0 <= dispatch_word.single ? offset0_single : offset0_pair;
                chunk_remaining0 <= chunk_end0 ?
                                    INITIAL_CHUNK_REMAINING :
                                    (dispatch_word.single ? remaining0_single : remaining0_pair);
            end
            if (reserve1) begin
                address_offset1 <= dispatch_word.single ? offset1_single : offset1_pair;
                chunk_remaining1 <= chunk_end1 ?
                                    INITIAL_CHUNK_REMAINING :
                                    (dispatch_word.single ? remaining1_single : remaining1_pair);
            end
            if (reserve2) begin
                address_offset2 <= dispatch_word.single ? offset2_single : offset2_pair;
                chunk_remaining2 <= chunk_end2 ?
                                    INITIAL_CHUNK_REMAINING :
                                    (dispatch_word.single ? remaining2_single : remaining2_pair);
            end
        end
    end

    // STOP drains accepted FIFO ownership before the lifecycle controller
    // asserts writer reset. An unpaired halfword is intentionally excluded
    // from the idle condition and is discarded by that reset.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            drain_idle_count <= 2'd0;
            drain_done <= 1'b0;
        end else if (!stop_request || !drain_candidate) begin
            drain_idle_count <= 2'd0;
            drain_done <= 1'b0;
        end else begin
            if (drain_idle_count != 2'd2)
                drain_idle_count <= drain_idle_count + 2'd1;
            drain_done <= drain_idle_count >= 2'd1;
        end
    end

    // A non-overlapped address/data state machine intentionally inserts a
    // clean registered boundary. With an unstalled slave it completes one
    // grouped write every three to four clocks, still exceeding the maximum
    // aggregate producer rate at 160 MHz.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            bus_state <= BUS_IDLE;
            interrupts_out <= 3'b000;
            frame_end_out <= 3'b000;
            frame_phase <= 3'b000;
        end else begin
            case (bus_state)
                BUS_IDLE: begin
                    if (command_valid) begin
                        bus_word <= command_word;
                        bus_state <= BUS_ADDRESS;
                    end
                end
                BUS_ADDRESS: begin
                    if (ahb.hreadyout)
                        bus_state <= BUS_DATA;
                end
                BUS_DATA: begin
                    if (ahb.hreadyout) begin
                        bus_state <= BUS_IDLE;
                        case (bus_word.sel)
                            2'd0: begin
                                if (bus_word.frame_end)
                                    frame_phase[0] <= ~frame_phase[0];
                                if (bus_word.chunk_end) begin
                                    frame_end_out[0] <= bus_word.frame_end ?
                                        ~frame_phase[0] : frame_phase[0];
                                    interrupts_out[0] <= ~interrupts_out[0];
                                end
                            end
                            2'd1: begin
                                if (bus_word.frame_end)
                                    frame_phase[1] <= ~frame_phase[1];
                                if (bus_word.chunk_end) begin
                                    frame_end_out[1] <= bus_word.frame_end ?
                                        ~frame_phase[1] : frame_phase[1];
                                    interrupts_out[1] <= ~interrupts_out[1];
                                end
                            end
                            2'd2: begin
                                if (bus_word.frame_end)
                                    frame_phase[2] <= ~frame_phase[2];
                                if (bus_word.chunk_end) begin
                                    frame_end_out[2] <= bus_word.frame_end ?
                                        ~frame_phase[2] : frame_phase[2];
                                    interrupts_out[2] <= ~interrupts_out[2];
                                end
                            end
                            default: ;
                        endcase
                    end
                end
                default: bus_state <= BUS_IDLE;
            endcase
        end
    end

    assign ahb.hready = ahb.hreadyout;
    assign ahb.hsel = bus_state != BUS_IDLE;
    assign ahb.htrans = bus_state == BUS_ADDRESS ? 2'b10 : 2'b00;
    assign ahb.hsize = bus_word.single ? 3'b001 : 3'b010;
    assign ahb.hburst = 3'b000;
    assign ahb.hwrite = 1'b1;
    assign ahb.haddr = {16'h2001, bus_word.offset, 1'b0};
    assign ahb.hwdata = bus_word.single ?
                        (bus_word.offset[0] ? {bus_word.low, 16'd0} :
                                              {16'd0, bus_word.low}) :
                        {bus_word.high, bus_word.low};

`ifdef PIPELINE3_SIM_CHECKS
    logic prior_dispatch_to_command;

    always @(posedge SYSCLK) if (nRST) begin
        assert (!(dispatch_to_command && prior_dispatch_to_command))
            else $fatal(1, "AHB adjacent reservations violate lookahead bubble");
        prior_dispatch_to_command <= dispatch_to_command;
        if (reserve0)
            assert ((offset0_raw_single === (address_offset0 + 15'd1)) &&
                    (offset0_raw_pair === (address_offset0 + 15'd2)) &&
                    (remaining0_single === (chunk_remaining0 - 10'd1)) &&
                    (remaining0_pair === (chunk_remaining0 - 10'd2)))
                else $fatal(1, "AHB stale reservation arithmetic camera 0");
        if (reserve1)
            assert ((offset1_raw_single === (address_offset1 + 15'd1)) &&
                    (offset1_raw_pair === (address_offset1 + 15'd2)) &&
                    (remaining1_single === (chunk_remaining1 - 10'd1)) &&
                    (remaining1_pair === (chunk_remaining1 - 10'd2)))
                else $fatal(1, "AHB stale reservation arithmetic camera 1");
        if (reserve2)
            assert ((offset2_raw_single === (address_offset2 + 15'd1)) &&
                    (offset2_raw_pair === (address_offset2 + 15'd2)) &&
                    (remaining2_single === (chunk_remaining2 - 10'd1)) &&
                    (remaining2_pair === (chunk_remaining2 - 10'd2)))
                else $fatal(1, "AHB stale reservation arithmetic camera 2");
        if (reserve0)
            assert ((chunk_one0 === (chunk_remaining0 == 10'd1)) &&
                    (chunk_two0 === (chunk_remaining0 == 10'd2)))
                else $fatal(1, "AHB stale chunk predicates camera 0");
        if (reserve1)
            assert ((chunk_one1 === (chunk_remaining1 == 10'd1)) &&
                    (chunk_two1 === (chunk_remaining1 == 10'd2)))
                else $fatal(1, "AHB stale chunk predicates camera 1");
        if (reserve2)
            assert ((chunk_one2 === (chunk_remaining2 == 10'd1)) &&
                    (chunk_two2 === (chunk_remaining2 == 10'd2)))
                else $fatal(1, "AHB stale chunk predicates camera 2");
        if (word_in.valid)
            assert (word_in.sel < 3)
                else $fatal(1, "AHB invalid camera tag");
        if (enqueue_valid)
            assert ((wr_ptr - rd_ptr) < 9'd256 || read_issue)
                else $fatal(1, "AHB shared FIFO overrun");
        assert (!(read_delivery && fetch_valid && !fetch_to_dispatch))
            else $fatal(1, "AHB fetch stage overwrite");
        if (dispatch_valid)
            assert ($onehot(dispatch_onehot))
                else $fatal(1, "AHB dispatch tag is not one-hot");
    end else begin
        prior_dispatch_to_command <= 1'b0;
    end
`endif
endmodule
