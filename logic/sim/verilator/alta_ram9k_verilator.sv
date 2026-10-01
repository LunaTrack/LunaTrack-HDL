`timescale 1ns/1ps

// Simulation-only model of the three configurations instantiated by the RTL.
// Deliberately excludes vendor timing checks, X collision injection and unused
// modes. Use alta_ram9k_icarus.sv for four-state/vendor-derived comparisons.
// SIM_CONTROL_TEST explicitly opts into the compatibility model's extra
// controls for reference stress. Production instances enforce the active
// contract instead. See RAM_CONTRACT.md for edge/address/reset semantics.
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
    parameter string INIT_PORT = "a",
    parameter bit SIM_CONTROL_TEST = 1'b0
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
        PORTA_OUTREG == "yes" &&
        ((PACKEDMODE == "no" && PORTB_OUTREG == "no") ||
         (PACKEDMODE == "yes" && PORTB_OUTREG == "yes"));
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
    // changes, including between clocks, so an unsupported tied-off input
    // cannot silently change behavior or disappear behind a clock enable.
    if (!SIM_CONTROL_TEST) begin : active_controls
        always @* begin
            if (!ClkEn0 || !ClkEn1)
                $fatal(1, "alta_ram9k_verilator: disabled clock enable requires SIM_CONTROL_TEST");
            if (AddressStallA || AddressStallB)
                $fatal(1, "alta_ram9k_verilator: address stall requires SIM_CONTROL_TEST");
            if (AsyncReset0 || AsyncReset1)
                $fatal(1, "alta_ram9k_verilator: primitive reset requires SIM_CONTROL_TEST");
            if (!WIDE && (WeA || WeB))
                $fatal(1, "alta_ram9k_verilator: ROM write requires SIM_CONTROL_TEST");
        end
    end
    if (WIDE) begin : fifo_controls
        always @* if (WeB || ReA)
            $fatal(1, "alta_ram9k_verilator: x36 supports only port A writes and port B reads");
    end

    if (WIDE) begin : wide_sdp
        logic [35:0] mem[0:255];
        logic [7:0] write_address_q = 0, read_address_q = 0;
        logic pending = 0;
        logic [35:0] read_data = 0, out_data = 0;
        wire [7:0] wa = AddressStallA ? write_address_q : AddressA;
        wire [7:0] ra = AddressStallB ? read_address_q : AddressB;
        initial for (integer i = 0; i < 256; i++) mem[i] = INIT_VAL[i*36 +: 36];
        // x36 has four 9-bit lanes, not four 8-bit bytes. Physical INIT
        // words 2*i and 2*i+1 form the low and high halves respectively.
        always @(posedge Clk0) if (ClkEn0) begin
            if (!AddressStallA) write_address_q <= AddressA;
            if (WeA) for (integer lane = 0; lane < 4; lane++)
                if (ByteEnA[lane]) mem[wa][lane*9 +: 9] <= DataInA[lane*9 +: 9];
        end
        always @(posedge Clk1) if (ClkEn1) begin
            if (!AddressStallB) read_address_q <= AddressB;
            if (pending) read_data <= mem[ReB ? ra : read_address_q];
            out_data <= read_data;
            pending <= ReB;
        end
        // The reference x36 primitive aliases both outputs and does not use
        // AsyncReset*. The active FIFO ties those inputs low; system reset
        // clears FIFO ownership rather than its stored payload.
        assign DataOutA = out_data;
        assign DataOutB = out_data;
    end else begin : narrow_ports
        // Both independent ports intentionally write this shared memory.
        // Simultaneous same-address writes remain outside the design contract.
        /* verilator lint_off MULTIDRIVEN */
        logic [17:0] mem[0:511];
        /* verilator lint_on MULTIDRIVEN */
        logic [8:0] address_a = 0, address_b = 0;
        logic [8:0] request_a = 0, request_b = 0;
        logic pending_a = 0, pending_b = 0;
        logic [17:0] read_a = 0, read_b = 0, out_a = 0, out_b = 0;
        wire [8:0] pa = PACKEDMODE == "yes" ? {1'b0, AddressA[7:0]} : 9'(AddressA);
        wire [8:0] pb = PACKEDMODE == "yes" ? {1'b1, AddressB[7:0]} : 9'(AddressB);
        if (SIM_CONTROL_TEST) begin : collision_guard
            // Independent clocks may rise in either scheduler order. The
            // second write monitor sees the first monitor's blocking update.
            // $realtime retains sub-nanosecond precision (unlike $time with
            // this module's 1ns time unit), avoiding false collisions for
            // distinct edges closer than 1ns. Addresses precede NBA updates.
            realtime write_time_a = -1.0, write_time_b = -1.0;
            logic [8:0] written_address_a = 0, written_address_b = 0;
            always @(posedge Clk0) if (ClkEn0 && !AsyncReset0 && WeA) begin
                if (write_time_b == $realtime &&
                    written_address_b == (AddressStallA ? address_a : pa))
                    $fatal(1, "alta_ram9k_verilator: simultaneous same-address dual writes");
                write_time_a = $realtime;
                written_address_a = AddressStallA ? address_a : pa;
            end
            always @(posedge Clk1) if (ClkEn1 && !AsyncReset1 && WeB) begin
                if (write_time_a == $realtime &&
                    written_address_a == (AddressStallB ? address_b : pb))
                    $fatal(1, "alta_ram9k_verilator: simultaneous same-address dual writes");
                write_time_b = $realtime;
                written_address_b = AddressStallB ? address_b : pb;
            end
        end
        initial for (integer i = 0; i < 512; i++) mem[i] = INIT_VAL[i*18 +: 18];
        // Request -> read -> optional output FF. A continuous read uses this
        // edge's physical address; a one-shot uses the saved request address.
        // AddressStall holds write/request registers, matching the reference
        // (including its continuous-read behavior when AddressStall is high).
        always @(posedge Clk0 or posedge AsyncReset0) begin
            if (AsyncReset0) begin
                address_a <= 0; request_a <= 0; pending_a <= 0;
                read_a <= 0; out_a <= 0;
            end else if (ClkEn0) begin
                if (!AddressStallA) address_a <= pa;
                if (ReA && !AddressStallA) request_a <= pa;
                if (pending_a) read_a <= mem[ReA ? pa : request_a];
                out_a <= read_a;
                pending_a <= ReA;
                if (WeA) for (integer lane = 0; lane < 2; lane++)
                    if (ByteEnA[lane])
                        mem[AddressStallA ? address_a : pa][lane*9 +: 9] <= DataInA[lane*9 +: 9];
            end
        end
        always @(posedge Clk1 or posedge AsyncReset1) begin
            if (AsyncReset1) begin
                address_b <= 0; request_b <= 0; pending_b <= 0;
                read_b <= 0; out_b <= 0;
            end else if (ClkEn1) begin
                if (!AddressStallB) address_b <= pb;
                if (ReB && !AddressStallB) request_b <= pb;
                if (pending_b) read_b <= mem[ReB ? pb : request_b];
                out_b <= read_b;
                pending_b <= ReB;
                if (WeB) for (integer lane = 0; lane < 2; lane++)
                    if (ByteEnB[lane])
                        mem[AddressStallB ? address_b : pb][lane*9 +: 9] <= DataInB[lane*9 +: 9];
            end
        end
        assign DataOutA = out_a;
        assign DataOutB = PORTB_OUTREG == "yes" ? out_b : read_b;
    end
endmodule
