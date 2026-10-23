`timescale 1ns/1ps

// The two RAM configurations used by the RTL: the quantizer ROM (x18,
// independent clocks, bidir_dual_port, port A output register) and the AHB
// FIFO (x36, simple_dual_port, both output registers). Controls are tied to
// their production values. RAM_REFERENCE adds an independent vendor-derived
// instance of each configuration for comparison.
module ram_wrapper(
    input logic clk, clk_b, nrst,
    input logic rea, reb, wea,
    input logic [8:0] addr_a, addr_b,
    input logic [3:0] mask_a,
    input logic [35:0] data_a,
    output wire [17:0] quant_a, quant_b,
    output wire [35:0] fifo_a, fifo_b,
    output wire reference_bad
);

    function automatic [9215:0] make_init();
        reg [9215:0] value;
        for (integer i = 0; i < 512; i++)
            value[i*18 +: 18] = 18'((i * 197) ^ (i << 9) ^ 'h2a155);
        return value;
    endfunction
    localparam [9215:0] CONTENTS = make_init();

    alta_ram9k #(
        .DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
        .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
        .INIT_VAL(CONTENTS), .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
        .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("no")) quant(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(1'b1), .ClkEn1(1'b1),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a), .AddressB(addr_b),
        .AddressStallA(1'b0), .AddressStallB(1'b0),
        .ReA(rea), .ReB(reb), .WeA(1'b0), .WeB(1'b0),
        .ByteEnA(2'b0), .ByteEnB(2'b0), .DataInA(18'b0), .DataInB(18'b0),
        .DataOutA(quant_a), .DataOutB(quant_b));
    alta_ram9k #(
        .DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .INIT_VAL(CONTENTS), .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")) fifo(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(1'b1), .ClkEn1(1'b1),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a[7:0]), .AddressB(addr_b[7:0]),
        .AddressStallA(1'b0), .AddressStallB(1'b0),
        .ReA(1'b0), .ReB(reb), .WeA(wea && nrst), .WeB(1'b0),
        .ByteEnA(mask_a), .ByteEnB(4'b0), .DataInA(data_a), .DataInB(36'b0),
        .DataOutA(fifo_a), .DataOutB(fifo_b));
`ifdef RAM_REFERENCE
    wire [17:0] ref_quant_a, ref_quant_b;
    wire [35:0] ref_fifo_a, ref_fifo_b;
    alta_ram9k_reference #(.DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
        .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
        .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
        .INIT_VAL(CONTENTS), .PACKEDMODE("no"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("no")) quant_reference(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(1'b1), .ClkEn1(1'b1),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a), .AddressB(addr_b),
        .AddressStallA(1'b0), .AddressStallB(1'b0),
        .ReA(rea), .ReB(reb), .WeA(1'b0), .WeB(1'b0),
        .ByteEnA(2'b0), .ByteEnB(2'b0), .DataInA(18'b0), .DataInB(18'b0),
        .DataOutA(ref_quant_a), .DataOutB(ref_quant_b));
    alta_ram9k_reference #(.DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .INIT_VAL(CONTENTS), .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")) fifo_reference(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(1'b1), .ClkEn1(1'b1),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a[7:0]), .AddressB(addr_b[7:0]),
        .AddressStallA(1'b0), .AddressStallB(1'b0),
        .ReA(1'b0), .ReB(reb), .WeA(wea && nrst), .WeB(1'b0),
        .ByteEnA(mask_a), .ByteEnB(4'b0), .DataInA(data_a), .DataInB(36'b0),
        .DataOutA(ref_fifo_a), .DataOutB(ref_fifo_b));
    assign reference_bad = quant_a !== ref_quant_a || quant_b !== ref_quant_b ||
        fifo_a !== ref_fifo_a || fifo_b !== ref_fifo_b;
`else
    assign reference_bad = 1'b0;
`endif
endmodule
