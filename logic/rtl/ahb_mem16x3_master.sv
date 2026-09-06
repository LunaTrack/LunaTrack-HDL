// Three-camera AHB-Lite writer.
//
// Each camera already owns one M9K for its DPCM line buffer.  Port B's other
// 256-word half is used here as a 16-bit payload + frame-end FIFO.  The FIFO
// deliberately has one registered output word only: it is not a prefetcher
// with a multi-entry output skid.  Its BRAM depth absorbs SRAM arbitration
// stalls, while the output register makes an AHB word available without a
// BRAM-to-AHB combinational timing path.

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

module BRAM_WORD_FIFO #(
    // With alta_ram9k PORTB_OUTREG="yes", the conservative timing is three
    // SYSCLK edges from ReB to capture.  Set this to two for PORTB_OUTREG="no".
    parameter integer MEM_READ_LATENCY = 3
) (
    input logic nRST,
    input logic CLK,

    input u16 input_data,
    input boolean input_frame_end,
    input boolean input_valid,
    output boolean input_ready,

    tdp18_port_if mem,

    output u16 output_data,
    output boolean output_frame_end,
    output boolean output_valid,
    input boolean output_consume
);
    // A conventional pointer/full FIFO avoids a nine-bit occupancy adder on
    // the SYSCLK critical path.  A BRAM read removes the word from this
    // physical queue; the one-word output register is additional elasticity.
    logic [8:0] wr_ptr, rd_ptr;
    u8 read_addr_hold, write_addr_hold;
    boolean read_start_pending;
    boolean mem_empty, mem_full;
    logic [MEM_READ_LATENCY-1:0] read_pipe;
    boolean read_inflight, read_issue, write_issue, read_arrival;
    boolean want_read, read_start;
    u16 ingress_data;
    boolean ingress_frame_end, ingress_valid;
    u16 out_data;
    boolean out_frame_end, out_valid;

    always_comb begin
        read_inflight = |read_pipe;
        read_arrival = read_pipe[MEM_READ_LATENCY-1];

        // Refill only when the output register is empty or being consumed.
        // A same-cycle input word takes precedence while there is RAM space;
        // that guarantees a CDC word is never discarded due to a read/write
        // collision on the single BRAM B port.
        // Refill on the cycle after the output register is consumed.  The
        // tempting same-cycle refill creates an out_valid -> arbiter -> ReB
        // feedback path; the one-cycle bubble is harmless at the measured
        // camera rate (and still leaves >2x aggregate throughput margin).
        want_read = !read_inflight && !read_start_pending && !mem_empty && !out_valid;
        // Schedule the read one cycle before asserting ReB.  The address is
        // then supplied by read_addr_hold (a register), not by rd_ptr's
        // pointer/carry cone directly into the M9K address pins.
        read_issue = read_start_pending;
        read_start = want_read && (!input_valid || mem_full);
        // Do not write until an outstanding read has reached the output
        // register.  Besides matching a single-port RAM cleanly, this makes
        // PORTB_OUTREG="no" safe: its combinational DataOut cannot be
        // overwritten by a following write before we capture it.
        // The CDC sees only this registered one-word ingress slot.  It can
        // therefore complete its handshake even while the BRAM is full; the
        // pointer/full comparator is no longer on the CDC ready timing path.
        input_ready = !ingress_valid;
        write_issue = ingress_valid && !mem_full && !read_issue &&
                      !read_inflight && !read_start_pending && !read_start;

        mem.wr_en = write_issue;
        mem.rd_en = read_issue;
        mem.din = {1'b0, ingress_frame_end, ingress_data};
        // The read address is captured one cycle before ReB.  Outside a
        // write, keep that register permanently on the M9K address pins;
        // driving rd_ptr while idle creates an unnecessary pointer/comparator
        // path into the M9K without changing any observable RAM operation.
        // Holding it also makes registered and unregistered RAM outputs
        // unambiguous throughout the complete read transaction.
        if (write_issue)
            mem.addr = write_addr_hold;
        else
            mem.addr = read_addr_hold;
    end

    assign output_data = out_data;
    assign output_frame_end = out_frame_end;
    assign output_valid = out_valid;

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
            read_addr_hold <= 0;
            write_addr_hold <= 0;
            read_pipe <= '0;
            read_start_pending <= 0;
            ingress_data <= 0;
            ingress_frame_end <= 0;
            ingress_valid <= 0;
            mem_empty <= 1;
            mem_full <= 0;
            out_data <= 0;
            out_frame_end <= 0;
            out_valid <= 0;
        end else begin
            // Pointer comparisons are deliberately registered.  Commands
            // cannot follow a pointer update for at least one cycle (the
            // B-port has an explicit read/write issue pipeline), so these
            // values remain exact when consumed while removing equality trees
            // from the M9K/clock-enable control cones.
            mem_empty <= (wr_ptr == rd_ptr);
            mem_full <= (wr_ptr[8] != rd_ptr[8]) && (wr_ptr[7:0] == rd_ptr[7:0]);
            read_pipe <= {read_pipe[MEM_READ_LATENCY-2:0], read_issue};
            read_start_pending <= read_start;

            if (input_valid && input_ready) begin
                ingress_data <= input_data;
                ingress_frame_end <= input_frame_end;
                ingress_valid <= 1;
                // The ingress slot owns this word until write_issue.  No
                // intervening write can advance wr_ptr, so this captures the
                // exact eventual RAM address and keeps the pointer off the
                // RAM-address pins during an actual write.
                write_addr_hold <= wr_ptr[7:0];
            end else if (write_issue) begin
                ingress_valid <= 0;
            end

            // BRAM queue state.  A B-port operation is either a read or a
            // write, never both, so empty/full updates are simple and exact.
            if (write_issue) begin
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (read_start) begin
                read_addr_hold <= rd_ptr[7:0];
            end
            if (read_issue) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            // A returning BRAM word may replace a word consumed by AHB in
            // the same clock.  No second LUT-based skid buffer is required.
            if (read_arrival) begin
                out_data <= mem.dout[15:0];
                out_frame_end <= mem.dout[16];
                out_valid <= 1;
            end else if (output_consume && out_valid) begin
                out_valid <= 0;
            end
        end
    end
endmodule

module AHB_MEM16x3_MASTER #(
    parameter integer FIFO_MEM_READ_LATENCY = 3,
    parameter integer CHUNK_BYTES = 1400,
    parameter integer CHUNK_COUNT = 15
) (
    input logic nRST,
    input logic SYSCLK,
    input u16 datas[3],
    input boolean data_valids[3],
    input boolean frame_ends[3],
    output boolean data_readys[3],
    tdp18_port_if mems[3],
    ahb_master_if ahb,
    output logic interrupts_out[3],
    output logic frame_end_out[3]
);
    localparam logic [31:0] CAM_BUFFER_BASE = 32'h2001_0000;
    localparam integer CHUNK_HALFWORDS = CHUNK_BYTES / 2;
    localparam integer CHANNEL_HALFWORDS = CHUNK_HALFWORDS * CHUNK_COUNT;
    localparam logic [14:0] CHANNEL0_BASE = 15'd0;
    localparam logic [14:0] CHANNEL1_BASE = CHANNEL_HALFWORDS;
    localparam logic [14:0] CHANNEL2_BASE = CHANNEL_HALFWORDS * 2;
    localparam logic [14:0] CHANNEL0_LAST = CHANNEL_HALFWORDS - 1;
    localparam logic [14:0] CHANNEL1_LAST = CHANNEL_HALFWORDS * 2 - 1;
    localparam logic [14:0] CHANNEL2_LAST = CHANNEL_HALFWORDS * 3 - 1;

    // The chosen range occupies 3 * 10,500 halfwords = 63,000 bytes, well
    // within the address window beginning at 0x20010000.
    // Keep these as distinct registers rather than indexed arrays.  AGM's
    // mapper otherwise builds a wide variable-index read/modify/write mux
    // from FIFO valid through arbitration into every counter bit.
    // These are deliberately split instead of written as one 15-bit
    // counter.  The previous inferred 15-bit add/compare carry chain was
    // the SYSCLK critical path.  Explicit high/low updates preserve the
    // exact absolute address sequence while limiting a carry chain to 8
    // bits (low) or 7 bits (high).
    logic [6:0] channel_offset0_hi, channel_offset1_hi, channel_offset2_hi;
    logic [7:0] channel_offset0_lo, channel_offset1_lo, channel_offset2_lo;
    logic [9:0] chunk_remaining0, chunk_remaining1, chunk_remaining2;

    u16 fifo_data[3];
    boolean fifo_frame_end[3], fifo_valid[3], fifo_consume[3];
    generate
        for (genvar i = 0; i < 3; i++) begin : gen_camera_fifo
            BRAM_WORD_FIFO #(
                .MEM_READ_LATENCY(FIFO_MEM_READ_LATENCY)
            ) fifo (
                .nRST(nRST),
                .CLK(SYSCLK),
                .input_data(datas[i]),
                .input_frame_end(frame_ends[i]),
                .input_valid(data_valids[i]),
                .input_ready(data_readys[i]),
                .mem(mems[i]),
                .output_data(fifo_data[i]),
                .output_frame_end(fifo_frame_end[i]),
                .output_valid(fifo_valid[i]),
                .output_consume(fifo_consume[i])
            );
        end
    endgenerate

    // Two registered AHB phases.  One completed transfer and one new address
    // can advance on each HREADYOUT-high SYSCLK edge.
    boolean addr_valid, data_valid;
    u16 addr_data, data_data;
    boolean addr_frame_end, data_frame_end;
    logic [1:0] addr_channel, data_channel;
    logic [14:0] addr_offset;
    logic [1:0] rr_ptr, grant_channel;
    boolean grant_valid, can_load_address;
    boolean select_valid, stage_valid;
    logic [1:0] select_channel, stage_channel;
    u16 stage_data, stage_offset;
    boolean stage_frame_end;

    always_comb begin
        ahb.hready = ahb.hreadyout;
        ahb.hsel = addr_valid || data_valid;
        ahb.htrans = addr_valid ? 2'b10 : 2'b00; // NONSEQ / IDLE
        ahb.hsize = 3'b001;                      // 16-bit halfword
        ahb.hburst = 3'b000;                     // single transfer
        ahb.hwrite = 1'b1;
        ahb.haddr = CAM_BUFFER_BASE + {16'b0, addr_offset, 1'b0};
        ahb.hwdata = {data_data, data_data};

        fifo_consume = '{default: 0};
        grant_valid = 0;
        grant_channel = rr_ptr;
        case (rr_ptr)
            0: begin
                if (fifo_valid[0]) begin grant_channel = 0; grant_valid = 1; end
                else if (fifo_valid[1]) begin grant_channel = 1; grant_valid = 1; end
                else if (fifo_valid[2]) begin grant_channel = 2; grant_valid = 1; end
            end
            1: begin
                if (fifo_valid[1]) begin grant_channel = 1; grant_valid = 1; end
                else if (fifo_valid[2]) begin grant_channel = 2; grant_valid = 1; end
                else if (fifo_valid[0]) begin grant_channel = 0; grant_valid = 1; end
            end
            default: begin
                if (fifo_valid[2]) begin grant_channel = 2; grant_valid = 1; end
                else if (fifo_valid[0]) begin grant_channel = 0; grant_valid = 1; end
                else if (fifo_valid[1]) begin grant_channel = 1; grant_valid = 1; end
            end
        endcase

        // Never replace an unaccepted AHB address.  When HREADYOUT is high,
        // the old address advances to the data phase and its slot is free.
        can_load_address = (!addr_valid && (!data_valid || ahb.hreadyout)) ||
                           (addr_valid && ahb.hreadyout);
        // A selected FIFO word is captured into a common register one cycle
        // after arbitration.  This pipelines the 3-way data mux away from
        // the AHB address register and breaks the out_valid -> addr_data
        // timing cone.
        if (select_valid && !stage_valid)
            fifo_consume[select_channel] = 1;
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            addr_valid <= 0;
            data_valid <= 0;
            addr_data <= 0;
            data_data <= 0;
            addr_frame_end <= 0;
            data_frame_end <= 0;
            addr_channel <= 0;
            data_channel <= 0;
            addr_offset <= 0;
            rr_ptr <= 0;
            select_valid <= 0;
            select_channel <= 0;
            stage_valid <= 0;
            stage_channel <= 0;
            stage_data <= 0;
            stage_offset <= 0;
            stage_frame_end <= 0;
            channel_offset0_hi <= CHANNEL0_BASE[14:8];
            channel_offset0_lo <= CHANNEL0_BASE[7:0];
            channel_offset1_hi <= CHANNEL1_BASE[14:8];
            channel_offset1_lo <= CHANNEL1_BASE[7:0];
            channel_offset2_hi <= CHANNEL2_BASE[14:8];
            channel_offset2_lo <= CHANNEL2_BASE[7:0];
            frame_end_out <= '{default: 0};
        end else begin
            if (data_valid && ahb.hreadyout && data_frame_end) begin
                case (data_channel)
                    0: frame_end_out[0] <= ~frame_end_out[0];
                    1: frame_end_out[1] <= ~frame_end_out[1];
                    default: frame_end_out[2] <= ~frame_end_out[2];
                endcase
            end

            if (ahb.hreadyout && addr_valid) begin
                data_valid <= 1;
                data_data <= addr_data;
                data_frame_end <= addr_frame_end;
                data_channel <= addr_channel;
            end else if (data_valid && ahb.hreadyout) begin
                data_valid <= 0;
            end

            // First move a selected FIFO result into the common staging
            // register.  The FIFO consume pulse above is generated for this
            // exact edge, so the word is removed once.
            if (select_valid && !stage_valid) begin
                stage_valid <= 1;
                stage_data <= fifo_data[select_channel];
                stage_frame_end <= fifo_frame_end[select_channel];
                stage_channel <= select_channel;
                case (select_channel)
                    0: begin
                        stage_offset <= {1'b0, channel_offset0_hi, channel_offset0_lo};
                        if ((channel_offset0_hi == CHANNEL0_LAST[14:8]) && (channel_offset0_lo == CHANNEL0_LAST[7:0])) begin channel_offset0_hi <= CHANNEL0_BASE[14:8]; channel_offset0_lo <= CHANNEL0_BASE[7:0]; end
                        else if (&channel_offset0_lo) begin channel_offset0_hi <= channel_offset0_hi + 1'b1; channel_offset0_lo <= 0; end
                        else channel_offset0_lo <= channel_offset0_lo + 1'b1;
                    end
                    1: begin
                        stage_offset <= {1'b0, channel_offset1_hi, channel_offset1_lo};
                        if ((channel_offset1_hi == CHANNEL1_LAST[14:8]) && (channel_offset1_lo == CHANNEL1_LAST[7:0])) begin channel_offset1_hi <= CHANNEL1_BASE[14:8]; channel_offset1_lo <= CHANNEL1_BASE[7:0]; end
                        else if (&channel_offset1_lo) begin channel_offset1_hi <= channel_offset1_hi + 1'b1; channel_offset1_lo <= 0; end
                        else channel_offset1_lo <= channel_offset1_lo + 1'b1;
                    end
                    default: begin
                        stage_offset <= {1'b0, channel_offset2_hi, channel_offset2_lo};
                        if ((channel_offset2_hi == CHANNEL2_LAST[14:8]) && (channel_offset2_lo == CHANNEL2_LAST[7:0])) begin channel_offset2_hi <= CHANNEL2_BASE[14:8]; channel_offset2_lo <= CHANNEL2_BASE[7:0]; end
                        else if (&channel_offset2_lo) begin channel_offset2_hi <= channel_offset2_hi + 1'b1; channel_offset2_lo <= 0; end
                        else channel_offset2_lo <= channel_offset2_lo + 1'b1;
                    end
                endcase
                select_valid <= 0;
            end

            // Load the AHB address phase only from the already-registered
            // staging word.  It may remain here across arbitrary HREADYOUT
            // stalls.
            if (can_load_address && stage_valid) begin
                addr_valid <= 1;
                addr_data <= stage_data;
                addr_frame_end <= stage_frame_end;
                addr_channel <= stage_channel;
                addr_offset <= stage_offset;
                stage_valid <= 0;
            end else if (can_load_address && !stage_valid) begin
                addr_valid <= 0;
            end

            // Register the next round-robin choice.  This is intentionally a
            // separate cycle from data capture so the FIFO-valid mux only
            // drives select_channel's flip-flop D input.
            if (!select_valid && !stage_valid && grant_valid) begin
                select_valid <= 1;
                select_channel <= grant_channel;
                rr_ptr <= (grant_channel == 2) ? 0 : grant_channel + 1'b1;
            end
            /* legacy direct-load path removed
            if (can_load_address) begin
                if (grant_valid) begin
                    addr_valid <= 1;
                    addr_data <= fifo_data[grant_channel];
                    addr_frame_end <= fifo_frame_end[grant_channel];
                    addr_channel <= grant_channel;
                    case (grant_channel)
                        0: begin
                            addr_offset <= channel_offset0;
                            if (channel_offset0 == CHANNEL_HALFWORDS - 1)
                                channel_offset0 <= 0;
                            else
                                channel_offset0 <= channel_offset0 + 1'b1;
                        end
                        1: begin
                            addr_offset <= channel_offset1;
                            if (channel_offset1 == (CHANNEL_HALFWORDS * 2) - 1)
                                channel_offset1 <= CHANNEL_HALFWORDS;
                            else
                                channel_offset1 <= channel_offset1 + 1'b1;
                        end
                        default: begin
                            addr_offset <= channel_offset2;
                            if (channel_offset2 == (CHANNEL_HALFWORDS * 3) - 1)
                                channel_offset2 <= CHANNEL_HALFWORDS * 2;
                            else
                                channel_offset2 <= channel_offset2 + 1'b1;
                        end
                    endcase
                    rr_ptr <= (grant_channel == 2) ? 0 : grant_channel + 1'b1;
                end else begin
                    addr_valid <= 0;
                end
            end */
        end
    end

    // Chunk interrupts are independent from frame-end markers.  The MCU can
    // use the toggling frame_end_out bit to identify the exact final word.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            chunk_remaining0 <= CHUNK_HALFWORDS - 1;
            chunk_remaining1 <= CHUNK_HALFWORDS - 1;
            chunk_remaining2 <= CHUNK_HALFWORDS - 1;
            interrupts_out <= '{default: 0};
        end else if (data_valid && ahb.hreadyout) begin
            case (data_channel)
                0: if (chunk_remaining0 == 0) begin
                    chunk_remaining0 <= CHUNK_HALFWORDS - 1;
                    interrupts_out[0] <= ~interrupts_out[0];
                end else chunk_remaining0 <= chunk_remaining0 - 1'b1;
                1: if (chunk_remaining1 == 0) begin
                    chunk_remaining1 <= CHUNK_HALFWORDS - 1;
                    interrupts_out[1] <= ~interrupts_out[1];
                end else chunk_remaining1 <= chunk_remaining1 - 1'b1;
                default: if (chunk_remaining2 == 0) begin
                    chunk_remaining2 <= CHUNK_HALFWORDS - 1;
                    interrupts_out[2] <= ~interrupts_out[2];
                end else chunk_remaining2 <= chunk_remaining2 - 1'b1;
            endcase
        end
    end
endmodule
