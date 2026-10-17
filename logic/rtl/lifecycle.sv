module LIFECYCLE(
    input logic nrst,
    input logic sysclk,
    input logic capture_ctrl,
    input logic[2:0] dvp_active,
    output logic capture_gate,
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
                    capture_gate <= 1;
                end

                capture_status <= &dvp_active_ff2;
            end else begin // if (!capture_ctrl)
                if (capture_ctrl_prev) begin // falling
                    pipeline_en <= 0;
                    capture_gate <= 0;
                end else begin
                    capture_status <= |dvp_active_ff2;
                    pipeline_en <= ~|dvp_active_ff2;
                end
            end

            capture_ctrl_prev <= capture_ctrl;
        end

    assign pipeline_nrst = nrst & pipeline_en;
endmodule