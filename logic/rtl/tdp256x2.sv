// address is 8 bit
interface tdp16_port_if;
    logic wr_en;
    u16 dout;
    u16 din;
    u8 addr; // 0 ~ 255
endinterface

// address is 8 bit
interface tdp17_port_if;
    logic wr_en;
    u17 dout;
    u17 din;
    u8 addr; // 0 ~ 255
endinterface

// 18-bit port used by the AHB staging FIFO: bits [15:0] are payload,
// bit 16 is frame_end, and bit 17 is reserved/padded.
interface tdp18_port_if;
    logic wr_en;
    logic rd_en;
    u18 dout;
    u18 din;
    u8 addr;
endinterface

module TDP16x256x2_NR_R(
    input logic clk_a,
    tdp16_port_if port_a,
    input logic clk_b,
    tdp16_port_if port_b
);
    u9 addr_a, addr_b;

    assign addr_a = { 1'b0, port_a.addr };
    assign addr_b = { 1'b1, port_b.addr };

    alta_ram9k #(
        .DATA_WIDTH_A   (16                ),
        .ADDR_WIDTH_A   (9                 ),
        .BYTE_WIDTH_A   (2                 ),
        .DATA_WIDTH_B   (16                ),
        .ADDR_WIDTH_B   (9                 ),
        .BYTE_WIDTH_B   (2                 ),
        .INIT_VAL       (0                 ),
        .CLKMODE        ("independent"     ),
        .OPERATION_MODE ("bidir_dual_port" ),
        .PACKEDMODE     ("no"              ),
        .PORTA_CLKIN_EN ("yes"             ),
        .PORTA_CLKOUT_EN("yes"             ),
        .PORTB_CLKIN_EN ("yes"             ),
        .PORTB_CLKOUT_EN("yes"             ),
        .PORTA_RSTIN_EN ("yes"             ),
        .PORTA_RSTOUT_EN("yes"             ),
        .PORTB_RSTIN_EN ("yes"             ),
        .PORTB_RSTOUT_EN("yes"             ),
        .PORTA_WRITEMODE("normal"          ),
        .PORTB_WRITEMODE("normal"          ),
        .PORTA_OUTREG   ("no"              ),
        .PORTB_OUTREG   ("yes"             ),
        .INIT_PORT      ("a"               )
    ) inst (
        .DataInA      (port_a.din),
        .DataInB      (port_b.din),
        .DataOutA     (port_a.dout),
        .DataOutB     (port_b.dout),
        .AddressA     (addr_a),
        .AddressB     (addr_b),
        .ByteEnA      (2'b11         ),
        .ByteEnB      (2'b11         ),
        .Clk0         (clk_a         ),
        .ClkEn0       (1'b1 ),
        .AsyncReset0  (1'b0          ),
        .Clk1         (clk_b         ),
        .ClkEn1       (1'b1          ),
        .AsyncReset1  (1'b0          ),
        .AddressStallA(1'b0          ),
        .WeA          (port_a.wr_en  ),
        .ReA          (1'b1          ),
        .AddressStallB(1'b0          ),
        .WeB          (port_b.wr_en  ),
        .ReB          (port_b.rd_en  )
    );
endmodule

// Port A remains the 16-bit line buffer interface while port B carries the
// 16-bit packed word plus frame_end through an 18-bit M9K configuration.
// Both physical ports are therefore mapped as 18-bit x 512 words (one M9K).
module TDP16_18x256x2_NR_R(
    input logic clk_a,
    tdp16_port_if port_a,
    input logic clk_b,
    tdp18_port_if port_b
);
    u9 addr_a, addr_b;
    u18 data_out_a;

    assign addr_a = {1'b0, port_a.addr};
    assign addr_b = {1'b1, port_b.addr};

    alta_ram9k #(
        .DATA_WIDTH_A   (18                ),
        .ADDR_WIDTH_A   (9                 ),
        .BYTE_WIDTH_A   (2                 ),
        .DATA_WIDTH_B   (18                ),
        .ADDR_WIDTH_B   (9                 ),
        .BYTE_WIDTH_B   (2                 ),
        .INIT_VAL       (0                 ),
        .CLKMODE        ("independent"     ),
        .OPERATION_MODE ("bidir_dual_port" ),
        .PACKEDMODE     ("no"              ),
        .PORTA_CLKIN_EN ("yes"             ),
        .PORTA_CLKOUT_EN("yes"             ),
        .PORTB_CLKIN_EN ("yes"             ),
        .PORTB_CLKOUT_EN("yes"             ),
        .PORTA_RSTIN_EN ("yes"             ),
        .PORTA_RSTOUT_EN("yes"             ),
        .PORTB_RSTIN_EN ("yes"             ),
        .PORTB_RSTOUT_EN("yes"             ),
        .PORTA_WRITEMODE("normal"          ),
        .PORTB_WRITEMODE("normal"          ),
        .PORTA_OUTREG   ("no"              ),
        .PORTB_OUTREG   ("yes"             ),
        .INIT_PORT      ("a"               )
    ) inst (
        .DataInA      ({2'b0, port_a.din}),
        .DataInB      (port_b.din),
        .DataOutA     (data_out_a),
        .DataOutB     (port_b.dout),
        .AddressA     (addr_a),
        .AddressB     (addr_b),
        .ByteEnA      (2'b11),
        .ByteEnB      (2'b11),
        .Clk0         (clk_a),
        .ClkEn0       (1'b1),
        .AsyncReset0  (1'b0),
        .Clk1         (clk_b),
        .ClkEn1       (1'b1),
        .AsyncReset1  (1'b0),
        .AddressStallA(1'b0),
        .WeA          (port_a.wr_en),
        .ReA          (1'b1),
        .AddressStallB(1'b0),
        .WeB          (port_b.wr_en),
        .ReB          (port_b.rd_en)
    );

    // The line-buffer read data is intentionally 16-bit. The primitive's
    // upper two bits are padding and are not exposed on port A.
    assign port_a.dout = data_out_a[15:0];
endmodule

// Two independent 16-bit line buffers in one M9K.  Each logical buffer owns
// one 256-word half, and both output paths stay unregistered for the DPCM
// legacy single-camera pipeline.  The active three-camera design clocks both
// line-buffer ports from SYSCLK; the wrapper remains available for diagnostics.
module TDP16x256x2_NN(
    input logic clk_a,
    tdp16_port_if port_a,
    input logic clk_b,
    tdp16_port_if port_b
);
    u9 addr_a, addr_b;
    u18 data_out_a, data_out_b;

    assign addr_a = {1'b0, port_a.addr};
    assign addr_b = {1'b1, port_b.addr};

    alta_ram9k #(
        .DATA_WIDTH_A   (18                ),
        .ADDR_WIDTH_A   (9                 ),
        .BYTE_WIDTH_A   (2                 ),
        .DATA_WIDTH_B   (18                ),
        .ADDR_WIDTH_B   (9                 ),
        .BYTE_WIDTH_B   (2                 ),
        .INIT_VAL       (0                 ),
        .CLKMODE        ("independent"     ),
        .OPERATION_MODE ("bidir_dual_port" ),
        .PACKEDMODE     ("no"              ),
        .PORTA_CLKIN_EN ("yes"             ),
        .PORTA_CLKOUT_EN("yes"             ),
        .PORTB_CLKIN_EN ("yes"             ),
        .PORTB_CLKOUT_EN("yes"             ),
        .PORTA_RSTIN_EN ("yes"             ),
        .PORTA_RSTOUT_EN("yes"             ),
        .PORTB_RSTIN_EN ("yes"             ),
        .PORTB_RSTOUT_EN("yes"             ),
        .PORTA_WRITEMODE("normal"          ),
        .PORTB_WRITEMODE("normal"          ),
        .PORTA_OUTREG   ("no"              ),
        .PORTB_OUTREG   ("no"              ),
        .INIT_PORT      ("a"               )
    ) inst (
        .DataInA      ({2'b0, port_a.din}),
        .DataInB      ({2'b0, port_b.din}),
        .DataOutA     (data_out_a),
        .DataOutB     (data_out_b),
        .AddressA     (addr_a),
        .AddressB     (addr_b),
        .ByteEnA      (2'b11),
        .ByteEnB      (2'b11),
        .Clk0         (clk_a),
        .ClkEn0       (1'b1),
        .AsyncReset0  (1'b0),
        .Clk1         (clk_b),
        .ClkEn1       (1'b1),
        .AsyncReset1  (1'b0),
        .AddressStallA(1'b0),
        .WeA          (port_a.wr_en),
        .ReA          (1'b1),
        .AddressStallB(1'b0),
        .WeB          (port_b.wr_en),
        .ReB          (1'b1)
    );

    assign port_a.dout = data_out_a[15:0];
    assign port_b.dout = data_out_b[15:0];
endmodule

// Two independent AHB word FIFOs in one M9K.  Each logical FIFO gets one
// port and one 256-word half.  Both ports use the M9K output register, which
// preserves BRAM_WORD_FIFO's conservative three-SYSCLK read-latency model.
module TDP18x256x2_RR(
    input logic clk_a,
    tdp18_port_if port_a,
    input logic clk_b,
    tdp18_port_if port_b
);
    u9 addr_a, addr_b;

    assign addr_a = {1'b0, port_a.addr};
    assign addr_b = {1'b1, port_b.addr};

    alta_ram9k #(
        .DATA_WIDTH_A   (18                ),
        .ADDR_WIDTH_A   (9                 ),
        .BYTE_WIDTH_A   (2                 ),
        .DATA_WIDTH_B   (18                ),
        .ADDR_WIDTH_B   (9                 ),
        .BYTE_WIDTH_B   (2                 ),
        .INIT_VAL       (0                 ),
        .CLKMODE        ("independent"     ),
        .OPERATION_MODE ("bidir_dual_port" ),
        .PACKEDMODE     ("no"              ),
        .PORTA_CLKIN_EN ("yes"             ),
        .PORTA_CLKOUT_EN("yes"             ),
        .PORTB_CLKIN_EN ("yes"             ),
        .PORTB_CLKOUT_EN("yes"             ),
        .PORTA_RSTIN_EN ("yes"             ),
        .PORTA_RSTOUT_EN("yes"             ),
        .PORTB_RSTIN_EN ("yes"             ),
        .PORTB_RSTOUT_EN("yes"             ),
        .PORTA_WRITEMODE("normal"          ),
        .PORTB_WRITEMODE("normal"          ),
        .PORTA_OUTREG   ("yes"             ),
        .PORTB_OUTREG   ("yes"             ),
        .INIT_PORT      ("a"               )
    ) inst (
        .DataInA      (port_a.din),
        .DataInB      (port_b.din),
        .DataOutA     (port_a.dout),
        .DataOutB     (port_b.dout),
        .AddressA     (addr_a),
        .AddressB     (addr_b),
        .ByteEnA      (2'b11),
        .ByteEnB      (2'b11),
        .Clk0         (clk_a),
        .ClkEn0       (1'b1),
        .AsyncReset0  (1'b0),
        .Clk1         (clk_b),
        .ClkEn1       (1'b1),
        .AsyncReset1  (1'b0),
        .AddressStallA(1'b0),
        .WeA          (port_a.wr_en),
        .ReA          (port_a.rd_en),
        .AddressStallB(1'b0),
        .WeB          (port_b.wr_en),
        .ReB          (port_b.rd_en)
    );
endmodule

// Single-port variants still instantiate a complete M9K.  They are used for
// cam2 in the fully domain-separated experiment; the unused half is tied off
// rather than being inferred as LUT storage.
module TDP16x256_SINGLE_N(
    input logic clk,
    tdp16_port_if port
);
    tdp16_port_if unused();

    assign unused.wr_en = 1'b0;
    assign unused.din = '0;
    assign unused.addr = '0;

    TDP16x256x2_NN inst (
        .clk_a(clk),
        .port_a(port),
        .clk_b(clk),
        .port_b(unused)
    );
endmodule

module TDP18x256_SINGLE_R(
    input logic clk,
    tdp18_port_if port
);
    tdp18_port_if unused();

    assign unused.wr_en = 1'b0;
    assign unused.rd_en = 1'b0;
    assign unused.din = '0;
    assign unused.addr = '0;

    TDP18x256x2_RR inst (
        .clk_a(clk),
        .port_a(port),
        .clk_b(clk),
        .port_b(unused)
    );
endmodule

// module TDP16x256x2(
//     input logic clk_a,
//     tdp16_port_if port_a,
//     input logic clk_b,
//     tdp16_port_if port_b
// );
//     (* ram_style = "block" *)
//     u16 mem[512]; // 16 bit x 512 -> 8192 bits. cut by half.

//     u9 addr_a, addr_b;

//     assign addr_a = { 1'b0, port_a.addr };
//     assign addr_b = { 1'b1, port_b.addr };

//     always_ff @(posedge clk_a) begin
//         port_a.dout <= mem[addr_a];
//         if (port_a.wr_en) mem[addr_a] <= port_a.din;
//     end

//     always_ff @(posedge clk_b) begin
//         port_b.dout <= mem[addr_b];
//         if (port_b.wr_en) mem[addr_b] <= port_b.din;
//     end
// endmodule

// // port b is 17 bit.
// module TDP16_17x256x2(
//     input logic clk_a,
//     tdp16_port_if port_a,
//     input logic clk_b,
//     tdp17_port_if port_b
// );
//     (* ram_style = "block" *)
//     u17 mem[512]; // 17 bit x 512. still one M9K

//     u9 addr_a, addr_b;

//     assign addr_a = { 1'b0, port_a.addr };
//     assign addr_b = { 1'b1, port_b.addr };

//     always_ff @(posedge clk_a) begin
//         port_a.dout <= mem[addr_a][15:0];
//         if (port_a.wr_en) mem[addr_a] <= {1'b0, port_a.din};
//     end

//     always_ff @(posedge clk_b) begin
//         port_b.dout <= mem[addr_b];
//         if (port_b.wr_en) mem[addr_b] <= port_b.din;
//     end
// endmodule
