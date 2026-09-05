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
    output boolean fetch_frame_end
);
    (* keep *) u8 fifo_size;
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
        mem.addr = rd_ptr;   // same "must default to rd_ptr" caveat as before
        // Physical RAM is 18 bits: payload[15:0], frame_end[16], pad[17].
        mem.din = {1'b0, data_frame_end, data};

        wr = data_valid;

        // issue a new read whenever source has data AND there's room for one more
        // result (already-buffered + still in flight must stay under BUF_DEPTH)
        rd = !wr && (fifo_size != 0) && ((buf_cnt + inflight_cnt) < BUF_DEPTH);

        if (wr) begin
            mem.wr_en = 1;
            mem.addr = wr_ptr;
        end else if (rd) begin
            mem.wr_en = 0;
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
        end else begin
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

    generate
        for (genvar i = 0; i < 3; i++) begin
            MEM16_PREFETCHER prefetcher(
                .nRST(nRST),
                .CLK(SYSCLK),
                .data(datas[i]),
                .data_valid(data_valids[i]),
                .data_frame_end(frame_ends[i]),
                .mem(mems[i]),
                .consume(fetch_consumes[i]),
                .fetch_data(fetch_datas[i]),
                .fetch_valid(fetch_valids[i]),
                .fetch_frame_end(fetch_frame_ends[i])
            );
        end
    endgenerate

    logic hsel;
    logic[1:0] htrans;
    u15 haddr_offset16;

    u15 offset16[3];
    u10 ctr16[3];
    boolean sent_ch[3];

    localparam u16 CHANNEL_STRIDE_HW = BUFFER_SIZE * BUFFER_COUNT / 2;
    localparam u16 BUFFER_SIZE_HW = BUFFER_SIZE / 2;

    localparam u15 CH_BASE[3] = '{
        CHANNEL_STRIDE_HW * 0,
        CHANNEL_STRIDE_HW * 1,
        CHANNEL_STRIDE_HW * 2
    };

    u16 hwdata16;
    boolean data_frame_end;
    u2 tx_channel;
    u2 rr_ptr;
    u2 grant_ch;
    boolean grant_valid;
    typedef enum logic[1:0] { BUS_IDLE, BUS_ADDR, BUS_DATA } bus_state_t;
    bus_state_t bus_state;

    always_comb begin
        ahb.hready = ahb.hreadyout;
        ahb.hsel = hsel;
        ahb.htrans = htrans;
        ahb.haddr = 32'h20010000 | { 16'b0, haddr_offset16, 1'b0 };
        ahb.hwdata = { hwdata16, hwdata16 };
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
        if (bus_state == BUS_IDLE) begin
            if (grant_valid)
                fetch_consumes[grant_ch] = 1;
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            hwdata16 <= 0;
            hsel <= 0;
            htrans <= 2'b00;
            haddr_offset16 <= 0;
            offset16 <= CH_BASE;
            sent_ch <= '{ default: 0 };
            data_frame_end <= 0;
            tx_channel <= 0;
            rr_ptr <= 0;
            bus_state <= BUS_IDLE;
            frame_end_out <= '{ default: 0 };
        end else begin
            sent_ch <= '{ default: 0 };
            case (bus_state)
                BUS_IDLE: begin
                    hsel <= 0;
                    htrans <= 2'b00;
                    if (grant_valid) begin
                        hwdata16 <= fetch_datas[grant_ch];
                        data_frame_end <= fetch_frame_ends[grant_ch];
                        tx_channel <= grant_ch;
                        haddr_offset16 <= offset16[grant_ch];
                        if (grant_ch == 0)
                            incr_offset_opt_n0();
                        else if (grant_ch == 1)
                            incr_offset_opt_n1();
                        else
                            incr_offset_opt_n2();
                        // Start the next arbitration search after the
                        // channel just granted.
                        rr_ptr <= (grant_ch == 2) ? 0 : grant_ch + 1;
                        hsel <= 1;
                        htrans <= 2'b10;
                        bus_state <= BUS_ADDR;
                    end
                end

                BUS_ADDR: begin
                    // Hold HSEL/HTRANS/HADDR until the bridge accepts the
                    // address phase. The write data is already held stable.
                    if (ahb.hreadyout) begin
                        htrans <= 2'b00;
                        bus_state <= BUS_DATA;
                    end
                end

                BUS_DATA: begin
                    // HREADYOUT may stall the write data phase. Completion
                    // is the only point at which interrupts/frame toggles
                    // and the next transaction are permitted.
                    if (ahb.hreadyout) begin
                        hsel <= 0;
                        sent_ch[tx_channel] <= 1;
                        if (data_frame_end)
                            frame_end_out[tx_channel] <= ~frame_end_out[tx_channel];
                        bus_state <= BUS_IDLE;
                    end
                end

                default: bus_state <= BUS_IDLE;
            endcase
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
            if (sent_ch[0]) begin
                if (ctr16[0] == 0) begin
                    ctr16[0] <= BUFFER_SIZE_HW - 1;
                    interrupts_out[0] <= ~interrupts_out[0];
                end else begin
                    ctr16[0] <= ctr16[0] - 1;
                end
            end

            if (sent_ch[1]) begin
                if (ctr16[1] == 0) begin
                    ctr16[1] <= BUFFER_SIZE_HW - 1;
                    interrupts_out[1] <= ~interrupts_out[1];
                end else begin
                    ctr16[1] <= ctr16[1] - 1;
                end
            end
            
            if (sent_ch[2]) begin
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
