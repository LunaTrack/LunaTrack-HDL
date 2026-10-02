module XCLK_PERIOD_MONITOR(
    input  logic SYSCLK,
    input  logic nRST,
    input  logic XCLK,
    input  logic XCLK_EN,
    output logic [31:0] period_cycles
);
    (* async_reg = 1 *) logic xclk_ff1;
    (* async_reg = 1 *) logic xclk_ff2;
    logic xclk_previous;
    logic have_edge;
    logic [15:0] cycle_counter;
    logic [15:0] last_rising_cycle;

    logic [15:0] measured_period;
    assign period_cycles = {16'd0, measured_period};

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            xclk_ff1 <= 1'b0;
            xclk_ff2 <= 1'b0;
            xclk_previous <= 1'b0;
            have_edge <= 1'b0;
            cycle_counter <= 32'd0;
            last_rising_cycle <= 32'd0;
            measured_period <= 32'd0;
        end else if (!XCLK_EN) begin
            xclk_ff1 <= 1'b0;
            xclk_ff2 <= 1'b0;
            xclk_previous <= 1'b0;
            have_edge <= 1'b0;
            cycle_counter <= 32'd0;
            last_rising_cycle <= 32'd0;
            measured_period <= 32'd0;
        end else begin
            xclk_ff1 <= XCLK;
            xclk_ff2 <= xclk_ff1;
            xclk_previous <= xclk_ff2;
            cycle_counter <= cycle_counter + 32'd1;
            if (!xclk_previous && xclk_ff2) begin
                if (have_edge) begin
                    measured_period <= cycle_counter - last_rising_cycle;
                end
                last_rising_cycle <= cycle_counter;
                have_edge <= 1'b1;
            end
        end
    end
endmodule
