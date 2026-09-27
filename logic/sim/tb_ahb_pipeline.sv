`timescale 1ns/1ps
module TB_AHB_PIPELINE;
    logic clk=0, nrst=0;
    always #3.125 clk=~clk;
    packed16_t word_in;
    ahb_master_if ahb();
    logic [2:0] ints, frames;
    AHB_MEM16_PIPELINE dut(.nRST(nrst),.SYSCLK(clk),.word_in(word_in),.ahb(ahb),.interrupts_out(ints),.frame_end_out(frames));
    integer sent[0:2], received[0:2], seed=4256, cycles=0, max_occupancy=0;
    integer boundary_stall_until=0;
    integer qcam[0:40000], qindex[0:40000], qwrite=0,qread=0;
    logic pending=0, hold_previous=0;
    logic [31:0] saved_addr,saved_data;
    logic [1:0] saved_trans;
    integer address_cam,address_index,data_cam,data_index,occupancy;
    logic ready=1;
    integer forced_ready=-1, last_completion_cycle=-1;
    logic check_cadence=0;
    assign ahb.hreadyout=ready;
    assign ahb.hresp=0;
    assign ahb.hrdata=0;
    function automatic [15:0] payload(input integer cam,idx);
        payload=(idx*17)^(cam*16'h5555);
    endfunction
    always @(negedge clk) begin
        cycles=cycles+1;
        ready = forced_ready >= 0 ? forced_ready != 0 :
                ((cycles<boundary_stall_until || (cycles>=1800 && cycles<2600)) ?
                 0 : (($urandom(seed)%4)!=0));
    end
    always @(posedge clk) if(nrst) begin
        if(hold_previous) begin
            if(ahb.haddr!==saved_addr || ahb.hwdata!==saved_data || ahb.htrans!==saved_trans)
                $fatal(1,"AHB fields changed through stall");
        end
        hold_previous=!ready && ahb.hsel;
        saved_addr=ahb.haddr; saved_data=ahb.hwdata; saved_trans=ahb.htrans;
        if(word_in.valid) begin
            qcam[qwrite]=word_in.sel; qindex[qwrite]=sent[word_in.sel];
            sent[word_in.sel]=sent[word_in.sel]+1;qwrite=qwrite+1;
        end
        if(ready) begin
            if(pending) begin
                // Releasing a stall may complete the two prefetched words on
                // consecutive clocks. The remaining backlog must sustain 1/2.
                if(check_cadence && qread >= 2 && cycles-last_completion_cycle != 2)
                    $fatal(1,"unstalled AHB cadence: %0d clocks",cycles-last_completion_cycle);
                last_completion_cycle=cycles;
                if(data_cam!=qcam[qread] || data_index!=qindex[qread]) $fatal(1,"global FIFO ordering");
                if(ahb.hwdata!=={payload(data_cam,data_index),payload(data_cam,data_index)})
                    $fatal(1,"payload mismatch camera=%0d index=%0d",data_cam,data_index);
                if(data_index!=received[data_cam]) $fatal(1,"address sequence");
                received[data_cam]=received[data_cam]+1;qread=qread+1;
            end
            pending=ahb.htrans[1];
            if(pending) begin
                address_index=(ahb.haddr-32'h20010000)>>1;
                data_cam=address_index/10500; data_index=received[data_cam];
                if(address_index!=data_cam*10500+(data_index%10500)) $fatal(1,"ring wrap address");
                if(ahb.hsize!==1 || ahb.hburst!==0 || !ahb.hwrite || !ahb.hsel) $fatal(1,"AHB controls");
            end
        end
        occupancy=qwrite-qread;
        if(occupancy>max_occupancy) max_occupancy=occupancy;
        #0.1;
        for(integer c=0;c<3;c=c+1) begin
            if(ints[c]!==((received[c]/700)%2)) $fatal(1,"chunk toggle cam=%0d",c);
            if(frames[c]!==((received[c]/997)%2)) $fatal(1,"frame toggle cam=%0d",c);
        end
    end
    initial begin
        word_in='0;
        for(integer c=0;c<3;c=c+1) begin sent[c]=0;received[c]=0;end
        repeat(5) @(negedge clk);nrst=1;
        // Back-to-back same-camera words exercise consecutive reservations.
        for(integer c=0;c<3;c=c+1)
            for(integer i=0;i<16;i=i+1) begin
                @(negedge clk);word_in.valid=1;word_in.sel=c;
                word_in.d=payload(c,i);word_in.frame_end=0;
            end
        @(negedge clk);word_in.valid=0;
        for(integer i=16;i<11000;i=i+1) begin
            // Hold completion while the chunk/frame-ending words are accepted.
            // The scoreboard checks that precomputed flags do not publish early.
            if(i==699 || i==996) boundary_stall_until=cycles+30;
            for(integer c=0;c<3;c=c+1) begin
                @(negedge clk);word_in.valid=1; word_in.sel=c;
                word_in.d=payload(c,i);word_in.frame_end=((i+1)%997)==0;
            end
            @(negedge clk);word_in.valid=0;
            repeat((i%7==6)?8:7) @(negedge clk);
        end
        repeat(3000) @(negedge clk);
        if(qread!=33000 || pending) $fatal(1,"did not drain %0d",qread);
        $display("TB_AHB_PIPELINE PASS: 11000 words/camera, ring wraps, stalls, max occupancy=%0d",max_occupancy);
        // Queue work under a stall, then reset before it can complete.
        boundary_stall_until=cycles+100;
        for(integer c=0;c<3;c=c+1) begin
            @(negedge clk);word_in.valid=1;word_in.sel=c;
            word_in.d=payload(c,11000);word_in.frame_end=1;
        end
        @(negedge clk);word_in.valid=0;
        repeat(10) @(negedge clk);
        nrst=0;word_in.valid=0; repeat(5) @(negedge clk);
        if(ints!==0 || frames!==0 || dut.wr_ptr!==0 || dut.rd_ptr!==0 || dut.enqueue_valid!==0)
            $fatal(1,"reset");
        qwrite=0;qread=0;pending=0;hold_previous=0;
        for(integer c=0;c<3;c=c+1) begin sent[c]=0;received[c]=0;end
        boundary_stall_until=0;forced_ready=0;nrst=1;
        for(integer i=0;i<32;i=i+1) begin
            @(negedge clk);word_in.valid=1;word_in.sel=0;
            word_in.d=payload(0,i);word_in.frame_end=0;
        end
        @(negedge clk);word_in.valid=0;
        repeat(10) @(negedge clk);
        check_cadence=1;last_completion_cycle=-1;forced_ready=1;
        repeat(200) @(negedge clk);
        if(qread!=32 || pending) $fatal(1,"reset recovery did not drain");
        $display("TB_AHB_PIPELINE RESET PASS: stalled queued/in-flight discard and fresh ring restart");
        $display("TB_AHB_PIPELINE CADENCE PASS: one word per two clocks after stalled backlog release");
        $finish;
    end
endmodule
