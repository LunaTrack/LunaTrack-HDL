`timescale 1ns/1ps

// Icarus-compatible model of the AGM alta_ram9k primitive.
//
// It follows the behaviour of AGM's alta_sim.v (alta_bram9k at lines 3126-3584
// and alta_ram9k at lines 4243-4465) but shares almost no code with it.  It
// covers what this design uses: 16/18-bit ports, 36-bit simple-dual-port read/write mode,
// 512 physical 18-bit words, independent clocks,
// byte enables, AddressStall, packed 256-word halves, and optional output
// registers. AGM's complete
// library is not used here because Icarus cannot parse an unrelated System-
// Verilog assignment-pattern in its ADC model.  The synthesizable design
// still maps to AGM's original alta_ram9k primitive.
module alta_ram9k #(
    parameter integer DATA_WIDTH_A = 18,
    parameter integer ADDR_WIDTH_A = 9,
    parameter integer BYTE_WIDTH_A = 2,
    parameter integer DATA_WIDTH_B = 18,
    parameter integer ADDR_WIDTH_B = 9,
    parameter integer BYTE_WIDTH_B = 2,
    parameter [9215:0] INIT_VAL = 9216'b0,
    parameter CLKMODE = "independent",
    parameter OPERATION_MODE = "bidir_dual_port",
    parameter PACKEDMODE = "no",
    parameter PORTA_CLKIN_EN = "yes",
    parameter PORTA_CLKOUT_EN = "yes",
    parameter PORTB_CLKIN_EN = "yes",
    parameter PORTB_CLKOUT_EN = "yes",
    parameter PORTA_RSTIN_EN = "yes",
    parameter PORTA_RSTOUT_EN = "yes",
    parameter PORTB_RSTIN_EN = "yes",
    parameter PORTB_RSTOUT_EN = "yes",
    parameter PORTA_WRITEMODE = "normal",
    parameter PORTB_WRITEMODE = "normal",
    parameter PORTA_OUTREG = "no",
    parameter PORTB_OUTREG = "no",
    parameter INIT_PORT = "a"
) (
    input  logic [DATA_WIDTH_A-1:0] DataInA,
    input  logic [DATA_WIDTH_B-1:0] DataInB,
    output logic [DATA_WIDTH_A-1:0] DataOutA,
    output logic [DATA_WIDTH_B-1:0] DataOutB,
    input  logic [ADDR_WIDTH_A-1:0] AddressA,
    input  logic [ADDR_WIDTH_B-1:0] AddressB,
    input  logic [BYTE_WIDTH_A-1:0] ByteEnA,
    input  logic [BYTE_WIDTH_B-1:0] ByteEnB,
    input  logic Clk0, ClkEn0, AsyncReset0,
    input  logic Clk1, ClkEn1, AsyncReset1,
    input  logic AddressStallA, WeA, ReA,
    input  logic AddressStallB, WeB, ReB
);
    generate if (DATA_WIDTH_A == 36 && DATA_WIDTH_B == 36) begin : wide_sdp
        // In x36 mode port A writes both physical halves; port B reads both.
        // Simple-dual-port x36 uses interleaved physical read/write addresses
        // and an unchanged INIT bit vector. The active FIFO initializes to zero.
        logic [17:0] mem[0:511];
        logic [7:0] write_address_q = 0, read_address_q = 0;
        logic read_pending_q = 0;
        logic [35:0] read_data_q = 0, output_q = 0;
        wire [7:0] write_address = AddressStallA ? write_address_q : AddressA;
        wire [7:0] read_address = AddressStallB ? read_address_q : AddressB;
        wire [7:0] used_read_address = ReB ? read_address : read_address_q;
        initial begin
            if (CLKMODE != "read_write" || OPERATION_MODE != "simple_dual_port" ||
                ADDR_WIDTH_A != 8 || ADDR_WIDTH_B != 8 ||
                BYTE_WIDTH_A != 4 || BYTE_WIDTH_B != 4 ||
                PORTA_OUTREG != PORTB_OUTREG || PACKEDMODE != "no")
                $fatal(1, "Unsupported x36 model configuration");
            for (integer i = 0; i < 512; i = i + 1)
                mem[i] = INIT_VAL[i*18 +: 18];
        end
        always_ff @(posedge Clk0) begin
            if (ClkEn0) begin
                if (!AddressStallA) write_address_q <= AddressA;
                if (WeA) begin
                    if (ByteEnA[0]) mem[{write_address, 1'b0}][8:0] <= DataInA[8:0];
                    if (ByteEnA[1]) mem[{write_address, 1'b0}][17:9] <= DataInA[17:9];
                    if (ByteEnA[2]) mem[{write_address, 1'b1}][8:0] <= DataInA[26:18];
                    if (ByteEnA[3]) mem[{write_address, 1'b1}][17:9] <= DataInA[35:27];
                end
            end
        end
        always_ff @(posedge Clk1) begin
            if (ClkEn1) begin
                if (!AddressStallB) read_address_q <= AddressB;
                if (read_pending_q)
                    read_data_q <= {mem[{used_read_address, 1'b1}], mem[{used_read_address, 1'b0}]};
                output_q <= read_data_q;
                read_pending_q <= ReB;
            end
        end
        always_comb begin
            DataOutA = PORTA_OUTREG == "yes" ? output_q : read_data_q;
            DataOutB = PORTB_OUTREG == "yes" ? output_q : read_data_q;
        end
    end else begin : narrow_ports
    logic [17:0] mem [0:511];
    logic [8:0] address_a_q, address_b_q;
    logic [8:0] read_address_a_q, read_address_b_q;
    logic read_pending_a_q, read_pending_b_q;
    logic [17:0] read_data_a_q, read_data_b_q;
    logic [17:0] output_a_q, output_b_q;
    // Vendor PACKEDMODE forces each 18-bit port into its own half of M9K.
    // Address bit 8 is replaced, rather than selecting a 36-bit port mode.
    wire [8:0] physical_address_a = PACKEDMODE == "yes" ?
        {1'b0, AddressA[7:0]} : 9'(AddressA);
    wire [8:0] physical_address_b = PACKEDMODE == "yes" ?
        {1'b1, AddressB[7:0]} : 9'(AddressB);
    integer i;

    function automatic [17:0] pack_a(input logic [DATA_WIDTH_A-1:0] value);
        if (DATA_WIDTH_A == 16)
            pack_a = {1'b1, value[15:8], 1'b1, value[7:0]};
        else
            pack_a = value;
    endfunction

    function automatic [17:0] pack_b(input logic [DATA_WIDTH_B-1:0] value);
        if (DATA_WIDTH_B == 16)
            pack_b = {1'b1, value[15:8], 1'b1, value[7:0]};
        else
            pack_b = value;
    endfunction

    function automatic [17:0] merge_bytes(
        input logic [17:0] old_value,
        input logic [17:0] new_value,
        input logic [1:0] byte_enable
    );
        begin
            merge_bytes = old_value;
            if (byte_enable[0]) merge_bytes[8:0]  = new_value[8:0];
            if (byte_enable[1]) merge_bytes[17:9] = new_value[17:9];
        end
    endfunction

    initial begin
        for (i = 0; i < 512; i = i + 1)
            mem[i] = INIT_VAL[i*18 +: 18];
        address_a_q = '0;
        address_b_q = '0;
        read_address_a_q = '0;
        read_address_b_q = '0;
        read_pending_a_q = 1'b0;
        read_pending_b_q = 1'b0;
        read_data_a_q = '0;
        read_data_b_q = '0;
        output_a_q = '0;
        output_b_q = '0;
    end

    // AGM's primitive registers the request/address, reads on the following
    // clock, then (when enabled) registers the result once more.  This is why
    // BRAM_WORD_FIFO uses a conservative three-SYSCLK read latency for its
    // PORT*_OUTREG="yes" configuration.
    always_ff @(posedge Clk0 or posedge AsyncReset0) begin
        if (AsyncReset0 && PORTA_RSTIN_EN == "yes") begin
            address_a_q <= '0;
            read_address_a_q <= '0;
            read_pending_a_q <= 1'b0;
            read_data_a_q <= '0;
            output_a_q <= '0;
        end else if (ClkEn0 || PORTA_CLKIN_EN == "no") begin
            if (!AddressStallA)
                address_a_q <= physical_address_a;
            if (ReA && !AddressStallA)
                read_address_a_q <= physical_address_a;

            // alta_bram9k's delayed read pulse uses the address register
            // updated on this edge when Re remains asserted.  For a one-shot
            // request it uses the held request address from the prior edge.
            if (read_pending_a_q)
                read_data_a_q <= mem[ReA ? physical_address_a : read_address_a_q];
            if (PORTA_OUTREG == "yes")
                output_a_q <= read_data_a_q;

            read_pending_a_q <= ReA;
            // In AGM's model the write pulse follows the input/address
            // registers later in this same cycle, so it uses this edge's
            // accepted address rather than the previous address register.
            if (WeA)
                mem[AddressStallA ? address_a_q : physical_address_a] <=
                    merge_bytes(mem[AddressStallA ? address_a_q : physical_address_a],
                                pack_a(DataInA), ByteEnA);
        end
    end

    always_ff @(posedge Clk1 or posedge AsyncReset1) begin
        if (AsyncReset1 && PORTB_RSTIN_EN == "yes") begin
            address_b_q <= '0;
            read_address_b_q <= '0;
            read_pending_b_q <= 1'b0;
            read_data_b_q <= '0;
            output_b_q <= '0;
        end else if (ClkEn1 || PORTB_CLKIN_EN == "no") begin
            if (!AddressStallB)
                address_b_q <= physical_address_b;
            if (ReB && !AddressStallB)
                read_address_b_q <= physical_address_b;

            if (read_pending_b_q)
                read_data_b_q <= mem[ReB ? physical_address_b : read_address_b_q];
            if (PORTB_OUTREG == "yes")
                output_b_q <= read_data_b_q;

            read_pending_b_q <= ReB;
            if (WeB)
                mem[AddressStallB ? address_b_q : physical_address_b] <=
                    merge_bytes(mem[AddressStallB ? address_b_q : physical_address_b],
                                pack_b(DataInB), ByteEnB);
        end
    end

    always_comb begin
        if (DATA_WIDTH_A == 16)
            DataOutA = (PORTA_OUTREG == "yes") ? {output_a_q[16:9], output_a_q[7:0]} :
                                                   {read_data_a_q[16:9], read_data_a_q[7:0]};
        else
            DataOutA = (PORTA_OUTREG == "yes") ? output_a_q : read_data_a_q;

        if (DATA_WIDTH_B == 16)
            DataOutB = (PORTB_OUTREG == "yes") ? {output_b_q[16:9], output_b_q[7:0]} :
                                                   {read_data_b_q[16:9], read_data_b_q[7:0]};
        else
            DataOutB = (PORTB_OUTREG == "yes") ? output_b_q : read_data_b_q;
    end
    end endgenerate
endmodule
