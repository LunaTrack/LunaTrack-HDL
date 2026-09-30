`timescale 1ns/1ps
module TB_MAIN_PIPELINE;
    // 0: staggered, 1: aligned, 2: near-wrap phases compress arbiter spacing.
    parameter integer ALIGNED=0;
    parameter integer SYSCLK_MHZ=160;
    logic clk=0,nrst=0;
    always #(500.0/SYSCLK_MHZ) clk=~clk;
    logic [7:0] d[0:2];
    logic [2:0] pc=0,vs=7,hs=0;
    wire [7:0] camera_bus[0:2];
    wire [2:0] pclk_bus=pc, vsync_bus=vs, hsync_bus=hs;
    for(genvar i=0;i<3;i=i+1) assign camera_bus[i]=d[i];
    logic stabilized=0;
    wire [2:0] ints,frames;
    wire hsel,hready,hwrite;
    wire [1:0] htrans;
    wire [2:0] hsize,hburst;
    wire [31:0] haddr,hwdata;
    logic ready=1;
    MAIN dut(
        .dvp0_d0(camera_bus[0][0]),
        .dvp0_d1(camera_bus[0][1]),
        .dvp0_d2(camera_bus[0][2]),
        .dvp0_d3(camera_bus[0][3]),
        .dvp0_d4(camera_bus[0][4]),
        .dvp0_d5(camera_bus[0][5]),
        .dvp0_d6(camera_bus[0][6]),
        .dvp0_d7(camera_bus[0][7]),
        .dvp0_pclk(pclk_bus[0]),
        .dvp0_vsync(vsync_bus[0]),
        .dvp0_hsync(hsync_bus[0]),
        .cambuf_int0_in(ints[0]),
        .cam_frame_end0_in(frames[0]),
        .dvp1_d0(camera_bus[1][0]),
        .dvp1_d1(camera_bus[1][1]),
        .dvp1_d2(camera_bus[1][2]),
        .dvp1_d3(camera_bus[1][3]),
        .dvp1_d4(camera_bus[1][4]),
        .dvp1_d5(camera_bus[1][5]),
        .dvp1_d6(camera_bus[1][6]),
        .dvp1_d7(camera_bus[1][7]),
        .dvp1_pclk(pclk_bus[1]),
        .dvp1_vsync(vsync_bus[1]),
        .dvp1_hsync(hsync_bus[1]),
        .cambuf_int1_in(ints[1]),
        .cam_frame_end1_in(frames[1]),
        .dvp2_d0(camera_bus[2][0]),
        .dvp2_d1(camera_bus[2][1]),
        .dvp2_d2(camera_bus[2][2]),
        .dvp2_d3(camera_bus[2][3]),
        .dvp2_d4(camera_bus[2][4]),
        .dvp2_d5(camera_bus[2][5]),
        .dvp2_d6(camera_bus[2][6]),
        .dvp2_d7(camera_bus[2][7]),
        .dvp2_pclk(pclk_bus[2]),
        .dvp2_vsync(vsync_bus[2]),
        .dvp2_hsync(hsync_bus[2]),
        .cambuf_int2_in(ints[2]),
        .cam_frame_end2_in(frames[2]),
        .cam_stabilized_out_data(stabilized),
        .cam_stabilized_out_en(1'b1),
        .sys_clock(clk),
        .resetn(nrst),
        .slave_ahb_hsel(hsel),
        .slave_ahb_hready(hready),
        .slave_ahb_hwrite(hwrite),
        .slave_ahb_htrans(htrans),
        .slave_ahb_hsize(hsize),
        .slave_ahb_hburst(hburst),
        .slave_ahb_haddr(haddr),
        .slave_ahb_hwdata(hwdata),
        .slave_ahb_hreadyout(ready),
        .slave_ahb_hresp(1'b0),
        .slave_ahb_hrdata(32'b0) );
    always #(500.0/14.0) pc[0]=~pc[0];
    initial begin #(ALIGNED==2?70.2:ALIGNED?0:13.2); forever #(500.0/14.0) pc[1]=~pc[1]; end
    initial begin #(ALIGNED==2?70.0:ALIGNED?0:26.1); forever #(500.0/14.0) pc[2]=~pc[2]; end
    logic [7:0] image[0:150527];
    logic [6:0] golden_res[0:150527];
    logic [15:0] golden_word[0:49151];
    logic [31:0] counts[0:2];
    integer received[0:2], residues[0:2];
    integer seed=4259,cycles=0,max_occupancy=0, produced=0,completed=0;
    integer read_cycle[0:2][0:1], max_lbuf_latency=0;
    integer read_head[0:2], read_tail[0:2], read_count[0:2];
    integer last_read_cycle[0:2], min_read_spacing=1000000;
    integer cdc_cycle[0:2], read_cdc_cycle[0:2][0:1];
    integer max_live_latency=0, max_cdc_writeback=0, min_cdc_spacing=1000000;
    logic [7:0] read_x[0:2][0:1];
    logic [2:0] read_active=0;
    logic [2:0] live_active=0, cdc_seen=0, context_pending=0;
    logic [2:0] cdc_load;
    wire live_use=dut.dpcm.med_valid;
    wire [1:0] live_sel=dut.dpcm.sel2;
    wire context_commit=dut.dpcm.dpcm_valid;
    wire [1:0] commit_sel=dut.dpcm.sel3;
    wire med_sample=dut.dpcm.lbuf_valid;
    wire [1:0] med_sel=dut.dpcm.sel1;
    // CDC payload capture occurs at this edge, before its NBA slot update.
    for(genvar i=0;i<3;i=i+1) begin : watch_cdc
        pixel_t slot_pixel;
        assign slot_pixel=dut.dpcm.cdc_instances[i].cdc.pixel_sync;
        assign cdc_load[i]=slot_pixel.req_valid !=
                           dut.dpcm.cdc_instances[i].cdc.req_ff2;
    end
    logic pending=0,hold_previous=0;
    logic [31:0] saved_addr,saved_data;
    logic [1:0] saved_trans;
    logic [2:0] saved_size;
    integer data_cam,data_index,off,data_size;
    res_t observed_res;
    packed16_t observed_word;
    assign observed_res=dut.residual;
    assign observed_word=dut.packed_word;
    reg [2047:0] dir,path;
    always @(negedge clk) begin
        cycles=cycles+1;
        ready=(cycles>=15000 && cycles<15064)?0:(($urandom(seed)%4)!=0);
    end
    always @(posedge clk) if(nrst) begin
        // MED needs the preceding reconstruction before its input FF samples.
        // A matching same-edge commit is safe only through the explicit bypass.
        if(med_sample) begin
            if(context_pending[med_sel]) begin
                if(!context_commit || commit_sel!=med_sel ||
                   dut.dpcm.med_predictor.a!==dut.dpcm.x_recon)
                    $fatal(1,"MED sampled stale previous-pixel context");
            end
            context_pending[med_sel]=1;
        end
        // If old and new context work share an edge, retire the old work but
        // retain ownership of the newly sampled pixel for its later commit.
        if(context_commit && !(med_sample && med_sel==commit_sel))
            context_pending[commit_sel]=0;
        // Quantization samples the final live data/X/frame_end fields here.
        // Consumption on the same edge as a new CDC capture reads the old slot.
        if(live_use) begin
            if(!live_active[live_sel]) $fatal(1,"DPCM consumed an unowned live pixel");
            if(cycles-cdc_cycle[live_sel]>11) $fatal(1,"CDC-to-last-live-use exceeded 11 clocks");
            if(cycles-cdc_cycle[live_sel]>max_live_latency)
                max_live_latency=cycles-cdc_cycle[live_sel];
            live_active[live_sel]=0;
        end
        for(integer cam=0;cam<3;cam=cam+1) if(cdc_load[cam]) begin
            if(live_active[cam]) $fatal(1,"CDC overwrote a pixel still in use");
            if(cdc_seen[cam]) begin
                if(cycles-cdc_cycle[cam]<11) $fatal(1,"Camera violated 11-clock CDC spacing");
                if(cycles-cdc_cycle[cam]<min_cdc_spacing)
                    min_cdc_spacing=cycles-cdc_cycle[cam];
            end
            cdc_seen[cam]=1;
            cdc_cycle[cam]=cycles;
            live_active[cam]=1;
        end
        // Observe the actual synchronous RAM port edges, not stage-valid names.
        // Track up to two outstanding reads per camera. Arbitration can
        // compress the 11-clock CDC spacing to 9 clocks; adjacent-column RAM
        // accesses can overlap while MED's actual A dependency uses bypass.
        if(dut.line_write.rw_en) begin
            if(dut.line_write.addr[9:8]>2) $fatal(1,"linebuf write tag");
            if(!read_active[dut.line_write.addr[9:8]] ||
               read_x[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]]!==dut.line_write.addr[7:0])
                $fatal(1,"linebuf writeback did not match read");
            if(cycles-read_cycle[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]]>11)
                $fatal(1,"linebuf read-to-writeback exceeded 11 clocks");
            if(cycles-read_cycle[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]]>max_lbuf_latency)
                max_lbuf_latency=cycles-read_cycle[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]];
            if(cycles-read_cdc_cycle[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]]>max_cdc_writeback)
                max_cdc_writeback=cycles-read_cdc_cycle[dut.line_write.addr[9:8]][read_head[dut.line_write.addr[9:8]]];
            read_head[dut.line_write.addr[9:8]]=1-read_head[dut.line_write.addr[9:8]];
            read_count[dut.line_write.addr[9:8]]=read_count[dut.line_write.addr[9:8]]-1;
            read_active[dut.line_write.addr[9:8]]=read_count[dut.line_write.addr[9:8]]!=0;
        end
        if(dut.line_read.rw_en) begin
            if(dut.line_read.addr[9:8]>2) $fatal(1,"linebuf read tag");
            if(dut.line_write.rw_en && dut.line_read.addr===dut.line_write.addr)
                $fatal(1,"linebuf same-address read/write collision");
            if(read_count[dut.line_read.addr[9:8]]>=2) $fatal(1,"linebuf too many outstanding reads");
            if(read_active[dut.line_read.addr[9:8]] &&
               read_x[dut.line_read.addr[9:8]][read_head[dut.line_read.addr[9:8]]]===dut.line_read.addr[7:0])
                $fatal(1,"linebuf re-read before matching writeback");
            if(last_read_cycle[dut.line_read.addr[9:8]]>=0 &&
               cycles-last_read_cycle[dut.line_read.addr[9:8]]<min_read_spacing)
                min_read_spacing=cycles-last_read_cycle[dut.line_read.addr[9:8]];
            last_read_cycle[dut.line_read.addr[9:8]]=cycles;
            read_active[dut.line_read.addr[9:8]]=1;
            read_cycle[dut.line_read.addr[9:8]][read_tail[dut.line_read.addr[9:8]]]=cycles;
            read_cdc_cycle[dut.line_read.addr[9:8]][read_tail[dut.line_read.addr[9:8]]]=cdc_cycle[dut.line_read.addr[9:8]];
            read_x[dut.line_read.addr[9:8]][read_tail[dut.line_read.addr[9:8]]]=dut.line_read.addr[7:0];
            read_tail[dut.line_read.addr[9:8]]=1-read_tail[dut.line_read.addr[9:8]];
            read_count[dut.line_read.addr[9:8]]=read_count[dut.line_read.addr[9:8]]+1;
        end
        if(observed_res.valid) begin
            if(observed_res.res_q!==golden_res[observed_res.sel*50176+residues[observed_res.sel]%50176])
                $fatal(1,"residual cam=%0d idx=%0d actual=%0d expected=%0d",observed_res.sel,residues[observed_res.sel],observed_res.res_q,$signed(golden_res[observed_res.sel*50176+residues[observed_res.sel]%50176]));
            if(observed_res.frame_end!==((residues[observed_res.sel]%50176)==50175)) $fatal(1,"residual frame marker");
            residues[observed_res.sel]=residues[observed_res.sel]+1;
        end
        if(observed_word.valid) produced=produced+1;
        if(hold_previous && (haddr!==saved_addr || hwdata!==saved_data || htrans!==saved_trans ||
                             hsize!==saved_size)) $fatal(1,"MAIN stall hold");
        hold_previous=!ready && hsel;saved_addr=haddr;saved_data=hwdata;saved_trans=htrans;saved_size=hsize;
        if(ready) begin
            if(pending) begin
                if(data_index!=received[data_cam]%10500)
                    $fatal(1,"packed address sequence cam=%0d idx=%0d expected=%0d",data_cam,data_index,received[data_cam]%10500);
                if(data_size==2) begin
                    if(hwdata!=={golden_word[data_cam*16384+(received[data_cam]+1)%counts[data_cam]],
                                 golden_word[data_cam*16384+received[data_cam]%counts[data_cam]]})
                        $fatal(1,"32-bit packed output cam=%0d idx=%0d actual=%h",data_cam,received[data_cam],hwdata);
                    received[data_cam]=received[data_cam]+2;completed=completed+2;
                end else begin
                    if(off[0]==0) begin
                        if(hwdata[15:0]!==golden_word[data_cam*16384+received[data_cam]%counts[data_cam]])
                            $fatal(1,"low halfword output cam=%0d idx=%0d actual=%h",data_cam,received[data_cam],hwdata[15:0]);
                    end else begin
                        if(hwdata[31:16]!==golden_word[data_cam*16384+received[data_cam]%counts[data_cam]])
                            $fatal(1,"high halfword output cam=%0d idx=%0d actual=%h",data_cam,received[data_cam],hwdata[31:16]);
                    end
                    received[data_cam]=received[data_cam]+1;completed=completed+1;
                end
            end
            pending=htrans[1];
            if(pending) begin
                off=(haddr-32'h20010000)>>1;data_cam=off/10500;
                data_index=off-data_cam*10500;
                if(data_cam>2 || data_index!=(received[data_cam]%10500)) $fatal(1,"MAIN address sequence");
                if((hsize!==1 && hsize!==2) || hburst!==0 || !hwrite || !hsel)
                    $fatal(1,"MAIN AHB controls");
                if(hsize===2 && off[0]!=0) $fatal(1,"MAIN unaligned 32-bit address");
                data_size=hsize===2 ? 2 : 1;
            end
        end
        if(produced-completed>max_occupancy) max_occupancy=produced-completed;
        #0.1;
        for(integer c=0;c<3;c=c+1) begin
            if(ints[c]!==((received[c]/700)%2)) $fatal(1,"MAIN chunk interrupt");
            if(frames[c]!==((received[c]/counts[c])%2)) $fatal(1,"MAIN frame interrupt");
        end
    end
    task automatic send_camera(input integer cam);
        repeat(12) @(negedge pc[cam]);
        for(integer frame=0;frame<2;frame=frame+1) begin
            vs[cam]=1; repeat(6) @(negedge pc[cam]);vs[cam]=0;
            for(integer row=0;row<224;row=row+1) begin
                for(integer col=0;col<224;col=col+1) begin
                    hs[cam]=1;d[cam]=image[cam*50176+row*224+col]; @(negedge pc[cam]);
                end
                hs[cam]=0;repeat(4) @(negedge pc[cam]);
            end
        end
    endtask
    initial begin
        dir="logic/build/sim/pipeline3";
        if($value$plusargs("FIXTURE_DIR=%s",dir)) begin end
        $sformat(path,"%0s/counts.hex",dir);$readmemh(path,counts);
        $sformat(path,"%0s/image0.hex",dir);$readmemh(path,image,0,50175);
        $sformat(path,"%0s/res0.hex",dir);$readmemh(path,golden_res,0,50175);
        $sformat(path,"%0s/words0.hex",dir);$readmemh(path,golden_word,0,0+counts[0]-1);
        $sformat(path,"%0s/image1.hex",dir);$readmemh(path,image,50176,100351);
        $sformat(path,"%0s/res1.hex",dir);$readmemh(path,golden_res,50176,100351);
        $sformat(path,"%0s/words1.hex",dir);$readmemh(path,golden_word,16384,16384+counts[1]-1);
        $sformat(path,"%0s/image2.hex",dir);$readmemh(path,image,100352,150527);
        $sformat(path,"%0s/res2.hex",dir);$readmemh(path,golden_res,100352,150527);
        $sformat(path,"%0s/words2.hex",dir);$readmemh(path,golden_word,32768,32768+counts[2]-1);
        for(integer c=0;c<3;c=c+1) begin
            received[c]=0;residues[c]=0;d[c]=0;
            read_head[c]=0;read_tail[c]=0;read_count[c]=0;last_read_cycle[c]=-1;
        end
        // All staggered PCLK domains must observe reset before release, even
        // when SYSCLK is raised and ten system clocks become less than a PCLK.
        repeat(4) @(negedge pc[0]);
        @(negedge clk);nrst=1;stabilized=1;
        fork send_camera(0);send_camera(1);send_camera(2); join
        repeat(5000) @(negedge clk);
        for(integer c=0;c<3;c=c+1)
            if(received[c]!=2*counts[c] || residues[c]!=100352) $fatal(1,"MAIN missing data camera=%0d words=%0d residuals=%0d",c,received[c],residues[c]);
        if(pending || produced!=completed) $fatal(1,"MAIN did not drain");
        if(read_active!=0) $fatal(1,"MAIN linebuf did not drain");
        if(live_active!=0 || context_pending!=0) $fatal(1,"MAIN pixel contexts did not drain");
        $display("TB_MAIN_PIPELINE PASS: aligned=%0d SYSCLK=%0d/PCLK=14 MHz, 2 frames/camera, words=%0d/%0d/%0d, max occupancy=%0d",ALIGNED,SYSCLK_MHZ,received[0],received[1],received[2],max_occupancy);
        $display("Linebuf physical read-to-writeback: max %0d clocks (limit 11)",max_lbuf_latency);
        $display("Linebuf minimum same-camera read spacing: %0d clocks",min_read_spacing);
        $display("CDC: min spacing %0d, max last-live-use %0d, max physical writeback %0d clocks",min_cdc_spacing,max_live_latency,max_cdc_writeback);
        $finish;
    end
endmodule
