module LIFECYCLE(
    input logic nrst,
    input logic sysclk,
    input logic capture_ctrl,
    // 1 leaves a camera out: it gets no capture gate and is not waited for.
    // Driven by MCU GPIOs; undriven pins read 0, so every camera takes part.
    input logic[2:0] camera_mask,
    input logic[2:0] dvp_active,
    output logic[2:0] capture_gate,
    output logic capture_status,
    output logic pipeline_nrst
);
    logic[2:0] dvp_active_ff1;
    logic[2:0] dvp_active_ff2;

    always_ff @(posedge sysclk or negedge nrst)
        if (!nrst) begin
            dvp_active_ff1 <= 0;
            dvp_active_ff2 <= 0;
        end else begin
            dvp_active_ff1 <= dvp_active;
            dvp_active_ff2 <= dvp_active_ff1;
        end

    // The mask comes from the MCU's GPIO block on SYSCLK. One register keeps
    // its fan-out out of the GPIO path; it may change at any time, also while
    // capture runs (the MCU leaves out a camera that never armed).
    logic[2:0] camera_mask_ff;

    always_ff @(posedge sysclk or negedge nrst)
        if (!nrst) camera_mask_ff <= 0;
        else camera_mask_ff <= camera_mask;

    // A masked camera counts as armed for the start and as idle for the stop.
    wire all_armed = &(dvp_active_ff2 | camera_mask_ff);
    wire any_active = |(dvp_active_ff2 & ~camera_mask_ff);

    logic pipeline_en;

    logic capture_ctrl_prev;

    always_ff @(posedge sysclk or negedge nrst)
        if (!nrst) begin
            pipeline_en <= 0;
            capture_ctrl_prev <= 0;
            capture_status <= 0;
            capture_gate <= 0;
        end else begin
            if (capture_ctrl) begin
                if (!capture_ctrl_prev) begin // rising
                    pipeline_en <= 1;
                end

                // Registered per camera, so each DVP synchronizer sees a
                // glitch-free level; it follows the mask while capture runs.
                capture_gate <= ~camera_mask_ff;
                capture_status <= all_armed;
            end else begin // if (!capture_ctrl)
                capture_gate <= 0;
                if (capture_ctrl_prev) begin // falling
                    pipeline_en <= 0;
                end else begin
                    capture_status <= any_active;
                    pipeline_en <= ~any_active;
                end
            end

            capture_ctrl_prev <= capture_ctrl;
        end

    assign pipeline_nrst = nrst & pipeline_en;
endmodule
