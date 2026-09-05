`timescale 1ns/1ns

module SIM_MAIN;
    logic sysclk;
    logic nrst;

    boolean dmac_start, dmac_busy, dmac_done, dmac_error;

    initial begin
        sysclk = 1'b0;
        forever #2 sysclk = ~sysclk; // 4ns period -> 250MHz
    end

    initial begin
        nrst = 1'b0;
        #12;
        nrst = 1'b1;

        @(posedge sysclk);
        @(posedge sysclk);
        dmac_start = 1'b1;

        #1000000;
        $finish;
    end

    logic [1:0]  mem_ahb_htrans;
    logic        mem_ahb_hready;
    logic        mem_ahb_hwrite;
    logic [31:0] mem_ahb_haddr;
    logic [2:0]  mem_ahb_hsize;
    logic [2:0]  mem_ahb_hburst;
    logic [31:0] mem_ahb_hwdata;
    logic        mem_ahb_hreadyout;
    logic        mem_ahb_hresp;
    logic [31:0] mem_ahb_hrdata;

    logic [3:0]  ext_dma_DMACBREQ;
    logic [3:0]  ext_dma_DMACSREQ;
    logic [3:0]  ext_dma_DMACCLR;

    dvp_if dvp();
    // dmac_if dmac();
    ahb_master_if ahb();

    DVP_INPUT dvp_input(dvp);

    // pl080_dma_validator dma_bfm (
    //     .clk   (sysclk),
    //     .rst_n (nrst),

    //     .ahb   (ahb),
    //     .dmac  (dmac),

    //     .start (dmac_start),

    //     .busy  (dmac_busy),
    //     .done  (dmac_done),
    //     .error (dmac_error)
    // );
    
    // // single slave connection
    // assign ahb.hready = ahb.hreadyout;

    // initial begin
    //     dma_bfm.configure_channel(
    //         0,
    //         0,
    //         32'h4000_0000,
    //         32'h1000_0001,
    //         1500,
    //         4,
    //         1'b0,
    //         1'b1
    //     );

    //     dma_bfm.configure_channel(
    //         1,
    //         0,
    //         32'h4000_0002,
    //         32'h1000_0600,
    //         1500,
    //         4,
    //         1'b0,
    //         1'b1
    //     );

    //     dma_bfm.configure_channel(
    //         2,
    //         0,
    //         32'h4000_0003,
    //         32'h1000_0c00,
    //         1500,
    //         4,
    //         1'b0,
    //         1'b1
    //     );
    // end

    MAIN main(
        .sys_clock(sysclk),
        .bus_clock(sysclk),
        .resetn(nrst),
        .mem_ahb_htrans(mem_ahb_htrans),
        .mem_ahb_hready(mem_ahb_hready),
        .mem_ahb_hwrite(mem_ahb_hwrite),
        .mem_ahb_haddr(mem_ahb_haddr),
        .mem_ahb_hsize(mem_ahb_hsize),
        .mem_ahb_hburst(mem_ahb_hburst),
        .mem_ahb_hwdata(mem_ahb_hwdata),
        .mem_ahb_hreadyout(mem_ahb_hreadyout),
        .mem_ahb_hresp(mem_ahb_hresp),
        .mem_ahb_hrdata(mem_ahb_hrdata),
        .ext_dma_DMACSREQ(ext_dma_DMACSREQ),
        .ext_dma_DMACBREQ(ext_dma_DMACBREQ),
        .ext_dma_DMACCLR(ext_dma_DMACCLR),

        .dvp(dvp),
        .ahb(ahb)
    );

    initial begin
        $dumpfile("main.vcd");
        $dumpvars(0, SIM_MAIN); // Replace tb_top_module with your testbench name
    end
endmodule