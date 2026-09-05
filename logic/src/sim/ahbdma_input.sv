module pl080_dma_validator #(
    parameter MEM_BYTES      = 65536,
    parameter MEM_BASE_ADDR  = 32'h1000_0000,
    parameter AHB_TIMEOUT    = 1000
)(
    input  wire   clk,
    input  wire   rst_n,

    ahb_if       ahb,
    dmac_if      dmac,

    input  wire   start,

    output reg    busy,
    output reg    done,
    output reg    error
);

    

    // =========================================================
    // Icarus-friendly implementation:
    //   - no typedef
    //   - no struct
    //   - no enum
    //   - no array of structs
    //
    // Three channels:
    //   CH0, CH1, CH2
    // =========================================================

    localparam integer CH0 = 0;
    localparam integer CH1 = 1;
    localparam integer CH2 = 2;

    // ---------------------------------------------------------
    // Channel configuration
    //
    // dir = 0 : peripheral -> memory
    // dir = 1 : memory     -> peripheral
    // ---------------------------------------------------------

    reg        cfg_dir          [0:2];

    reg [31:0] cfg_periph_addr  [0:2];
    reg [31:0] cfg_mem_addr     [0:2];

    integer    cfg_count        [0:2];
    integer    cfg_burst        [0:2];

    reg        cfg_periph_inc   [0:2];
    reg        cfg_mem_inc      [0:2];


    // ---------------------------------------------------------
    // Runtime channel state
    // ---------------------------------------------------------

    reg [31:0] cur_periph_addr  [0:2];
    reg [31:0] cur_mem_addr     [0:2];

    integer    remaining        [0:2];

    reg        ch_active        [0:2];
    reg        ch_wait_clear    [0:2];


    // ---------------------------------------------------------
    // Validation memory
    //
    // Byte array.
    // This naturally supports 16-bit transfers.
    // ---------------------------------------------------------

    reg [7:0] memory [0:MEM_BYTES-1];


    // ---------------------------------------------------------
    // DMA FSM
    // ---------------------------------------------------------

    localparam S_IDLE         = 0;
    localparam S_WAIT_REQ     = 1;
    localparam S_AHB_READ     = 2;
    localparam S_AHB_WRITE    = 3;
    localparam S_CLEAR        = 4;
    localparam S_FINISH       = 5;
    localparam S_ERROR        = 6;

    reg [2:0] state;


    // ---------------------------------------------------------
    // Current selected channel
    // ---------------------------------------------------------

    integer current_ch;

    integer transfer_index;
    integer transfer_total;


    // ---------------------------------------------------------
    // Data buffer
    //
    // Maximum supported burst = 16 halfwords.
    // ---------------------------------------------------------

    reg [15:0] burst_data [0:15];


    // ---------------------------------------------------------
    // AHB master registers
    // ---------------------------------------------------------

    reg [31:0] ahb_addr_r;
    reg [31:0] ahb_wdata_r;

    reg [1:0]  ahb_trans_r;
    reg        ahb_write_r;

    reg [2:0]  ahb_size_r;
    reg [2:0]  ahb_burst_r;

    integer ahb_timeout_count;


    // ---------------------------------------------------------
    // DMACCLR
    // ---------------------------------------------------------

    reg [2:0] dmacclr_r;


    // =========================================================
    // Interface driving
    // =========================================================

    always @* begin

        ahb.htrans = ahb_trans_r;
        ahb.hwrite = ahb_write_r;
        ahb.haddr  = ahb_addr_r;

        // 16-bit transfer
        ahb.hsize  = ahb_size_r;

        ahb.hburst = ahb_burst_r;

        ahb.hwdata = 32'b0;

        // Little-endian halfword placement.
        if (ahb_addr_r[1] == 1'b0)
            ahb.hwdata[15:0] = ahb_wdata_r[15:0];
        else
            ahb.hwdata[31:16] = ahb_wdata_r[15:0];

    end


    always @* begin
        dmac.ext_dma_DMACCLR = 4'b0000;
        dmac.ext_dma_DMACCLR[2:0] = dmacclr_r;
    end


    // =========================================================
    // Configuration tasks
    //
    // Old-style task arguments are intentional for Icarus.
    // =========================================================

    task configure_channel;
        input integer ch;
        input integer direction;
        input [31:0] periph_addr;
        input [31:0] mem_addr;
        input integer transfer_count;
        input integer burst_length;
        input integer periph_increment;
        input integer mem_increment;

        begin

            cfg_dir[ch]         = direction;

            cfg_periph_addr[ch] = periph_addr;
            cfg_mem_addr[ch]    = mem_addr;

            cfg_count[ch]       = transfer_count;
            cfg_burst[ch]       = burst_length;

            cfg_periph_inc[ch]  = periph_increment;
            cfg_mem_inc[ch]     = mem_increment;

        end
    endtask


    // =========================================================
    // Memory helper tasks
    // =========================================================

    task mem_write16;
        input [31:0] addr;
        input [15:0] data;

        integer index;

        begin

            index = addr - MEM_BASE_ADDR;

            if ((index < 0) || ((index + 1) >= MEM_BYTES)) begin

                $display(
                    "%0t DMA BFM ERROR: memory write out of range @ %08x",
                    $time,
                    addr
                );

                error = 1'b1;

            end
            else begin

                memory[index]     = data[7:0];
                memory[index + 1] = data[15:8];

            end

        end
    endtask


    task mem_read16;
        input [31:0] addr;
        output [15:0] data;

        integer index;

        begin

            index = addr - MEM_BASE_ADDR;

            if ((index < 0) || ((index + 1) >= MEM_BYTES)) begin

                data = 16'hxxxx;

                $display(
                    "%0t DMA BFM ERROR: memory read out of range @ %08x",
                    $time,
                    addr
                );

                error = 1'b1;

            end
            else begin

                data[7:0]  = memory[index];
                data[15:8] = memory[index + 1];

            end

        end
    endtask


    task fill_memory;
        input [15:0] base;

        integer i;
        reg [15:0] value;

        begin

            for (i = 0; i < MEM_BYTES; i = i + 2) begin

                value = base + (i >> 1);

                memory[i]   = value[7:0];
                memory[i+1] = value[15:8];

            end

        end
    endtask


    // =========================================================
    // Find requesting channel
    //
    // Fixed priority:
    //
    // CH0 > CH1 > CH2
    //
    // This is deterministic and perfectly adequate for a
    // validation BFM.
    // =========================================================

    function integer find_request_channel;

        begin

            find_request_channel = -1;

            if (remaining[0] > 0 &&
                !ch_wait_clear[0] &&
                (dmac.ext_dma_DMACBREQ[0] ||
                 dmac.ext_dma_DMACSREQ[0])) begin

                find_request_channel = 0;

            end
            else if (remaining[1] > 0 &&
                     !ch_wait_clear[1] &&
                     (dmac.ext_dma_DMACBREQ[1] ||
                      dmac.ext_dma_DMACSREQ[1])) begin

                find_request_channel = 1;

            end
            else if (remaining[2] > 0 &&
                     !ch_wait_clear[2] &&
                     (dmac.ext_dma_DMACBREQ[2] ||
                      dmac.ext_dma_DMACSREQ[2])) begin

                find_request_channel = 2;

            end

        end

    endfunction


    // =========================================================
    // Start
    // =========================================================

    task start_dma;

        begin

            cur_periph_addr[0] = cfg_periph_addr[0];
            cur_mem_addr[0]    = cfg_mem_addr[0];
            remaining[0]       = cfg_count[0];

            cur_periph_addr[1] = cfg_periph_addr[1];
            cur_mem_addr[1]    = cfg_mem_addr[1];
            remaining[1]       = cfg_count[1];

            cur_periph_addr[2] = cfg_periph_addr[2];
            cur_mem_addr[2]    = cfg_mem_addr[2];
            remaining[2]       = cfg_count[2];

            ch_active[0]     = 1'b1;
            ch_active[1]     = 1'b1;
            ch_active[2]     = 1'b1;

            ch_wait_clear[0] = 1'b0;
            ch_wait_clear[1] = 1'b0;
            ch_wait_clear[2] = 1'b0;

            dmacclr_r = 3'b000;

            busy  = 1'b1;
            done  = 1'b0;
            error = 1'b0;

            state = S_WAIT_REQ;

        end

    endtask


    // =========================================================
    // Main FSM
    // =========================================================

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n) begin

            state = S_IDLE;

            busy  = 1'b0;
            done  = 1'b0;
            error = 1'b0;

            current_ch = 0;

            transfer_index = 0;
            transfer_total = 0;

            ahb_addr_r  = 32'b0;
            ahb_wdata_r = 32'b0;

            ahb_trans_r = 2'b00;
            ahb_write_r = 1'b0;

            ahb_size_r  = 3'b001;
            ahb_burst_r = 3'b000;

            ahb_timeout_count = 0;

            dmacclr_r = 3'b000;

            remaining[0] = 0;
            remaining[1] = 0;
            remaining[2] = 0;

            ch_active[0] = 0;
            ch_active[1] = 0;
            ch_active[2] = 0;

            ch_wait_clear[0] = 0;
            ch_wait_clear[1] = 0;
            ch_wait_clear[2] = 0;

        end
        else begin

            case (state)

                // =============================================
                S_IDLE:
                begin

                    ahb_trans_r = 2'b00;
                    dmacclr_r   = 3'b000;

                    busy  = 1'b0;
                    done  = 1'b0;
                    error = 1'b0;

                    if (start)
                        start_dma();

                end


                // =============================================
                S_WAIT_REQ:
                begin

                    integer req_ch;
                    integer req_count;

                    ahb_trans_r = 2'b00;

                    // All channels finished?
                    if ((remaining[0] == 0) &&
                        (remaining[1] == 0) &&
                        (remaining[2] == 0)) begin

                        state = S_FINISH;

                    end
                    else begin

                        req_ch = find_request_channel();

                        if (req_ch >= 0) begin

                            current_ch = req_ch;

                            // ---------------------------------
                            // BREQ takes precedence.
                            // ---------------------------------

                            if (dmac.ext_dma_DMACBREQ[req_ch]) begin

                                req_count = cfg_burst[req_ch];

                                if (req_count > remaining[req_ch])
                                    req_count = remaining[req_ch];

                            end
                            else begin

                                req_count = 1;

                            end

                            transfer_total = req_count;
                            transfer_index = 0;

                            // ---------------------------------
                            // First AHB operation is always
                            // the source read.
                            // ---------------------------------

                            if (cfg_dir[req_ch] == 0) begin

                                // peripheral -> memory

                                ahb_addr_r  = cur_periph_addr[req_ch];
                                ahb_write_r = 1'b0;

                            end
                            else begin

                                // memory -> peripheral

                                ahb_addr_r  = cur_mem_addr[req_ch];
                                ahb_write_r = 1'b0;

                            end

                            // 16-bit
                            ahb_size_r = 3'b001;

                            if (req_count == 1)
                                ahb_burst_r = 3'b000;
                            else if (req_count == 4)
                                ahb_burst_r = 3'b011;
                            else if (req_count == 8)
                                ahb_burst_r = 3'b101;
                            else if (req_count == 16)
                                ahb_burst_r = 3'b111;
                            else
                                ahb_burst_r = 3'b001;

                            ahb_trans_r = 2'b10;

                            ahb_timeout_count = 0;

                            state = S_AHB_READ;

                        end

                    end

                end


                // =============================================
                // AHB read
                // =============================================

                S_AHB_READ:
                begin

                    if (!ahb.hready) begin

                        if (ahb_timeout_count >= AHB_TIMEOUT) begin

                            $display(
                                "%0t DMA BFM ERROR: AHB read timeout ch=%0d addr=%08x",
                                $time,
                                current_ch,
                                ahb_addr_r
                            );

                            error = 1'b1;
                            state = S_ERROR;

                        end
                        else begin

                            ahb_timeout_count =
                                ahb_timeout_count + 1;

                        end

                    end
                    else begin

                        ahb_timeout_count = 0;

                        if (ahb.hresp) begin

                            $display(
                                "%0t DMA BFM ERROR: AHB read response ERROR ch=%0d addr=%08x",
                                $time,
                                current_ch,
                                ahb_addr_r
                            );

                            error = 1'b1;
                            state = S_ERROR;

                        end
                        else begin

                            // ---------------------------------
                            // Save 16-bit returned data
                            // ---------------------------------

                            if (ahb_addr_r[1] == 1'b0)
                                burst_data[transfer_index] =
                                    ahb.hrdata[15:0];
                            else
                                burst_data[transfer_index] =
                                    ahb.hrdata[31:16];


                            // ---------------------------------
                            // More source reads?
                            // ---------------------------------

                            if ((transfer_index + 1) <
                                transfer_total) begin

                                transfer_index =
                                    transfer_index + 1;

                                // Each halfword = 2 bytes
                                if (cfg_dir[current_ch] == 0) begin

                                    if (cfg_periph_inc[current_ch])
                                        ahb_addr_r =
                                            cur_periph_addr[current_ch] +
                                            ((transfer_index + 1) * 2);
                                    else
                                        ahb_addr_r =
                                            cur_periph_addr[current_ch];

                                end
                                else begin

                                    if (cfg_mem_inc[current_ch])
                                        ahb_addr_r =
                                            cur_mem_addr[current_ch] +
                                            ((transfer_index + 1) * 2);
                                    else
                                        ahb_addr_r =
                                            cur_mem_addr[current_ch];

                                end

                                ahb_trans_r = 2'b11; // SEQ

                            end
                            else begin

                                // --------------------------------
                                // Source phase complete.
                                // Begin destination writes.
                                // --------------------------------

                                transfer_index = 0;

                                if (cfg_dir[current_ch] == 0) begin

                                    // peripheral -> memory

                                    ahb_addr_r =
                                        cur_mem_addr[current_ch];

                                    ahb_wdata_r =
                                        burst_data[0];

                                end
                                else begin

                                    // memory -> peripheral
                                    //
                                    // Need data from our memory model.
                                    //

                                    mem_read16(
                                        cur_mem_addr[current_ch],
                                        ahb_wdata_r[15:0]
                                    );

                                    ahb_addr_r =
                                        cur_periph_addr[current_ch];

                                end

                                ahb_write_r = 1'b1;
                                ahb_trans_r = 2'b10;

                                state = S_AHB_WRITE;

                            end

                        end

                    end

                end


                // =============================================
                // AHB write
                // =============================================

                S_AHB_WRITE:
                begin

                    if (!ahb.hready) begin

                        if (ahb_timeout_count >= AHB_TIMEOUT) begin

                            $display(
                                "%0t DMA BFM ERROR: AHB write timeout ch=%0d addr=%08x",
                                $time,
                                current_ch,
                                ahb_addr_r
                            );

                            error = 1'b1;
                            state = S_ERROR;

                        end
                        else begin

                            ahb_timeout_count =
                                ahb_timeout_count + 1;

                        end

                    end
                    else begin

                        ahb_timeout_count = 0;

                        if (ahb.hresp) begin

                            $display(
                                "%0t DMA BFM ERROR: AHB write response ERROR ch=%0d addr=%08x",
                                $time,
                                current_ch,
                                ahb_addr_r
                            );

                            error = 1'b1;
                            state = S_ERROR;

                        end
                        else begin

                            // ---------------------------------
                            // Peripheral -> memory:
                            // save transferred halfword.
                            // ---------------------------------

                            if (cfg_dir[current_ch] == 0) begin

                                mem_write16(
                                    cur_mem_addr[current_ch],
                                    ahb_wdata_r[15:0]
                                );

                            end


                            // ---------------------------------
                            // More destination writes?
                            // ---------------------------------

                            if ((transfer_index + 1) <
                                transfer_total) begin

                                transfer_index =
                                    transfer_index + 1;

                                // --------------------------------
                                // Next address
                                // --------------------------------

                                if (cfg_dir[current_ch] == 0) begin

                                    if (cfg_mem_inc[current_ch])
                                        ahb_addr_r =
                                            cur_mem_addr[current_ch] +
                                            ((transfer_index + 1) * 2);

                                    ahb_wdata_r =
                                        burst_data[transfer_index + 1];

                                end
                                else begin

                                    if (cfg_periph_inc[current_ch])
                                        ahb_addr_r =
                                            cur_periph_addr[current_ch] +
                                            ((transfer_index + 1) * 2);
                                    else
                                        ahb_addr_r =
                                            cur_periph_addr[current_ch];

                                    mem_read16(
                                        cur_mem_addr[current_ch] +
                                        ((transfer_index + 1) * 2),
                                        ahb_wdata_r[15:0]
                                    );

                                end

                                ahb_trans_r = 2'b11;

                            end
                            else begin

                                // --------------------------------
                                // Request completely serviced.
                                // --------------------------------

                                remaining[current_ch] =
                                    remaining[current_ch] -
                                    transfer_total;

                                if (cfg_mem_inc[current_ch])
                                    cur_mem_addr[current_ch] =
                                        cur_mem_addr[current_ch] +
                                        (transfer_total * 2);

                                if (cfg_periph_inc[current_ch])
                                    cur_periph_addr[current_ch] =
                                        cur_periph_addr[current_ch] +
                                        (transfer_total * 2);

                                // --------------------------------
                                // Acknowledge DMA request.
                                // --------------------------------

                                dmacclr_r[current_ch] = 1'b1;

                                ch_wait_clear[current_ch] = 1'b1;

                                ahb_trans_r = 2'b00;

                                state = S_CLEAR;

                            end

                        end

                    end

                end


                // =============================================
                // Wait for request to disappear after CLR.
                // =============================================

                S_CLEAR:
                begin

                    ahb_trans_r = 2'b00;

                    if (!dmac.ext_dma_DMACBREQ[current_ch] &&
                        !dmac.ext_dma_DMACSREQ[current_ch]) begin

                        dmacclr_r[current_ch] = 1'b0;

                        ch_wait_clear[current_ch] = 1'b0;

                        state = S_WAIT_REQ;

                    end

                end


                // =============================================
                S_FINISH:
                begin

                    ahb_trans_r = 2'b00;
                    dmacclr_r   = 3'b000;

                    busy = 1'b0;
                    done = 1'b1;

                    state = S_IDLE;

                end


                // =============================================
                S_ERROR:
                begin

                    ahb_trans_r = 2'b00;
                    dmacclr_r   = 3'b000;

                    busy  = 1'b0;
                    error = 1'b1;

                    state = S_ERROR;

                end


                default:
                    state = S_ERROR;

            endcase

        end

    end


    // =========================================================
    // Initial defaults
    // =========================================================

    integer k;

    initial begin

        cfg_dir[0] = 0;
        cfg_dir[1] = 0;
        cfg_dir[2] = 0;

        cfg_periph_addr[0] = 0;
        cfg_periph_addr[1] = 0;
        cfg_periph_addr[2] = 0;

        cfg_mem_addr[0] = 0;
        cfg_mem_addr[1] = 0;
        cfg_mem_addr[2] = 0;

        cfg_count[0] = 0;
        cfg_count[1] = 0;
        cfg_count[2] = 0;

        cfg_burst[0] = 4;
        cfg_burst[1] = 4;
        cfg_burst[2] = 4;

        cfg_periph_inc[0] = 0;
        cfg_periph_inc[1] = 0;
        cfg_periph_inc[2] = 0;

        cfg_mem_inc[0] = 1;
        cfg_mem_inc[1] = 1;
        cfg_mem_inc[2] = 1;

        for (k = 0; k < 3; k = k + 1) begin
            cur_periph_addr[k] = 0;
            cur_mem_addr[k]    = 0;
            remaining[k]       = 0;
            ch_active[k]       = 0;
            ch_wait_clear[k]   = 0;
        end

    end


endmodule