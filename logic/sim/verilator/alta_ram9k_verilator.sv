`timescale 1ns/1ps

// Simulation-only model of the two configurations instantiated by the RTL:
// the quantizer ROM (x18 narrow, bidir_dual_port, port A output register) and
// the AHB FIFO (x36, simple_dual_port, both output registers). Deliberately
// excludes vendor timing checks, X collision injection and unused modes. Use
// alta_ram9k_icarus.sv for four-state and vendor-derived comparisons.
// Unsupported configurations and controls terminate with $fatal.
// See RAM_CONTRACT.md for edge and address semantics.
module alta_ram9k #(
    parameter integer DATA_WIDTH_A = 18, ADDR_WIDTH_A = 9, BYTE_WIDTH_A = 2,
    parameter integer DATA_WIDTH_B = 18, ADDR_WIDTH_B = 9, BYTE_WIDTH_B = 2,
    parameter [9215:0] INIT_VAL = 9216'b0,
    parameter string CLKMODE = "independent", OPERATION_MODE = "bidir_dual_port",
    parameter string PACKEDMODE = "no",
    parameter string PORTA_CLKIN_EN = "yes", PORTA_CLKOUT_EN = "yes",
    parameter string PORTB_CLKIN_EN = "yes", PORTB_CLKOUT_EN = "yes",
    parameter string PORTA_RSTIN_EN = "yes", PORTA_RSTOUT_EN = "yes",
    parameter string PORTB_RSTIN_EN = "yes", PORTB_RSTOUT_EN = "yes",
    parameter string PORTA_WRITEMODE = "normal", PORTB_WRITEMODE = "normal",
    parameter string PORTA_OUTREG = "yes", PORTB_OUTREG = "no",
    parameter string INIT_PORT = "a"
) (
    input logic [DATA_WIDTH_A-1:0] DataInA,
    input logic [DATA_WIDTH_B-1:0] DataInB,
    output wire [DATA_WIDTH_A-1:0] DataOutA,
    output wire [DATA_WIDTH_B-1:0] DataOutB,
    input logic [ADDR_WIDTH_A-1:0] AddressA,
    input logic [ADDR_WIDTH_B-1:0] AddressB,
    input logic [BYTE_WIDTH_A-1:0] ByteEnA,
    input logic [BYTE_WIDTH_B-1:0] ByteEnB,
    input logic Clk0, ClkEn0, AsyncReset0,
    input logic Clk1, ClkEn1, AsyncReset1,
    input logic AddressStallA, WeA, ReA,
    input logic AddressStallB, WeB, ReB
);
    localparam bit WIDE = DATA_WIDTH_A == 36 && DATA_WIDTH_B == 36;
    localparam bit NARROW = DATA_WIDTH_A == 18 && DATA_WIDTH_B == 18 &&
        ADDR_WIDTH_A == 9 && ADDR_WIDTH_B == 9 &&
        BYTE_WIDTH_A == 2 && BYTE_WIDTH_B == 2 &&
        CLKMODE == "independent" && OPERATION_MODE == "bidir_dual_port" &&
        PACKEDMODE == "no" && PORTA_OUTREG == "yes" && PORTB_OUTREG == "no";
    initial begin
        if (!(NARROW || (WIDE && ADDR_WIDTH_A == 8 && ADDR_WIDTH_B == 8 &&
            BYTE_WIDTH_A == 4 && BYTE_WIDTH_B == 4 && CLKMODE == "read_write" &&
            OPERATION_MODE == "simple_dual_port" && PACKEDMODE == "no" &&
            PORTA_OUTREG == "yes" && PORTB_OUTREG == "yes")) ||
            INIT_PORT != "a" || PORTA_WRITEMODE != "normal" || PORTB_WRITEMODE != "normal" ||
            PORTA_CLKIN_EN != "yes" || PORTB_CLKIN_EN != "yes" ||
            PORTA_CLKOUT_EN != "yes" || PORTB_CLKOUT_EN != "yes" ||
            PORTA_RSTIN_EN != "yes" || PORTB_RSTIN_EN != "yes" ||
            PORTA_RSTOUT_EN != "yes" || PORTB_RSTOUT_EN != "yes")
            $fatal(1, "alta_ram9k_verilator: unsupported configuration");
    end

    // $fatal remains active without --assert. These checks run when a control
    // changes, including between clocks, so an unsupported input cannot
    // silently change behavior.
    always @* begin : production_controls
        if (!ClkEn0 || !ClkEn1)
            $fatal(1, "alta_ram9k_verilator: clock enables must be tied high");
        if (AddressStallA || AddressStallB)
            $fatal(1, "alta_ram9k_verilator: address stall is unsupported");
        if (AsyncReset0 || AsyncReset1)
            $fatal(1, "alta_ram9k_verilator: primitive reset is unsupported");
        if (!WIDE && (WeA || WeB))
            $fatal(1, "alta_ram9k_verilator: quantizer ROM is read-only");
    end
    if (WIDE) begin : fifo_controls
        always @* if (WeB || ReA)
            $fatal(1, "alta_ram9k_verilator: x36 supports only port A writes and port B reads");
    end

    if (WIDE) begin : wide_sdp
        logic [35:0] mem[0:255];
        logic [7:0] read_address_q = 0;
        logic pending = 0;
        logic [35:0] read_data = 0, out_data = 0;
        initial for (integer i = 0; i < 256; i++) mem[i] = INIT_VAL[i*36 +: 36];
        // x36 has four 9-bit lanes, not four 8-bit bytes. Physical INIT
        // words 2*i and 2*i+1 form the low and high halves respectively.
        always @(posedge Clk0) if (WeA)
            for (integer lane = 0; lane < 4; lane++)
                if (ByteEnA[lane]) mem[AddressA][lane*9 +: 9] <= DataInA[lane*9 +: 9];
        always @(posedge Clk1) begin
            read_address_q <= AddressB;
            if (pending) read_data <= mem[ReB ? AddressB : read_address_q];
            out_data <= read_data;
            pending <= ReB;
        end
        // The reference x36 primitive aliases both outputs and does not use
        // AsyncReset*. The active FIFO ties those inputs low; system reset
        // clears FIFO ownership rather than its stored payload.
        assign DataOutA = out_data;
        assign DataOutB = out_data;
    end else begin : narrow_ports
        // Quantizer ROM: independent clocks, port A output register, port B
        // direct read. Writes and control inputs are rejected above.
        logic [17:0] mem[0:511];
        logic [8:0] request_a = 0, request_b = 0;
        logic pending_a = 0, pending_b = 0;
        logic [17:0] read_a = 0, read_b = 0, out_a = 0;
        initial for (integer i = 0; i < 512; i++) mem[i] = INIT_VAL[i*18 +: 18];
        // Request -> read -> output register on port A; port B is request ->
        // read. A continuous read uses this edge's address; a one-shot uses
        // the address saved by the request edge.
        always @(posedge Clk0) begin
            if (ReA) request_a <= AddressA;
            if (pending_a) read_a <= mem[ReA ? AddressA : request_a];
            out_a <= read_a;
            pending_a <= ReA;
        end
        always @(posedge Clk1) begin
            if (ReB) request_b <= AddressB;
            if (pending_b) read_b <= mem[ReB ? AddressB : request_b];
            pending_b <= ReB;
        end
        assign DataOutA = out_a;
        assign DataOutB = read_b;
    end
endmodule
