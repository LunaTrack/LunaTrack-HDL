interface ahb_if;
    logic[1:0] htrans;
    logic hready;
    logic hwrite;
    logic[31:0] haddr;
    logic[2:0] hsize;
    logic[2:0] hburst;
    logic[31:0] hwdata;
    logic hreadyout; // output
    logic hresp; // output
    logic[31:0] hrdata; // output
endinterface

interface dmac_if;
    logic[3:0] ext_dma_DMACBREQ;
    logic[3:0] ext_dma_DMACSREQ;
    logic[3:0] ext_dma_DMACCLR;
endinterface

interface dma_fifo_ctrl_if;
    u8 fifo_size;
    u8 wr_ptr;
    u8 rd_ptr;
    boolean prefetch_valid;
endinterface

// gets 16 bits data and sends it over DMA via AHB bus.
// needs a memory port for FIFO (is it really fifo? maybe it is. idk if it is fine to name this thing fifo. anyways it needs mem port)
// dma engine must be setup by mcu before this runs
// mem port should run at SYSCLK
module AHB_DMA16x4#(
    parameter int FIFO_COUNT = 4
)(
    input logic nRST,

    input logic SYSCLK,

    input u16 datas[FIFO_COUNT],
    input boolean data_valids[FIFO_COUNT],
    tdp16_port_if mems[FIFO_COUNT],
    
    dmac_if dmac,
    ahb_if ahb
);
    dma_fifo_ctrl_if fifos_ctrls[FIFO_COUNT];

    // whether to do read or write. THOSE ARE MUTUALLY EXCLUSIVE
    boolean rd_local[FIFO_COUNT];
    boolean wr_local[FIFO_COUNT];

    // theres only one ahb interface. no generate here.
    // anyways dma engine will handle all the arbitration
    boolean ahb_xfer_valid;
    boolean ahb_xfer_done;
    boolean ahb_is_data_phase;

    // var to select fifos
    u2 fifo_sel;

    // memory + ahb + dmac control (only combinational ones)
    always_comb begin
        // maybe hsize and hburst check is not needed too. anyways we're going to use proprietary software
        // HTRANS_NONSEQ or HTRANS_SEQ: htrans bit 1 is 1
        // explain: this flag means if current ahb address phase is valid and accepted in this cycle.
        ahb_xfer_valid = ahb.hready && ahb.htrans[1] && !ahb.hwrite;

        // defaults. because fifo_sel == i may not match in below code. in case ahb transfer not started yet. thus fifo_sel being x, and these vars also getting x, causing some problems.
        ahb.hrdata = 0;
        ahb.hreadyout = 1'b1;
        ahb.hresp = 1'b0;

        ahb_xfer_done = 1'b0;
    end
    
    generate for (genvar i = 0; i < FIFO_COUNT; i++) begin
        always_comb begin
            if (fifo_sel == i) begin
                ahb.hrdata = { mems[i].dout, mems[i].dout }; // dma may require upper 16-bit or lower. so just duplicate bits.
                ahb.hreadyout = ahb_is_data_phase ? fifos_ctrls[i].prefetch_valid : 1'b1; // we're basically ready if we're not in data phase.
                ahb.hresp = 1'b0; // always success

                // explain: this flag means if ahb transfer completes in this cycle.
                ahb_xfer_done = ahb_is_data_phase && fifos_ctrls[i].prefetch_valid;
            end
        end
    end endgenerate

    generate for (genvar i = 0; i < FIFO_COUNT; i++) begin
        u8 total_count;

        always_comb begin
            mems[i].wr_en = 0;
            mems[i].addr = 0;
            mems[i].din = datas[i];

            wr_local[i] = data_valids[i];
            rd_local[i] = !wr_local[i] && fifos_ctrls[i].fifo_size != 0 && (!fifos_ctrls[i].prefetch_valid || (ahb_xfer_done && fifo_sel == i));

            if (wr_local[i]) begin
                mems[i].wr_en = 1;
                mems[i].addr = fifos_ctrls[i].wr_ptr;
            end else if (rd_local[i]) begin
                mems[i].wr_en = 0; // read is always enabled. just disable write.
                mems[i].addr = fifos_ctrls[i].rd_ptr;
            end

            // the actual data count available to send.
            total_count = fifos_ctrls[i].fifo_size + fifos_ctrls[i].prefetch_valid;

            // DMACCLR signal strictly requires slaves to deassert any dma request signal.
            // here, combinational is intended and fine
            // p.s. they are not mutually exclusive. asserting both is safe and inteded.
            dmac.ext_dma_DMACSREQ[i] = total_count != 0 && !dmac.ext_dma_DMACCLR[i];
            dmac.ext_dma_DMACBREQ[i] = total_count >= consts::DMAC_BURST_SIZE && !dmac.ext_dma_DMACCLR[i];
        end
    end endgenerate

    // AHB control
    always_ff @(posedge SYSCLK or negedge nRST)
        if (!nRST) begin
            ahb_is_data_phase <= 0;
        end else begin
            if (ahb_xfer_valid) begin
                // after ahb address phase is accepted, we enter data phase.
                ahb_is_data_phase <= 1;
                fifo_sel <= ahb.haddr[3:2]; // maybe full address check is not really needed. just check 3:2 bits. (not [1:0] bits because of 32-bit alignment)
            end else if (ahb_xfer_done) begin
                // we use else if because after transfer is done, ahb could start new address phase at the same clock edge.
                ahb_is_data_phase <= 0;
            end
        end

    // prefetch control
    generate for (genvar i = 0; i < FIFO_COUNT; i++) begin
        always_ff @(posedge SYSCLK or negedge nRST) begin
            if (!nRST) begin
                fifos_ctrls[i].wr_ptr <= 0;
                fifos_ctrls[i].rd_ptr <= 0;
                fifos_ctrls[i].fifo_size <= 0;

                fifos_ctrls[i].prefetch_valid <= 0;
            end else begin
                // prioritize write first. because it cant be stalled.
                if (wr_local[i]) begin
                    // actual write signal assertion is done in combinational logic
                    fifos_ctrls[i].wr_ptr <= fifos_ctrls[i].wr_ptr == consts::DMA_FIFO_SIZE - 1 ? 0 : fifos_ctrls[i].wr_ptr + 1;
                    fifos_ctrls[i].fifo_size <= fifos_ctrls[i].fifo_size + 1;
                end

                if (rd_local[i]) begin
                    // actual read signal assertion is done in combinational logic
                    fifos_ctrls[i].rd_ptr <= fifos_ctrls[i].rd_ptr == consts::DMA_FIFO_SIZE - 1 ? 0 : fifos_ctrls[i].rd_ptr + 1;
                    fifos_ctrls[i].fifo_size <= fifos_ctrls[i].fifo_size - 1;

                    fifos_ctrls[i].prefetch_valid <= 1;
                end else if (ahb_xfer_done && fifo_sel == i) begin
                    fifos_ctrls[i].prefetch_valid <= 0;
                end
            end
        end
    end endgenerate
endmodule