// Phase-related BUSCLK -> SYSCLK level CDC.
//
// board.ve creates BUSCLK as PLLCLK3 = SYSCLK/2 from the same PLL. A
// bitpacker valid pulse therefore remains asserted for one complete BUSCLK
// period (two SYSCLK periods). The SYS side synchronizes that level, detects
// its rising edge, and holds the resulting word until the AHB staging queue
// accepts it. The data/marker are already registered by the BUSCLK packer and
// are sampled only after two SYSCLK synchronizer stages have elapsed.
//
// This module deliberately relies on the generated, phase-related PLL clocks;
// it must not be reused with an unrelated clock pair. A toggle/ack FIFO would
// be required for arbitrary asynchronous clocks.
module BUS_TO_SYS_WORD_CDC(
    input logic nRST,
    input logic BUSCLK,
    input logic SYSCLK,

    input u16 bus_data,
    input boolean bus_frame_end,
    input boolean bus_valid,

    output u16 sys_data,
    output boolean sys_frame_end,
    output boolean sys_valid,
    input boolean sys_ready
);
    // Frame markers need a holding register because they are sparse and would
    // otherwise disappear before the SYS edge that detects valid. The packed
    // data itself is held in bitpacker's emit_data register until the next
    // packed word. At PCLK=14 MHz, DPCM service is at least seven BUSCLK
    // cycles, so the data is stable for the valid synchronizer interval.
    boolean bus_hold_frame_end;
    always_ff @(posedge BUSCLK or negedge nRST) begin
        if (!nRST) begin
            bus_hold_frame_end <= 0;
        end else if (bus_valid) begin
            bus_hold_frame_end <= bus_frame_end;
        end
    end

    assign sys_data = bus_data;
    assign sys_frame_end = bus_hold_frame_end;
    assign sys_valid = pending;

    (* async_reg = 1, keep = 1 *) logic valid_ff1;
    (* async_reg = 1, keep = 1 *) logic valid_ff2;
    logic valid_prev;
    boolean pending;
    boolean new_word;

    always_comb begin
        new_word = valid_ff2 && !valid_prev;
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            valid_ff1 <= 0;
            valid_ff2 <= 0;
            valid_prev <= 0;
            pending <= 0;
        end else begin
            valid_ff1 <= bus_valid;
            valid_ff2 <= valid_ff1;
            valid_prev <= valid_ff2;

            if (pending) begin
                if (sys_ready)
                    pending <= new_word;
            end else if (new_word) begin
                pending <= 1;
            end
        end
    end
endmodule
