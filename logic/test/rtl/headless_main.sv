module HEADLESS_MAIN(
    input sys_clock,
    input resetn,
    input cam_stabilized,
    input [31:0] xclk_period,
    input [1:0] mem_ahb_htrans,
    input mem_ahb_hready,
    input mem_ahb_hwrite,
    input [31:0] mem_ahb_haddr,
    input [2:0] mem_ahb_hsize,
    input [31:0] mem_ahb_hwdata,
    output mem_ahb_hreadyout,
    output mem_ahb_hresp,
    output [31:0] mem_ahb_hrdata,
    output cambuf_int0_in,
    output cambuf_int1_in,
    output cambuf_int2_in,
    output cam_frame_end0_in,
    output cam_frame_end1_in,
    output cam_frame_end2_in,
    output capture_stopped_in,
    output slave_ahb_hsel,
    output slave_ahb_hready,
    output [1:0] slave_ahb_htrans,
    output [2:0] slave_ahb_hsize,
    output [2:0] slave_ahb_hburst,
    output slave_ahb_hwrite,
    output [31:0] slave_ahb_haddr,
    output [31:0] slave_ahb_hwdata,
    input slave_ahb_hreadyout,
    input slave_ahb_hresp,
    input [31:0] slave_ahb_hrdata
);
    ahb_master_if ahb();
    packed16_t word_in;
    logic [2:0] chunk_events, frame_events;
    logic capture_nrst, producer_nrst, writer_nrst, stop_request, capture_running, drain_done;
    logic producer_config_settled;
    logic producer_admission_nrst;
    logic [1:0] capture_state;
    logic [15:0] cadence_reload_short;
    logic [7:0] rate_remainder, rate_denominator;
    logic stream_skew;
    logic [15:0] frame_last0, frame_last1, frame_last2;
    logic [21:0] burst_window_last, burst_active_last;
    logic [7:0] max_chunks;
    logic [31:0] produced_words;
    logic [15:0] frame_count0, frame_count1, frame_count2;

    assign ahb.hreadyout = slave_ahb_hreadyout;
    assign ahb.hresp = slave_ahb_hresp;
    assign ahb.hrdata = slave_ahb_hrdata;
    assign slave_ahb_hsel = ahb.hsel;
    assign slave_ahb_hready = ahb.hready;
    assign slave_ahb_htrans = ahb.htrans;
    assign slave_ahb_hsize = ahb.hsize;
    assign slave_ahb_hburst = ahb.hburst;
    assign slave_ahb_hwrite = ahb.hwrite;
    assign slave_ahb_haddr = ahb.haddr;
    assign slave_ahb_hwdata = ahb.hwdata;
    assign {cambuf_int2_in, cambuf_int1_in, cambuf_int0_in} = chunk_events;
    assign {cam_frame_end2_in, cam_frame_end1_in, cam_frame_end0_in} = frame_events;

    CAPTURE_LIFECYCLE lifecycle(
        .SYSCLK(sys_clock), .resetn(resetn), .cam_stabilized(cam_stabilized),
        .drain_done(drain_done), .capture_nrst(capture_nrst),
        .writer_nrst(writer_nrst), .stop_request(stop_request),
        .capture_running(capture_running), .capture_stopped(capture_stopped_in),
        .capture_state(capture_state)
    );

    // Capture reset asserts immediately for STOP. Start release waits until
    // any accepted configuration write has applied and producer-side cached
    // predicates have sampled the new settings for one SYSCLK edge.
    always_ff @(posedge sys_clock or negedge capture_nrst) begin
        if (!capture_nrst)
            producer_admission_nrst <= 1'b0;
        else if (!producer_admission_nrst && producer_config_settled)
            producer_admission_nrst <= 1'b1;
    end
    assign producer_nrst = capture_nrst && producer_admission_nrst;

    MEM_AHB_DIAGNOSTIC_SLAVE diagnostic(
        .SYSCLK(sys_clock), .nRST(resetn), .HTRANS(mem_ahb_htrans),
        .HREADY(mem_ahb_hready), .HWRITE(mem_ahb_hwrite),
        .HADDR(mem_ahb_haddr), .HSIZE(mem_ahb_hsize), .HWDATA(mem_ahb_hwdata),
        .XCLK_PERIOD(xclk_period), .capture_state(capture_state),
        .capture_stopped(capture_stopped_in), .writer_resetn(writer_nrst),
        .chunk_events(chunk_events), .produced_words(produced_words),
        .frame_count0(frame_count0), .frame_count1(frame_count1), .frame_count2(frame_count2),
        .producer_config_settled(producer_config_settled),
        .cadence_reload_short(cadence_reload_short), .rate_remainder(rate_remainder),
        .rate_denominator(rate_denominator), .stream_skew(stream_skew),
        .frame_last0(frame_last0), .frame_last1(frame_last1), .frame_last2(frame_last2),
        .burst_window_last(burst_window_last), .burst_active_last(burst_active_last),
        .max_chunks(max_chunks), .HREADYOUT(mem_ahb_hreadyout),
        .HRESP(mem_ahb_hresp), .HRDATA(mem_ahb_hrdata)
    );

    LFSR_TEST_PRODUCER producer(
        .SYSCLK(sys_clock), .nRST(producer_nrst),
        .cadence_reload_short(cadence_reload_short), .rate_remainder(rate_remainder),
        .rate_denominator(rate_denominator), .stream_skew(stream_skew),
        .frame_last0(frame_last0), .frame_last1(frame_last1), .frame_last2(frame_last2),
        .burst_window_last(burst_window_last), .burst_active_last(burst_active_last),
        .max_chunks(max_chunks), .word_out(word_in), .produced_words(produced_words),
        .frame_count0(frame_count0), .frame_count1(frame_count1), .frame_count2(frame_count2)
    );

    AHB_MEM32_PIPELINE ahb_pipeline(
        .nRST(writer_nrst), .SYSCLK(sys_clock), .stop_request(stop_request),
        .word_in(word_in), .ahb(ahb), .interrupts_out(chunk_events),
        .frame_end_out(frame_events), .drain_done(drain_done)
    );
endmodule
