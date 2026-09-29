module MEM_AHB_DIAGNOSTIC_SLAVE(
    input  logic        SYSCLK,
    input  logic        nRST,
    input  logic [1:0]  HTRANS,
    input  logic        HREADY,
    input  logic        HWRITE,
    input  logic [31:0] XCLK_PERIOD,
    output logic        HREADYOUT,
    output logic        HRESP,
    output logic [31:0] HRDATA
);
    // The AG32 address decoder has already selected the 0x60000000 window
    // before the transaction reaches this module. This test image exposes
    // exactly one diagnostic register, so no local address comparator is
    // needed. Keep the AHB response zero-wait. The read value is registered
    // on the accepted address phase and is stable during the data phase,
    // while HREADYOUT remains constant and cannot feed timing back through
    // the MCU bus clock-enable path.
    logic [31:0] response_data;

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            response_data <= 32'd0;
        end else begin
            if (
                HREADY && HTRANS == 2'b10 && !HWRITE
            ) begin
                response_data <= XCLK_PERIOD;
            end
        end
    end

    always_comb begin
        HREADYOUT = 1'b1;
        HRESP = 1'b0;
        HRDATA = response_data;
    end
endmodule
