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

module AHB_PIPELINE(
    input logic nrst,
    input logic clk,
    input packed32_t data32,
    ahb_master_if ahb,
    output logic[2:0] interrupts_out,
    output logic overflow_out
);
    // word = 32bit
    localparam int CHUNK_BYTES = 1400;                                   // 11 bits
    localparam int CHUNK_COUNT = 15;                                     // 4 bits
    localparam int WORDS_PER_CHUNK = CHUNK_BYTES / 4;                    // 9 bits
    localparam int WORDS_PER_CHANNEL = WORDS_PER_CHUNK * CHUNK_COUNT;    // 13 bits
    localparam int CHANNEL_OFFSET32_0 = 0;                               // 14 bits
    localparam int CHANNEL_OFFSET32_1 = WORDS_PER_CHANNEL;
    localparam int CHANNEL_OFFSET32_2 = WORDS_PER_CHANNEL * 2;
    localparam int CHANNEL_OFFSET32_3 = WORDS_PER_CHANNEL * 3; // this is just for calculation

    typedef struct packed {
        u2 sel;
        u32 d;
    } entry_t;

    u8 rptr, wptr;
    localparam int FIFO_DEPTH = 1 << $bits(rptr);
    boolean wreq, rreq;
    entry_t fifo_in, fifo_out;

    always_comb begin
        wreq = data32.valid;
        
        fifo_in.d = data32.d;
        fifo_in.sel = data32.sel;
    end

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            wptr <= 0;

            overflow_out <= 0;
        end else begin
            if (wreq) begin
                wptr <= wptr + 8'd1; // wraps at 256. works as defined as u8.

                if (wptr + 8'd1 == rptr) begin
                    overflow_out <= 1;
                end
            end
        end

    wire [35:0] fifo_ram_out;
    assign fifo_out = entry_t'(fifo_ram_out);

    // One physical 256x36 M9K. Both physical halves use their output FFs,
    // so camera decoding starts from a registered word rather than raw RAM.
    alta_ram9k #(
        .DATA_WIDTH_A(36), .ADDR_WIDTH_A($bits(wptr)), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B($bits(rptr)), .BYTE_WIDTH_B(4),
        .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")
    ) fifo (
        .Clk0(clk), .ClkEn0(1'b1), .AsyncReset0(1'b0),
        .AddressA(wptr), .AddressStallA(1'b0),
        .ReA(1'b0), .WeA(wreq), .ByteEnA(4'b1111),
        .DataInA(36'(fifo_in)), .DataOutA(),
        .Clk1(clk), .ClkEn1(1'b1), .AsyncReset1(1'b0),
        .AddressB(rptr), .AddressStallB(1'b0),
        .ReB(rreq), .WeB(1'b0), .ByteEnB(4'b0000),
        .DataInB(36'b0), .DataOutB(fifo_ram_out)
    );

    boolean fifo_out_valid;
    logic [1:0] read_pending;
    
    // IMPORTANT: this must be 1-clock long signal
    boolean fifo_consumed;

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            rreq <= 0;
            rptr <= 0;
            fifo_out_valid <= 0;
            read_pending <= 0;
        end else begin
            read_pending <= {read_pending[0], rreq};
            rreq <= !rreq && !(|read_pending) && (rptr != wptr) &&
                    (!fifo_out_valid || fifo_consumed);

            if (fifo_consumed)
                fifo_out_valid <= 0;

            // Keep the ring slot owned through the RAM read edge. Its output
            // FF delivers the word one edge later; reset discards pending reads.
            if (read_pending[0])
                rptr <= rptr + 8'd1;
            if (read_pending[1])
                fifo_out_valid <= 1;
        end

    // bit 0: data phase flag. bit is dont-care when AHB_IDLE 
    // bit 1: idle flag (0=idle)
    typedef enum logic[1:0] {
        // AHB_IDLE: use 01. 00 doesnt really matter though.
        // htrans uses this bit to make htrans. 0 -> NONSEQ
        // still gated by hsel so fine but for safety.
        AHB_IDLE = 2'b01,
        AHB_ADDR = 2'b10,
        AHB_DATA = 2'b11
    } ahbstate_t;

    ahbstate_t ahbstate;

    logic [8:0] chunk_int_ctr[3];
    u14 hoffset32[3];
    u14 hoffset32_en;
    u32 hdata_en;

    always_comb begin
        ahb.hready = ahb.hreadyout;
        ahb.hsel = ahbstate[1]; // bit 1 is idle flag
        ahb.htrans = !ahbstate[0] ? 2'b10 : 2'b00; // bit 0 is data phase flag, NONSEQ=2'b10
        ahb.hburst = 3'b000; // no burst impl here
        ahb.hwrite = 1'b1;
        ahb.hsize = 3'b010; // 32 bit
        ahb.haddr = {16'h2001, hoffset32_en, 2'b00};
        ahb.hwdata = hdata_en;
    end

    boolean ahb_int_needed[3];

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            ahbstate <= AHB_IDLE;

            ahb_int_needed <= '{ default: 0 };
            chunk_int_ctr <= '{ default: 9'(WORDS_PER_CHUNK - 1) }; // counts down

            // somehow not using explict cast breaks sv2v
            hoffset32 <= '{ 
                u14'(CHANNEL_OFFSET32_0), 
                u14'(CHANNEL_OFFSET32_1), 
                u14'(CHANNEL_OFFSET32_2)
            };

            fifo_consumed <= 0;

            // no need to reset others. anyways ahb is gated by hsel and hready (at receiver side)
        end else begin
            fifo_consumed <= 0;

            // We can optimize further by sending next addr in data. and doing some prefetch and so on
            // But not needed. simulation model shows 10 clocks delay after htrans=NONSEQ. slave will not ready even if we are ready.
            // with the SDK model's 10-cycle slave latency a write takes ~13 SYSCLK,
            // about 390 Mbps at 160 MHz. Worst-case escape-coded input (~672 Mbps) can
            // overflow the FIFO; this is intended and reported by sticky overflow_out.
            unique case (ahbstate)
                AHB_IDLE: begin
                    ahb_int_needed <= '{ default: 0 };

                    if (fifo_out_valid) begin
                        ahbstate <= AHB_ADDR;

                        hdata_en <= fifo_out.d;

                        // this is bulky. but it decreased 60 LUT4. 
                        unique case (fifo_out.sel)
                            2'd0: begin
                                hoffset32_en <= hoffset32[0];
                                if (hoffset32[0] == CHANNEL_OFFSET32_1 - 1)
                                    hoffset32[0] <= CHANNEL_OFFSET32_0;
                                else
                                    hoffset32[0] <= hoffset32[0] + 1;

                                if (chunk_int_ctr[0] == 0) begin
                                    chunk_int_ctr[0] <= 9'(WORDS_PER_CHUNK - 1);
                                    ahb_int_needed[0] <= 1;
                                end else begin
                                    chunk_int_ctr[0] <= chunk_int_ctr[0] - 1;
                                end
                            end

                            2'd1: begin
                                hoffset32_en <= hoffset32[1];
                                if (hoffset32[1] == CHANNEL_OFFSET32_2 - 1)
                                    hoffset32[1] <= CHANNEL_OFFSET32_1;
                                else
                                    hoffset32[1] <= hoffset32[1] + 1;

                                if (chunk_int_ctr[1] == 0) begin
                                    chunk_int_ctr[1] <= 9'(WORDS_PER_CHUNK - 1);
                                    ahb_int_needed[1] <= 1;
                                end else begin
                                    chunk_int_ctr[1] <= chunk_int_ctr[1] - 1;
                                end
                            end

                            2'd2: begin
                                hoffset32_en <= hoffset32[2];
                                if (hoffset32[2] == CHANNEL_OFFSET32_3 - 1)
                                    hoffset32[2] <= CHANNEL_OFFSET32_2;
                                else
                                    hoffset32[2] <= hoffset32[2] + 1;

                                if (chunk_int_ctr[2] == 0) begin
                                    chunk_int_ctr[2] <= 9'(WORDS_PER_CHUNK - 1);
                                    ahb_int_needed[2] <= 1;
                                end else begin
                                    chunk_int_ctr[2] <= chunk_int_ctr[2] - 1;
                                end
                            end
                        endcase

                        fifo_consumed <= 1;
                    end
                end

                AHB_ADDR: begin
                    if (ahb.hready) ahbstate <= AHB_DATA;
                end 

                AHB_DATA: begin
                    if (ahb.hready) ahbstate <= AHB_IDLE;
                end
            endcase
        end

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            interrupts_out <= '{ default: 0 };
        end else begin
            // Only sample when AHB_IDLE.
            // This is to synchronize with the actual ahb write.
            // simulation model confirms sram write is done after 1ns in AHB_DATA cycle.
            // after AHB_DATA cycle is passed, it is again AHB_IDLE. AHB_IDLE does NBA to those signals
            // so it should be fine to read it here. it will give old values. and we are not safe to assert interrupt
            // because it is confirmed that sram has written the data we sent
            if (!ahbstate[1]) begin
                if (ahb_int_needed[0]) begin
                    interrupts_out[0] <= ~interrupts_out[0];
                end
                
                if (ahb_int_needed[1]) begin
                    interrupts_out[1] <= ~interrupts_out[1];
                end
                
                if (ahb_int_needed[2]) begin
                    interrupts_out[2] <= ~interrupts_out[2];
                end
            end
        end
endmodule
