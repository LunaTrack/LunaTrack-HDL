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

// One tagged stream, one 256 x 35 simple-dual-port M9K. Independent ports
// allow writes during reads and AHB stalls; no camera or RAM-port arbitration.
// The camera producer cannot stall: exceeding this shared capacity is UB.
module AHB_MEM16_PIPELINE #(
    parameter integer CHUNK_BYTES = 1400,
    parameter integer CHUNK_COUNT = 15
)(
    input logic nRST,
    input logic SYSCLK,
    input packed16_t word_in,
    ahb_master_if ahb,
    output logic [2:0] interrupts_out,
    output logic [2:0] frame_end_out
);
    localparam integer CHUNK_HALFWORDS = CHUNK_BYTES / 2;
    localparam integer CHANNEL_HALFWORDS = CHUNK_HALFWORDS * CHUNK_COUNT;
    // Reserve addresses/chunk boundaries before the FIFO. The 35-bit record
    // fits its existing 256 x 36 physical mode, removing camera counter work
    // from the HREADYOUT-controlled drain stages.
    typedef struct packed {
        logic [14:0] offset;
        logic chunk_end;
        u2 sel;
        boolean frame_end;
        u16 d;
    } fifo_word_t;
    // No reset on RAM/data registers: valid bits own initialization.
    fifo_word_t enqueue_word, ram_snapshot, stage_word, addr_word, data_word;
    wire [35:0] ram_output;
    packed16_t ingress_word;
    logic [2:0] accept_camera;
    logic [2:0] offset_accept, chunk_accept;
    logic [8:0] wr_ptr, rd_ptr;
    logic enqueue_valid, read_pending, read_delivery, stage_valid, addr_valid, data_valid;
    wire advance = ahb.hreadyout;
    wire addr_free = (!addr_valid && !data_valid) || advance;
    wire source_valid = stage_valid || read_delivery;
    wire take_stage = source_valid && addr_free;
    // A delivery can bypass the holding register. Reserve another RAM result
    // only when the preceding owned result is consumed or no result is owned.
    wire read_issue = !read_pending && (!source_valid || take_stage) && (rd_ptr != wr_ptr);
    wire hold_delivery = read_delivery && !addr_free;

    // Read the head every clock. Both physical 18-bit halves use the M9K
    // output FF, replacing the external 35-bit snapshot at the same edge.
    // read_pending/read_delivery still own the two-clock result; speculative
    // reads during empty/stalled cycles are ignored. No HREADY clock gating.
    alta_ram9k #(
        .DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")
    ) fifo_ram (
        .Clk0(SYSCLK), .ClkEn0(1'b1), .AsyncReset0(1'b0),
        .AddressA(wr_ptr[7:0]), .AddressStallA(1'b0),
        .ReA(1'b0), .WeA(nRST && enqueue_valid),
        .ByteEnA(4'b1111), .DataInA({1'b0, enqueue_word}), .DataOutA(),
        .Clk1(SYSCLK), .ClkEn1(1'b1), .AsyncReset1(1'b0),
        .AddressB(rd_ptr[7:0]), .AddressStallB(1'b0),
        .ReB(1'b1), .WeB(1'b0), .ByteEnB(4'b0000), .DataInB(36'b0),
        .DataOutB(ram_output)
    );
    assign ram_snapshot = fifo_word_t'(ram_output[34:0]);

    // One pending synchronous RAM read and one held result. Issue can overlap
    // draining that result. Sustained unstalled throughput is one word / 2 clocks.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            enqueue_valid <= 0;
            accept_camera <= 0;
            read_pending <= 0;
            read_delivery <= 0;
        end else begin
            accept_camera <= {word_in.valid && word_in.sel == 2'd2,
                              word_in.valid && word_in.sel == 2'd1,
                              word_in.valid && word_in.sel == 2'd0};
            enqueue_valid <= |accept_camera;
            read_pending <= read_issue;
            read_delivery <= read_pending;
        end
    end

    // Register offset/chunk acceptance alongside ingress on the same edge.
    // Synthesis may merge these identical copies when that improves packing.
    LOAD_REGISTER #(.WIDTH(6)) counter_acceptance(
        .clk(SYSCLK), .nrst(nRST), .load(1'b1),
        .d({2{{word_in.valid && word_in.sel == 2'd2,
               word_in.valid && word_in.sel == 2'd1,
               word_in.valid && word_in.sel == 2'd0}}}),
        .q({chunk_accept, offset_accept}));

    // Retire the physical RAM address when its result enters ram_snapshot.
    // A delivery reaches the address stage directly if free, otherwise it is
    // saved in stage_word. The direct path preserves one word / two clocks.
    LOAD_REGISTER #(.WIDTH(9)) write_pointer(
        .clk(SYSCLK), .nrst(nRST), .load(enqueue_valid), .d(wr_ptr + 9'd1), .q(wr_ptr));
    LOAD_REGISTER #(.WIDTH(9)) read_pointer(
        .clk(SYSCLK), .nrst(nRST), .load(read_pending), .d(rd_ptr + 9'd1), .q(rd_ptr));
    LOAD_REGISTER held_valid(
        .clk(SYSCLK), .nrst(nRST), .load(1'b1),
        .d((stage_valid && !take_stage) || hold_delivery), .q(stage_valid));
    LOAD_REGISTER address_valid(
        .clk(SYSCLK), .nrst(nRST), .load(addr_free), .d(source_valid), .q(addr_valid));
    LOAD_REGISTER completed_valid(
        .clk(SYSCLK), .nrst(nRST), .load(advance), .d(addr_valid), .q(data_valid));
    LOAD_REGISTER #(.WIDTH(35), .RESETTABLE(0)) read_capture(
        .clk(SYSCLK), .nrst(1'b1), .load(hold_delivery), .d(ram_snapshot), .q(stage_word));
    LOAD_REGISTER #(.WIDTH(35), .RESETTABLE(0)) address_capture(
        .clk(SYSCLK), .nrst(1'b1), .load(addr_free),
        .d(stage_valid ? stage_word : ram_snapshot), .q(addr_word));
    // The completed phase needs events and payload only; the address has
    // already been accepted. Avoid preserving 15 unused physical mux FFs.
    LOAD_REGISTER #(.WIDTH(20), .RESETTABLE(0)) data_capture(
        .clk(SYSCLK), .nrst(1'b1), .load(advance),
        .d({addr_word.chunk_end, addr_word.sel, addr_word.frame_end, addr_word.d}),
        .q({data_word.chunk_end, data_word.sel, data_word.frame_end, data_word.d}));
    assign data_word.offset = 15'd0;

    assign ahb.hready = advance;
    assign ahb.hsel = addr_valid || data_valid;
    assign ahb.htrans = addr_valid ? 2'b10 : 2'b00;
    assign ahb.hsize = 3'b001;
    assign ahb.hburst = 3'b000;
    assign ahb.hwrite = 1'b1;
    assign ahb.haddr = {16'h2001, addr_word.offset, 1'b0};
    assign ahb.hwdata = {data_word.d, data_word.d};

    // Absolute offsets avoid adding a camera base on the bus address path.
    // Split the increment at eight bits, as in the original controller.
    localparam logic [14:0] BASE0 = CHANNEL_HALFWORDS * 0;
    localparam logic [14:0] LAST0 = CHANNEL_HALFWORDS * 1 - 1;
    logic [6:0] offset0_hi;
    logic [7:0] offset0_lo;
    logic [9:0] chunk0;
    localparam logic [14:0] BASE1 = CHANNEL_HALFWORDS * 1;
    localparam logic [14:0] LAST1 = CHANNEL_HALFWORDS * 2 - 1;
    logic [6:0] offset1_hi;
    logic [7:0] offset1_lo;
    logic [9:0] chunk1;
    localparam logic [14:0] BASE2 = CHANNEL_HALFWORDS * 2;
    localparam logic [14:0] LAST2 = CHANNEL_HALFWORDS * 3 - 1;
    logic [6:0] offset2_hi;
    logic [7:0] offset2_lo;
    logic [9:0] chunk2;
    localparam logic [9:0] CHUNK_RELOAD = CHUNK_HALFWORDS - 1;
    logic [2:0] offset_wrap, low_carry, high_carry, chunk_end, chunk_borrow, chunk_high_borrow;
    wire [14:0] camera_offset[3];
    wire [9:0] camera_chunk[3];
    assign camera_offset[0] = {offset0_hi, offset0_lo};
    assign camera_offset[1] = {offset1_hi, offset1_lo};
    assign camera_offset[2] = {offset2_hi, offset2_lo};
    assign camera_chunk[0] = chunk0;
    assign camera_chunk[1] = chunk1;
    assign camera_chunk[2] = chunk2;
    // These flags describe the CURRENT counters. On an accepted word, compute
    // their next values from the penultimate count, alongside the increment.
    // Acceptance no longer traverses a wide comparator before the high carry.
    for (genvar cam = 0; cam < 3; cam++) begin : counter_decode
        localparam logic [14:0] BASE = CHANNEL_HALFWORDS * cam;
        localparam logic [14:0] LAST = CHANNEL_HALFWORDS * (cam + 1) - 1;
        LOAD_REGISTER #(.WIDTH(6),
            .RESET_VALUE({(BASE == LAST), (BASE[7:0] == 8'hff), (BASE[10:0] == 11'h7ff),
                          (CHUNK_HALFWORDS == 1), (CHUNK_RELOAD[4:0] == 0),
                          (CHUNK_RELOAD[7:0] == 0)})) flags(
            .clk(SYSCLK), .nrst(nRST), .load(offset_accept[cam]),
            .d({offset_wrap[cam] ? (BASE == LAST) : camera_offset[cam] == LAST - 15'd1,
                offset_wrap[cam] ? (BASE[7:0] == 8'hff) : camera_offset[cam][7:0] == 8'hfe,
                offset_wrap[cam] ? (BASE[10:0] == 11'h7ff) : camera_offset[cam][10:0] == 11'h7fe,
                chunk_end[cam] ? (CHUNK_HALFWORDS == 1) : camera_chunk[cam] == 10'd1,
                chunk_end[cam] ? (CHUNK_RELOAD[4:0] == 0) : camera_chunk[cam][4:0] == 5'd1,
                chunk_end[cam] ? (CHUNK_RELOAD[7:0] == 0) : camera_chunk[cam][7:0] == 8'd1}),
            .q({offset_wrap[cam], low_carry[cam], high_carry[cam], chunk_end[cam],
                chunk_borrow[cam], chunk_high_borrow[cam]}));
    end
    logic [14:0] selected_offset;
    logic selected_chunk_end;
    always_comb begin
        selected_offset = ({15{accept_camera[0]}} & {offset0_hi, offset0_lo}) |
                          ({15{accept_camera[1]}} & {offset1_hi, offset1_lo}) |
                          ({15{accept_camera[2]}} & {offset2_hi, offset2_lo});
        selected_chunk_end = |(accept_camera & chunk_end);
    end
    // Decode acceptance before the counter/reservation stage. Payloads are
    // captured unconditionally; only the registered one-hot valid owns them.
    always_ff @(posedge SYSCLK) begin
        ingress_word <= word_in;
        enqueue_word <= {selected_offset, selected_chunk_end,
                         ingress_word.sel, ingress_word.frame_end, ingress_word.d};
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            offset0_hi <= BASE0[14:8]; offset0_lo <= BASE0[7:0];
            offset1_hi <= BASE1[14:8]; offset1_lo <= BASE1[7:0];
            offset2_hi <= BASE2[14:8]; offset2_lo <= BASE2[7:0];
            chunk0 <= CHUNK_HALFWORDS - 1;
            chunk1 <= CHUNK_HALFWORDS - 1;
            chunk2 <= CHUNK_HALFWORDS - 1;
        end else begin
            // A zero increment preserves idle state through the arithmetic
            // data path, rather than a wide self-hold mux/clock-enable bank.
            offset0_lo <= (offset_accept[0] && offset_wrap[0]) ?
                          BASE0[7:0] : offset0_lo + {7'd0, offset_accept[0]};
            offset0_hi[2:0] <= (offset_accept[0] && offset_wrap[0]) ?
                              BASE0[10:8] : offset0_hi[2:0] + {2'd0, (offset_accept[0] && low_carry[0])};
            offset0_hi[6:3] <= (offset_accept[0] && offset_wrap[0]) ?
                              BASE0[14:11] : offset0_hi[6:3] + {3'd0, (offset_accept[0] && high_carry[0])};
            offset1_lo <= (offset_accept[1] && offset_wrap[1]) ?
                          BASE1[7:0] : offset1_lo + {7'd0, offset_accept[1]};
            offset1_hi[2:0] <= (offset_accept[1] && offset_wrap[1]) ?
                              BASE1[10:8] : offset1_hi[2:0] + {2'd0, (offset_accept[1] && low_carry[1])};
            offset1_hi[6:3] <= (offset_accept[1] && offset_wrap[1]) ?
                              BASE1[14:11] : offset1_hi[6:3] + {3'd0, (offset_accept[1] && high_carry[1])};
            offset2_lo <= (offset_accept[2] && offset_wrap[2]) ?
                          BASE2[7:0] : offset2_lo + {7'd0, offset_accept[2]};
            offset2_hi[2:0] <= (offset_accept[2] && offset_wrap[2]) ?
                              BASE2[10:8] : offset2_hi[2:0] + {2'd0, (offset_accept[2] && low_carry[2])};
            offset2_hi[6:3] <= (offset_accept[2] && offset_wrap[2]) ?
                              BASE2[14:11] : offset2_hi[6:3] + {3'd0, (offset_accept[2] && high_carry[2])};
            // Independent 5/3/2-bit subtractors use registered borrow flags.
            chunk0[4:0] <= (chunk_accept[0] && chunk_end[0]) ? CHUNK_RELOAD[4:0] :
                           chunk0[4:0] - {4'd0, chunk_accept[0]};
            chunk0[7:5] <= (chunk_accept[0] && chunk_end[0]) ? CHUNK_RELOAD[7:5] :
                           chunk0[7:5] - {2'd0, (chunk_accept[0] && chunk_borrow[0])};
            chunk0[9:8] <= (chunk_accept[0] && chunk_end[0]) ? CHUNK_RELOAD[9:8] :
                           chunk0[9:8] - {1'b0, (chunk_accept[0] && chunk_high_borrow[0])};
            chunk1[4:0] <= (chunk_accept[1] && chunk_end[1]) ? CHUNK_RELOAD[4:0] :
                           chunk1[4:0] - {4'd0, chunk_accept[1]};
            chunk1[7:5] <= (chunk_accept[1] && chunk_end[1]) ? CHUNK_RELOAD[7:5] :
                           chunk1[7:5] - {2'd0, (chunk_accept[1] && chunk_borrow[1])};
            chunk1[9:8] <= (chunk_accept[1] && chunk_end[1]) ? CHUNK_RELOAD[9:8] :
                           chunk1[9:8] - {1'b0, (chunk_accept[1] && chunk_high_borrow[1])};
            chunk2[4:0] <= (chunk_accept[2] && chunk_end[2]) ? CHUNK_RELOAD[4:0] :
                           chunk2[4:0] - {4'd0, chunk_accept[2]};
            chunk2[7:5] <= (chunk_accept[2] && chunk_end[2]) ? CHUNK_RELOAD[7:5] :
                           chunk2[7:5] - {2'd0, (chunk_accept[2] && chunk_borrow[2])};
            chunk2[9:8] <= (chunk_accept[2] && chunk_end[2]) ? CHUNK_RELOAD[9:8] :
                           chunk2[9:8] - {1'b0, (chunk_accept[2] && chunk_high_borrow[2])};
        end
    end

    // Publish interrupts only when the associated AHB data phase completes.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            interrupts_out <= 0; frame_end_out <= 0;
        end else if (data_valid && advance) begin
            case (data_word.sel)
                2'd0: begin
                    if (data_word.frame_end) frame_end_out[0] <= ~frame_end_out[0];
                    if (data_word.chunk_end) interrupts_out[0] <= ~interrupts_out[0];
                end
                2'd1: begin
                    if (data_word.frame_end) frame_end_out[1] <= ~frame_end_out[1];
                    if (data_word.chunk_end) interrupts_out[1] <= ~interrupts_out[1];
                end
                2'd2: begin
                    if (data_word.frame_end) frame_end_out[2] <= ~frame_end_out[2];
                    if (data_word.chunk_end) interrupts_out[2] <= ~interrupts_out[2];
                end
                default: ;
            endcase
        end
    end
`ifdef PIPELINE3_SIM_CHECKS
    always @(posedge SYSCLK) if (nRST) begin
        assert (!(stage_valid && read_delivery))
            else $fatal(1, "AHB held and delivered RAM words must have exclusive ownership");
        if (word_in.valid) begin
            assert (word_in.sel < 3) else $fatal(1, "AHB invalid camera tag");
        end
        if (enqueue_valid) begin
            // The issued head already belongs to read_pending, even though
            // its physical address is retired at result capture on this edge.
            assert ((wr_ptr - rd_ptr - {8'd0, read_pending}) < 9'd256 || read_issue)
                else $fatal(1, "AHB shared FIFO overrun");
        end
        assert (!(read_pending && stage_valid)) else $fatal(1, "AHB read result overwrite");
    end
`endif
endmodule
