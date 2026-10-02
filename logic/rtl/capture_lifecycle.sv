// Capture-local lifecycle control shared by production MAIN and headless RTL.
// The SYSCLK controller synchronizes cam_stabilized, asserts codec reset as
// soon as STOP is observed, and leaves the AHB writer alive until drain_done.
// All SYSCLK reset releases are state transitions on SYSCLK; DVP_CAPTURE adds
// a PCLK-local release synchronizer for each independent camera clock.
module CAPTURE_LIFECYCLE(
    input  logic SYSCLK,
    input  logic resetn,
    input  logic cam_stabilized,
    input  logic drain_done,
    output logic capture_nrst,
    output logic writer_nrst,
    output logic stop_request,
    output logic capture_running,
    output logic capture_stopped,
    output logic [1:0] capture_state
);
    typedef enum logic [1:0] {STOPPED, STARTING, RUNNING, STOPPING} state_t;
    state_t state;
    (* async_reg = 1, keep = 1 *) logic cam_ff1;
    (* async_reg = 1, keep = 1 *) logic cam_ff2;
    state_t next_state;
    logic capture_nrst_reg, writer_nrst_reg, stop_request_reg;
    logic capture_running_reg, capture_stopped_reg;

    // Decode only the state register for the next-state decision. The reset
    // outputs themselves are registered below, so a binary state transition
    // cannot create a spurious pulse on an asynchronous reset pin.
    always_comb begin
        next_state = state;
        case (state)
            STOPPED:
                if (cam_ff2) next_state = STARTING;
            STARTING:
                if (cam_ff2) next_state = RUNNING;
                else next_state = STOPPING;
            RUNNING:
                if (!cam_ff2) next_state = STOPPING;
            STOPPING:
                if (drain_done) next_state = STOPPED;
            default: next_state = STOPPED;
        endcase
    end

    // Global reset still asserts these outputs asynchronously through the
    // resetn gates. Their deassertion is controlled only by SYSCLK registers;
    // DVP_CAPTURE performs a second release synchronization in each PCLK.
    assign capture_nrst = resetn && capture_nrst_reg;
    assign writer_nrst = resetn && writer_nrst_reg;
    assign stop_request = stop_request_reg;
    assign capture_running = resetn && capture_running_reg;
    assign capture_stopped = resetn && capture_stopped_reg;
    always_comb begin
        case (state)
            STOPPED:  capture_state = 2'd0;
            STARTING: capture_state = 2'd1;
            RUNNING:  capture_state = 2'd2;
            STOPPING: capture_state = 2'd3;
            default:  capture_state = 2'd0;
        endcase
    end

    always_ff @(posedge SYSCLK or negedge resetn) begin
        if (!resetn) begin
            cam_ff1 <= 1'b0;
            cam_ff2 <= 1'b0;
            state <= STOPPED;
            capture_nrst_reg <= 1'b0;
            writer_nrst_reg <= 1'b0;
            stop_request_reg <= 1'b0;
            capture_running_reg <= 1'b0;
            capture_stopped_reg <= 1'b0;
        end else begin
            cam_ff1 <= cam_stabilized;
            cam_ff2 <= cam_ff1;
            state <= next_state;
            case (next_state)
                STOPPED: begin
                    capture_nrst_reg <= 1'b0;
                    writer_nrst_reg <= 1'b0;
                    stop_request_reg <= 1'b0;
                    capture_running_reg <= 1'b0;
                    // This becomes visible one SYSCLK after writer reset is
                    // asserted, giving the MCU a stable reset acknowledgement.
                    capture_stopped_reg <= state == STOPPED;
                end
                STARTING: begin
                    capture_nrst_reg <= 1'b1;
                    writer_nrst_reg <= 1'b1;
                    stop_request_reg <= 1'b0;
                    capture_running_reg <= 1'b0;
                    capture_stopped_reg <= 1'b1;
                end
                RUNNING: begin
                    capture_nrst_reg <= 1'b1;
                    writer_nrst_reg <= 1'b1;
                    stop_request_reg <= 1'b0;
                    capture_running_reg <= 1'b1;
                    capture_stopped_reg <= 1'b0;
                end
                STOPPING: begin
                    capture_nrst_reg <= 1'b0;
                    writer_nrst_reg <= 1'b1;
                    stop_request_reg <= 1'b1;
                    capture_running_reg <= 1'b0;
                    capture_stopped_reg <= 1'b0;
                end
                default: begin
                    capture_nrst_reg <= 1'b0;
                    writer_nrst_reg <= 1'b0;
                    stop_request_reg <= 1'b0;
                    capture_running_reg <= 1'b0;
                    capture_stopped_reg <= 1'b1;
                end
            endcase
        end
    end
endmodule
