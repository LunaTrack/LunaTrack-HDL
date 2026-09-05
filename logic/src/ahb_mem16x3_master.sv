interface ahb_master_if;
    logic hsel;
    logic hready;
    logic hreadyout; // input
    logic [1:0] htrans;
    logic [2:0] hsize;
    logic [2:0] hburst;
    logic hwrite;
    logic [31:0] haddr;
    logic [31:0] hwdata;
    logic hresp; // input
    logic [31:0] hrdata; // input
endinterface

module MEM16_PREFETCHER#(
    parameter int MEM_LATENCY = 2,
    parameter int BUF_DEPTH   = 2 
)(
    input logic nRST,
    input logic CLK,

    input u16 data,
    input boolean data_valid,
    input boolean data_frame_end,
    tdp18_port_if mem,

    input boolean consume,

    output u16 fetch_data,
    output boolean fetch_valid,
    output boolean fetch_frame_end,
    output boolean overflow
);
    // The B half of each camera's line-buffer M9K is a 256-word queue.
    // Keep the count at nine bits so the full state (256 words) is
    // representable; an eight-bit counter silently wrapped when full.
    (* keep *) logic [8:0] fifo_size;
    u8 wr_ptr;
    u8 rd_ptr;

    boolean wr, rd;

    // tracks, for each of the last MEM_LATENCY cycles, whether a read was issued —
    // top bit pulses exactly MEM_LATENCY cycles after a read, i.e. when mem.dout is valid for it
    logic [MEM_LATENCY-1:0] rd_pipe;
    logic [$clog2(BUF_DEPTH+1)-1:0] inflight_cnt; // reads issued, result not yet arrived

    // tiny output buffer holding words that HAVE arrived but aren't consumed yet
    u16 buf_data [0:BUF_DEPTH-1];
    logic [$clog2(BUF_DEPTH+1)-1:0] buf_cnt;
    logic [$clog2(BUF_DEPTH)-1:0]   buf_wr_ptr, buf_rd_ptr;

    boolean buf_push, buf_pop, arrival;
    // BUF_DEPTH is two in this design. Keeping the two marker bits as scalar
    // registers avoids an unpacked-array index/mux in the critical path.
    boolean buf_frame_end0, buf_frame_end1;

    always_comb begin
        mem.wr_en = 0;
        mem.rd_en = 0;
        mem.addr = rd_ptr;   // same "must default to rd_ptr" caveat as before
        // Physical RAM is 18 bits: payload[15:0], frame_end[16], pad[17].
        mem.din = {1'b0, data_frame_end, data};

        // There is no backpressure signal to the bitpacker.  Refuse a write
        // once the physical queue is full and latch overflow for diagnostics
        // instead of corrupting the oldest unread word by wrapping wr_ptr.
        wr = data_valid && (fifo_size != 9'd256);

        // issue a new read whenever source has data AND there's room for one more
        // result (already-buffered + still in flight must stay under BUF_DEPTH)
        rd = !wr && (fifo_size != 0) && ((buf_cnt + inflight_cnt) < BUF_DEPTH);

        if (wr) begin
            mem.wr_en = 1;
            mem.addr = wr_ptr;
        end else if (rd) begin
            mem.wr_en = 0;
            mem.rd_en = 1;
            mem.addr = rd_ptr;
        end

        arrival  = rd_pipe[MEM_LATENCY-1]; // mem.dout is valid for an earlier read THIS cycle
        buf_push = arrival;
        buf_pop  = consume && fetch_valid;

        fetch_data  = buf_data[buf_rd_ptr];
        fetch_valid = (buf_cnt != 0);
        // The marker is stored with the word, so this remains correct even
        // when the next frame starts before the previous frame drains.
        fetch_frame_end = fetch_valid && (buf_rd_ptr ? buf_frame_end1 : buf_frame_end0);
    end

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            wr_ptr <= 0; rd_ptr <= 0; fifo_size <= 0;
            rd_pipe <= '0; inflight_cnt <= 0;
            buf_cnt <= 0; buf_wr_ptr <= 0; buf_rd_ptr <= 0;
            buf_frame_end0 <= 0; buf_frame_end1 <= 0;
            overflow <= 0;
        end else begin
            if (data_valid && !wr)
                overflow <= 1;
            if (wr) begin
                wr_ptr <= wr_ptr + 1;
                fifo_size <= fifo_size + 1;
            end
            if (rd) begin
                rd_ptr <= rd_ptr + 1;
                fifo_size <= fifo_size - 1;
            end

            rd_pipe <= { rd_pipe[MEM_LATENCY-2:0], rd };
            inflight_cnt <= inflight_cnt + (rd ? 1 : 0) - (arrival ? 1 : 0);

            if (buf_push) begin
                buf_data[buf_wr_ptr] <= mem.dout[15:0];
                if (buf_wr_ptr == 0)
                    buf_frame_end0 <= mem.dout[16];
                else
                    buf_frame_end1 <= mem.dout[16];
                buf_wr_ptr <= (buf_wr_ptr == BUF_DEPTH-1) ? 0 : buf_wr_ptr + 1;
            end
            if (buf_pop) begin
                buf_rd_ptr <= (buf_rd_ptr == BUF_DEPTH-1) ? 0 : buf_rd_ptr + 1;
            end
            buf_cnt <= buf_cnt + (buf_push ? 1 : 0) - (buf_pop ? 1 : 0);
        end
    end
endmodule

// Small register skid retained as a reusable primitive for isolated tests.
// The live AHB path below uses the much deeper M9K-backed MEM16_PREFETCHER;
// an average stall percentage is not a bounded-stall guarantee.
module SKID_WORD_FIFO2(
    input logic nRST,
    input logic CLK,
    input u16 data,
    input boolean data_valid,
    input boolean frame_end,
    input boolean consume,
    output u16 fetch_data,
    output boolean fetch_valid,
    output boolean fetch_frame_end,
    output logic [1:0] count,
    output boolean overflow
);
    logic [16:0] word0, word1;
    boolean push, pop, accept_push;

    always_comb begin
        push = data_valid;
        fetch_valid = (count != 0);
        fetch_data = word0[15:0];
        fetch_frame_end = fetch_valid && word0[16];
        pop = consume && fetch_valid;
        accept_push = push && ((count < 2) || pop);
    end

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            count <= 0;
            overflow <= 0;
            word0 <= 0;
            word1 <= 0;
        end else begin
            if (push && !accept_push)
                overflow <= 1;

            if (pop) begin
                if (count == 1) begin
                    word0 <= accept_push ? {frame_end, data} : 0;
                    word1 <= 0;
                end else begin
                    word0 <= word1;
                    word1 <= accept_push ? {frame_end, data} : 0;
                end
            end else if (accept_push) begin
                if (count == 0)
                    word0 <= {frame_end, data};
                else
                    word1 <= {frame_end, data};
            end

            if (accept_push && !pop)
                count <= count + 1;
            else if (pop && !accept_push)
                count <= count - 1;
        end
    end
endmodule

module AHB_MEM16x3_MASTER(
    input logic nRST,
    input logic SYSCLK,
    input u16 datas[3],
    input boolean data_valids[3],
    input boolean frame_ends[3],
    tdp18_port_if mems[3],
    ahb_master_if ahb,
    output logic interrupts_out[3],
    output logic frame_end_out[3]
);
    localparam u16 BUFFER_SIZE = 1400;
    localparam u16 BUFFER_COUNT = 15;

    boolean fetch_consumes[3];
    boolean fetch_valids[3];
    u16 fetch_datas[3];
    boolean fetch_frame_ends[3];

    // Each CAM_PIPELINE already has an 18-bit M9K.  Its B half is dedicated
    // to this queue, so restoring the prefetcher costs no additional BRAM and
    // gives bounded burst tolerance without the large LUT shift-register FIFO.
    logic [8:0] skid_counts[3];
    boolean skid_overflow[3];
    generate
        for (genvar i = 0; i < 3; i++) begin
            MEM16_PREFETCHER #(.MEM_LATENCY(3), .BUF_DEPTH(2)) prefetcher(
                .nRST(nRST), .CLK(SYSCLK), .data(datas[i]),
                .data_valid(data_valids[i]), .data_frame_end(frame_ends[i]),
                .mem(mems[i]), .consume(fetch_consumes[i]),
                .fetch_data(fetch_datas[i]), .fetch_valid(fetch_valids[i]),
                .fetch_frame_end(fetch_frame_ends[i]),
                .overflow(skid_overflow[i])
            );
            // Expose the physical queue occupancy to simulation tests without
            // adding an adder to the implemented datapath.
            assign skid_counts[i] = prefetcher.fifo_size;
        end
    endgenerate

    logic hsel;
    logic[1:0] htrans;
    u15 haddr_offset16;

    u15 offset16[3];
    u10 ctr16[3];

    localparam u16 CHANNEL_STRIDE_HW = BUFFER_SIZE * BUFFER_COUNT / 2;
    localparam u16 BUFFER_SIZE_HW = BUFFER_SIZE / 2;

    localparam u15 CH_BASE[3] = '{
        CHANNEL_STRIDE_HW * 0,
        CHANNEL_STRIDE_HW * 1,
        CHANNEL_STRIDE_HW * 2
    };

    // AHB is pipelined: the address slot and data slot are independent.
    // Keeping one registered transaction in each slot permits one accepted
    // halfword per SYSCLK when HREADYOUT stays high.
    u16 addr_data16, data_data16;
    boolean addr_frame_end, data_frame_end;
    u2 addr_channel, data_channel;
    u15 addr_offset16;
    boolean addr_valid, data_valid;
    u2 rr_ptr;
    u2 grant_ch;
    boolean grant_valid;

    always_comb begin
        ahb.hready = ahb.hreadyout;
        ahb.hsel = addr_valid || data_valid;
        ahb.htrans = addr_valid ? 2'b10 : 2'b00;
        ahb.haddr = 32'h20010000 | { 16'b0, addr_offset16, 1'b0 };
        ahb.hwdata = { data_data16, data_data16 };
        ahb.hsize = 1;
        ahb.hburst = 0;
        ahb.hwrite = 1;

        fetch_consumes = '{ default: 0 };
        // A source word is consumed exactly once, when loaded into the
        // registered AHB transaction. Select fairly among all three cameras
        // so a continuously-producing channel cannot starve a later one.
        grant_ch = rr_ptr;
        grant_valid = 0;
        case (rr_ptr)
            2'd0: begin
                if (fetch_valids[0]) begin grant_ch = 0; grant_valid = 1; end
                else if (fetch_valids[1]) begin grant_ch = 1; grant_valid = 1; end
                else if (fetch_valids[2]) begin grant_ch = 2; grant_valid = 1; end
            end
            2'd1: begin
                if (fetch_valids[1]) begin grant_ch = 1; grant_valid = 1; end
                else if (fetch_valids[2]) begin grant_ch = 2; grant_valid = 1; end
                else if (fetch_valids[0]) begin grant_ch = 0; grant_valid = 1; end
            end
            default: begin
                if (fetch_valids[2]) begin grant_ch = 2; grant_valid = 1; end
                else if (fetch_valids[0]) begin grant_ch = 0; grant_valid = 1; end
                else if (fetch_valids[1]) begin grant_ch = 1; grant_valid = 1; end
            end
        endcase
        // A new address may be loaded when the current address is absent, or
        // when the current address phase will be accepted this cycle.  If a
        // data-only transfer is stalled, its following address must remain
        // idle until HREADYOUT returns high.
        if ((!addr_valid && (!data_valid || ahb.hreadyout)) ||
            (addr_valid && ahb.hreadyout)) begin
            if (grant_valid)
                fetch_consumes[grant_ch] = 1;
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            addr_data16 <= 0;
            data_data16 <= 0;
            addr_frame_end <= 0;
            data_frame_end <= 0;
            addr_channel <= 0;
            data_channel <= 0;
            addr_offset16 <= 0;
            addr_valid <= 0;
            data_valid <= 0;
            offset16 <= CH_BASE;
            rr_ptr <= 0;
            frame_end_out <= '{ default: 0 };
        end else begin
            // Complete the current data phase, and promote the accepted
            // address phase into the next data phase in the same clock.
            if (data_valid && ahb.hreadyout) begin
                if (data_frame_end)
                    frame_end_out[data_channel] <= ~frame_end_out[data_channel];
            end
            if (ahb.hreadyout && addr_valid) begin
                data_valid <= 1;
                data_data16 <= addr_data16;
                data_frame_end <= addr_frame_end;
                data_channel <= addr_channel;
            end else if (data_valid && ahb.hreadyout) begin
                data_valid <= 0;
            end

            // Load or hold the address slot.  The same condition drives the
            // FIFO consume pulse above, so a source word is removed exactly
            // once when it enters this registered slot.
            if ((!addr_valid && (!data_valid || ahb.hreadyout)) ||
                (addr_valid && ahb.hreadyout)) begin
                if (grant_valid) begin
                    addr_valid <= 1;
                    addr_data16 <= fetch_datas[grant_ch];
                    addr_frame_end <= fetch_frame_ends[grant_ch];
                    addr_channel <= grant_ch;
                    addr_offset16 <= offset16[grant_ch];
                    if (grant_ch == 0)
                        incr_offset_opt_n0();
                    else if (grant_ch == 1)
                        incr_offset_opt_n1();
                    else
                        incr_offset_opt_n2();
                    rr_ptr <= (grant_ch == 2) ? 0 : grant_ch + 1;
                end else begin
                    addr_valid <= 0;
                end
            end
        end
    end

    task automatic incr_offset_opt_n0();
        if (offset16[0] == CH_BASE[0] + CHANNEL_STRIDE_HW - 1)
            offset16[0] <= CH_BASE[0];
        else
            offset16[0] <= offset16[0] + 1;
    endtask

    task automatic incr_offset_opt_n1();
        if (offset16[1] == CH_BASE[1] + CHANNEL_STRIDE_HW - 1)
            offset16[1] <= CH_BASE[1];
        else
            offset16[1] <= offset16[1] + 1;
    endtask

    task automatic incr_offset_opt_n2();
        if (offset16[2] == CH_BASE[2] + CHANNEL_STRIDE_HW - 1)
            offset16[2] <= CH_BASE[2];
        else
            offset16[2] <= offset16[2] + 1;
    endtask

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            ctr16 <= '{ default: BUFFER_SIZE_HW - 1 };
            interrupts_out <= '{ default: 0 };
        end else begin
            if (data_valid && ahb.hreadyout && (data_channel == 0)) begin
                if (ctr16[0] == 0) begin
                    ctr16[0] <= BUFFER_SIZE_HW - 1;
                    interrupts_out[0] <= ~interrupts_out[0];
                end else begin
                    ctr16[0] <= ctr16[0] - 1;
                end
            end

            if (data_valid && ahb.hreadyout && (data_channel == 1)) begin
                if (ctr16[1] == 0) begin
                    ctr16[1] <= BUFFER_SIZE_HW - 1;
                    interrupts_out[1] <= ~interrupts_out[1];
                end else begin
                    ctr16[1] <= ctr16[1] - 1;
                end
            end
            
            if (data_valid && ahb.hreadyout && (data_channel == 2)) begin
                if (ctr16[2] == 0) begin
                    ctr16[2] <= BUFFER_SIZE_HW - 1;
                    interrupts_out[2] <= ~interrupts_out[2];
                end else begin
                    ctr16[2] <= ctr16[2] - 1;
                end
            end
        end
    end
endmodule
