`timescale 1ns/1ps

// Default to the Icarus-compatible model adapted from AGM alta_sim.v.
`include "alta_ram9k_icarus.sv"

// Legacy minimal model retained only for debugging.  This minimal model
// covers the dual-port storage behavior required to verify this wrapper's
// address partitioning; synthesis still uses AGM's alta_ram9k primitive.
// is not used by the normal test flow.
`ifdef LEGACY_BEHAVIORAL_M9K_MODEL
module alta_ram9k #(
    parameter DATA_WIDTH_A = 18,
    parameter ADDR_WIDTH_A = 9,
    parameter BYTE_WIDTH_A = 2,
    parameter DATA_WIDTH_B = 18,
    parameter ADDR_WIDTH_B = 9,
    parameter BYTE_WIDTH_B = 2,
    parameter INIT_VAL = 0,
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
    input [DATA_WIDTH_A-1:0] DataInA,
    input [DATA_WIDTH_B-1:0] DataInB,
    output reg [DATA_WIDTH_A-1:0] DataOutA,
    output reg [DATA_WIDTH_B-1:0] DataOutB,
    input [ADDR_WIDTH_A-1:0] AddressA,
    input [ADDR_WIDTH_B-1:0] AddressB,
    input [BYTE_WIDTH_A-1:0] ByteEnA,
    input [BYTE_WIDTH_B-1:0] ByteEnB,
    input Clk0, ClkEn0, AsyncReset0,
    input Clk1, ClkEn1, AsyncReset1,
    input AddressStallA, WeA, ReA,
    input AddressStallB, WeB, ReB
);
    reg [17:0] storage [0:511];

    always @(posedge Clk0) begin
        if (ClkEn0) begin
            if (WeA) storage[AddressA] <= DataInA;
            if (ReA) DataOutA <= storage[AddressA];
        end
    end
    always @(posedge Clk1) begin
        if (ClkEn1) begin
            if (WeB) storage[AddressB] <= DataInB;
            if (ReB) DataOutB <= storage[AddressB];
        end
    end
endmodule
`endif

// Verifies the port partitioning used by the active domain-separated four-M9K
// layout. Each pair deliberately uses the same low address on both
// ports, proving that the wrapper's fixed address MSB keeps the cameras
// independent.
module TB_M9K_LAYOUT;
    logic line_clk = 0;
    logic fifo_clk = 0;
    always #5 line_clk = ~line_clk;
    always #3 fifo_clk = ~fifo_clk;

    tdp16_port_if line0();
    tdp16_port_if line1();
    tdp16_port_if line2();
    tdp18_port_if fifo0();
    tdp18_port_if fifo1();
    tdp18_port_if fifo2();

    TDP16x256x2_NN line_pair(
        .clk_a(line_clk), .port_a(line0),
        .clk_b(line_clk), .port_b(line1)
    );
    TDP16x256_SINGLE_N line_single(
        .clk(line_clk), .port(line2)
    );
    TDP18x256x2_RR fifo_pair(
        .clk_a(fifo_clk), .port_a(fifo0),
        .clk_b(fifo_clk), .port_b(fifo1)
    );
    TDP18x256_SINGLE_R fifo_single(
        .clk(fifo_clk), .port(fifo2)
    );

    task automatic clear_controls;
        begin
            line0.wr_en = 0; line1.wr_en = 0; line2.wr_en = 0;
            fifo0.wr_en = 0; fifo1.wr_en = 0; fifo2.wr_en = 0;
            fifo0.rd_en = 0; fifo1.rd_en = 0; fifo2.rd_en = 0;
        end
    endtask

    initial begin
        line0.addr = 8'h3c; line1.addr = 8'h3c; line2.addr = 8'h3c;
        line0.din = 0; line1.din = 0; line2.din = 0;
        fifo0.addr = 8'h5a; fifo1.addr = 8'h5a; fifo2.addr = 8'h5a;
        fifo0.din = 0; fifo1.din = 0; fifo2.din = 0;
        clear_controls();

        // Same low address, separate line-buffer halves.
        line0.din = 16'h10a0; line0.wr_en = 1;
        line1.din = 16'h20b1; line1.wr_en = 1;
        line2.din = 16'h30c2; line2.wr_en = 1;
        @(posedge line_clk);
        #1;
        line0.wr_en = 0; line1.wr_en = 0; line2.wr_en = 0;
        @(posedge line_clk);
        #1;
        if (line0.dout !== 16'h10a0 || line1.dout !== 16'h20b1 ||
            line2.dout !== 16'h30c2)
            $fatal(1, "line-buffer partition failure: %h %h %h",
                   line0.dout, line1.dout, line2.dout);

        // Same low address, separate FIFO halves.  FIFO ports have output
        // registers, so allow two edges after Re before checking the data.
        fifo0.din = 18'h1_12a5; fifo0.wr_en = 1;
        fifo1.din = 18'h0_23b6; fifo1.wr_en = 1;
        fifo2.din = 18'h1_34c7; fifo2.wr_en = 1;
        @(posedge fifo_clk);
        #1;
        fifo0.wr_en = 0; fifo1.wr_en = 0; fifo2.wr_en = 0;
        fifo0.rd_en = 1; fifo1.rd_en = 1; fifo2.rd_en = 1;
        @(posedge fifo_clk);
        #1;
        fifo0.rd_en = 0; fifo1.rd_en = 0; fifo2.rd_en = 0;
        repeat (2) @(posedge fifo_clk);
        #1;
        if (fifo0.dout !== 18'h1_12a5 || fifo1.dout !== 18'h0_23b6 ||
            fifo2.dout !== 18'h1_34c7)
            $fatal(1, "FIFO partition failure: %h %h %h",
                   fifo0.dout, fifo1.dout, fifo2.dout);

        $display("TB_M9K_LAYOUT PASS: independent line-buffer and FIFO halves");
        $finish;
    end
endmodule
