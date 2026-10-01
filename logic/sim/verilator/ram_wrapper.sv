`timescale 1ns/1ps

// All actual parameter sets, with nonzero INIT and independent clocks.
// RAM_REFERENCE adds an independent vendor-derived instance of each set.
// RAM_SDK_REFERENCE additionally restricts ROM stimuli to the active contract;
// compile with an original SDK alta_ram9k renamed to alta_ram9k_reference.
module ram_wrapper(
    input logic clk, clk_b, nrst,
    input logic ena, enb, reset_a, reset_b,
    input logic rea, reb, wea, web, stall_a, stall_b,
    input logic [8:0] addr_a, addr_b,
    input logic [3:0] mask_a, mask_b,
    input logic [35:0] data_a, data_b,
    output wire [17:0] quant_a, quant_b, packed_a, packed_b,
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
    wire [17:0] narrow_a[0:1], narrow_b[0:1];
    assign quant_a = narrow_a[0];
    assign quant_b = narrow_b[0];
    assign packed_a = narrow_a[1];
    assign packed_b = narrow_b[1];
`ifdef RAM_SDK_REFERENCE
    // The SDK check exercises active ROM contracts: writes/reset/stalls are
    // tied off and quantizer port B is unused. Broader controls are compared
    // separately against the existing vendor-derived compatibility model.
    wire narrow_write_a = 0, narrow_write_b = 0;
    wire narrow_read_b = 0;
`else
    wire narrow_write_a = wea, narrow_write_b = web;
    wire narrow_read_b = reb;
`endif
    for (genvar k = 0; k < 2; k++) begin : narrow
        alta_ram9k #(.SIM_CONTROL_TEST(1'b1),
            .DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
            .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
            .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
            .INIT_VAL(CONTENTS), .PACKEDMODE(k == 1 ? "yes" : "no"),
            .PORTA_OUTREG("yes"), .PORTB_OUTREG(k == 1 ? "yes" : "no")) dut(
            .Clk0(clk), .Clk1(clk_b), .ClkEn0(ena), .ClkEn1(enb),
            .AsyncReset0(reset_a), .AsyncReset1(reset_b),
            .AddressA(addr_a), .AddressB(addr_b),
            .AddressStallA(stall_a), .AddressStallB(stall_b),
            .ReA(rea), .ReB(k == 0 ? narrow_read_b : reb),
            .WeA(narrow_write_a), .WeB(narrow_write_b),
            .ByteEnA(mask_a[1:0]), .ByteEnB(mask_b[1:0]),
            .DataInA(data_a[17:0]), .DataInB(data_b[17:0]),
            .DataOutA(narrow_a[k]), .DataOutB(narrow_b[k]));
    end
    alta_ram9k #(.SIM_CONTROL_TEST(1'b1),
        .DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .INIT_VAL(CONTENTS), .CLKMODE("read_write"),
        .OPERATION_MODE("simple_dual_port"), .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")) fifo(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(ena), .ClkEn1(enb),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a[7:0]), .AddressB(addr_b[7:0]),
        .AddressStallA(stall_a), .AddressStallB(stall_b),
        .ReA(1'b0), .ReB(reb), .WeA(wea && nrst), .WeB(1'b0),
        .ByteEnA(mask_a), .ByteEnB(4'b0), .DataInA(data_a), .DataInB(36'b0),
        .DataOutA(fifo_a), .DataOutB(fifo_b));
`ifdef RAM_REFERENCE
    wire [17:0] ref_a[0:1], ref_b[0:1];
    wire [35:0] ref_fifo_a, ref_fifo_b;
    for (genvar k = 0; k < 2; k++) begin : reference
        alta_ram9k_reference #(.DATA_WIDTH_A(18), .ADDR_WIDTH_A(9), .BYTE_WIDTH_A(2),
            .DATA_WIDTH_B(18), .ADDR_WIDTH_B(9), .BYTE_WIDTH_B(2),
            .CLKMODE("independent"), .OPERATION_MODE("bidir_dual_port"),
            .INIT_VAL(CONTENTS), .PACKEDMODE(k == 1 ? "yes" : "no"),
            .PORTA_OUTREG("yes"), .PORTB_OUTREG(k == 1 ? "yes" : "no")) dut(
            .Clk0(clk), .Clk1(clk_b), .ClkEn0(ena), .ClkEn1(enb),
            .AsyncReset0(reset_a), .AsyncReset1(reset_b),
            .AddressA(addr_a), .AddressB(addr_b),
            .AddressStallA(stall_a), .AddressStallB(stall_b),
            .ReA(rea), .ReB(k == 0 ? narrow_read_b : reb),
            .WeA(narrow_write_a), .WeB(narrow_write_b),
            .ByteEnA(mask_a[1:0]), .ByteEnB(mask_b[1:0]),
            .DataInA(data_a[17:0]), .DataInB(data_b[17:0]),
            .DataOutA(ref_a[k]), .DataOutB(ref_b[k]));
    end
    alta_ram9k_reference #(.DATA_WIDTH_A(36), .ADDR_WIDTH_A(8), .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36), .ADDR_WIDTH_B(8), .BYTE_WIDTH_B(4),
        .INIT_VAL(CONTENTS), .CLKMODE("read_write"), .OPERATION_MODE("simple_dual_port"),
        .PORTA_OUTREG("yes"), .PORTB_OUTREG("yes")) fifo_reference(
        .Clk0(clk), .Clk1(clk_b), .ClkEn0(ena), .ClkEn1(enb),
        .AsyncReset0(1'b0), .AsyncReset1(1'b0),
        .AddressA(addr_a[7:0]), .AddressB(addr_b[7:0]),
        .AddressStallA(stall_a), .AddressStallB(stall_b),
        .ReA(1'b0), .ReB(reb), .WeA(wea && nrst), .WeB(1'b0),
        .ByteEnA(mask_a), .ByteEnB(4'b0), .DataInA(data_a), .DataInB(36'b0),
        .DataOutA(ref_fifo_a), .DataOutB(ref_fifo_b));
    assign reference_bad = quant_a !== ref_a[0] || quant_b !== ref_b[0] ||
        packed_a !== ref_a[1] || packed_b !== ref_b[1] ||
        fifo_a !== ref_fifo_a || fifo_b !== ref_fifo_b;
`else
    assign reference_bad = 1'b0;
`endif
endmodule
