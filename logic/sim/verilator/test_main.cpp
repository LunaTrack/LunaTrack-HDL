#include "Vmain_wrapper.h"
#include "codec_reference.hpp"
#include "bus_scoreboard.hpp"
#include <array>
#include <deque>
#include <optional>

struct Driver {
    enum State { Startup,Vsync,Pixels,Blank,Done } state=Startup;
    unsigned wait=0,x=0,y=0,frame=0;
    std::vector<std::vector<uint8_t>> images;
    // One line of one frame with fault_delta extra (or missing) PCLK edges.
    int fault_frame=-1,fault_row=-1,fault_delta=0;
    unsigned line_length(unsigned frame_size) const {
        const bool faulty=int(frame)==fault_frame && int(y)==fault_row;
        return unsigned(int(frame_size)+(faulty ? fault_delta : 0));
    }
    void falling(Vmain_wrapper& m,unsigned c) {
        const unsigned bit=1U<<c;
        auto pixel=[&] { m.hs|=bit; m.camera_data[c]=images[frame][y*m.frame_size+std::min(x,m.frame_size-1)]; };
        switch(state) {
        case Startup:
            if(--wait==0) { m.vs|=bit; state=Vsync; wait=m.channels+m.word_bytes; }
            break;
        case Vsync:
            if(--wait==0) { m.vs&=~bit; x=y=0; state=Pixels; pixel(); }
            break;
        case Pixels:
            if(++x<line_length(m.frame_size)) pixel();
            else { m.hs&=~bit; state=Blank; wait=m.channels+1; }
            break;
        case Blank:
            if(--wait==0) {
                if(++y<m.frame_size) { x=0; state=Pixels; pixel(); }
                else if(++frame<images.size()) { m.vs|=bit; state=Vsync; wait=m.channels+m.word_bytes; }
                else state=Done;
            }
            break;
        case Done: break;
        }
    }
};

int main(int argc,char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::require(options.camera_clock_mhz>0,"camera clock is required");
        sim::Simulation<Vmain_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.clk=0; m.nrst=0; m.capture_ctrl=0; m.camera_mask=0; m.ready=1; m.pc=m.vs=m.hs=0;
        sim.eval();
        for(unsigned c=0;c<m.channels;++c) m.camera_data[c]=0;
        sim.reset();
        std::vector<std::vector<uint32_t>> photos(m.channels);
        const std::array<std::string,3> names={"left_eye","right_eye","lower_face"};
        unsigned photo_count=0;
        if(!options.fixture_dir.empty()) for(unsigned c=0;c<m.channels;++c) {
            auto path=std::filesystem::path(options.fixture_dir)/(names.at(c)+".hex");
            photos[c]=sim::load_hex(path.string());
            if(photos[c].size()!=size_t(m.frame_size)*m.frame_size) photos[c].clear();
            else {
                for(auto pixel:photos[c]) sim::require(pixel<(1U<<m.pixel_bits),"image pixel outside DVP range");
                ++photo_count;
            }
        }
        BusScoreboard bus(m);
        struct Expected { int q; bool end,bad; };
        std::vector<std::deque<Expected>> residuals(m.channels);
        std::vector<Driver> cameras(m.channels);
        const uint64_t sys_half=500000/options.main_clock_mhz;
        const uint64_t cam_half=uint64_t(500000/options.camera_clock_mhz);
        uint64_t next_sys=sim.context.time()+sys_half;
        std::vector<uint64_t> next_cam(m.channels);
        for(unsigned c=0;c<m.channels;++c) next_cam[c]=sim.context.time()+cam_half+c*options.phase*cam_half/m.channels;
        uint64_t checked=0,early_pixels=0;
        auto event=[&](bool drive) {
            uint64_t next=std::min(next_sys,*std::min_element(next_cam.begin(),next_cam.end()));
            sim.advance_to(next);
            const bool sys_event=next==next_sys, rising=sys_event && !m.clk;
            if(rising && m.capture_ctrl) bus.observe(m);
            for(unsigned c=0;c<m.channels;++c) if(next_cam[c]==next) {
                m.pc^=1U<<c;
                if(!(m.pc&(1U<<c)) && drive) cameras[c].falling(m,c);
                next_cam[c]+=cam_half;
            }
            if(sys_event) { m.clk^=1; next_sys+=sys_half; }
            sim.eval();
            if(rising && m.capture_ctrl && m.residual_valid) {
                auto& queue=residuals.at(m.residual_sel);
                sim::require(!queue.empty(),"unexpected MAIN residual");
                auto value=queue.front(); queue.pop_front();
                sim::require(value.q==int32_t(m.residual_q) && value.end==bool(m.residual_end),
                             "MAIN DPCM residual/frame metadata mismatch");
                sim::require(!value.end || value.bad==bool(m.residual_bad),
                             "MAIN bad-frame flag mismatch at frame end");
                ++checked; if(!m.capture_status) ++early_pixels;
            }
            if(rising) { m.ready=random.bounded(m.word_bytes+1)!=0; sim.eval(); }
            sim::require(!m.overflow,"MAIN workload overflow");
        };
        auto prepare=[&](unsigned epoch) {
            bus.reset();
            for(auto& q:residuals) q.clear();
            for(unsigned c=0;c<m.channels;++c) {
                cameras[c]=Driver{};
                cameras[c].wait=m.channels+m.word_bytes+c*options.phase*(m.channels+1);
                // Complete epoch: camera 0 gets a long line in frame 0, camera 1 a short
                // line in frame 1; the next frame of each must be clean again.
                if(epoch==1 && c<2) {
                    cameras[c].fault_frame=int(c);
                    cameras[c].fault_row=int(10+10*c);
                    cameras[c].fault_delta=c==0 ? 1 : -1;
                }
                codec::Bitpacker stream(m.half_bits);
                std::optional<uint32_t> half;
                auto append=[&](codec::Codeword code) {
                    for(auto word:stream.accept(code)) {
                        if(half) { bus.enqueue(c,(uint32_t(word.data)<<m.half_bits)|*half); half.reset(); }
                        else half=word.data;
                    }
                };
                // Multiple frames intentionally share the bit and halfword contexts.
                for(unsigned frame=0;frame<2;++frame) {
                    const Driver& camera=cameras[c];
                    const bool bad=int(frame)==camera.fault_frame;
                    const bool short_row=bad && camera.fault_delta<0;
                    std::vector<uint8_t> image(m.frame_size*m.frame_size);
                    std::vector<int> line(m.frame_size);
                    int a=0,previous_b=0;
                    for(unsigned y=0;y<m.frame_size;++y)
                        for(unsigned x=0;x<m.frame_size;++x) {
                            const unsigned index=y*m.frame_size+x;
                            image[index]=photos[c].empty()
                                ? uint8_t(x+2*y+c*17+epoch*31+frame*11+random.bounded(m.near_value+1))
                                : uint8_t(photos[c][index] ^ (epoch==0 ? (1U<<m.pixel_bits)-1 : 0));
                            // A short line never delivers its last pixel: no residual, and the
                            // line buffer keeps the previous row's value at that column.
                            if(short_row && int(y)==camera.fault_row && x+1==m.frame_size) continue;
                            int b=line[x];
                            int prediction=codec::med(a,b,previous_b,x==0,y==0);
                            auto value=codec::quantize(image[index],prediction);
                            line[x]=a=value.reconstructed; previous_b=b;
                            bool end=index+1==image.size();
                            residuals[c].push_back({value.q,end,end && bad});
                            append(codec::rice(value.q,m.sq_size,m.rice_k,c,true,m.half_bits));
                            if(end) {
                                append({0,m.half_bits,true,c});
                                if(bad) append({0,m.half_bits,true,c});
                                append({1,m.half_bits,true,c});
                            }
                        }
                    cameras[c].images.push_back(std::move(image));
                }
            }
        };
        auto stop=[&] {
            m.capture_ctrl=0; m.hs=m.vs=0; sim.eval(); bus.reset();
            bool resetting=false;
            for(unsigned i=0;i<m.fifo_capacity*m.channels* m.frame_size;++i) {
                event(false); resetting|=!m.pipeline_nrst;
                if(resetting && m.pipeline_nrst && !m.capture_status && !m.active) {
                    sim::require(!m.req,"STOP must establish zero request baseline"); return;
                }
            }
            sim::require(false,"MAIN STOP acknowledgment timeout");
        };
        // Dirty partial frame before a lifecycle reset, followed by a complete epoch.
        prepare(0); m.capture_ctrl=1;
        while(checked<m.frame_size*m.channels || !m.capture_status) event(true);
        stop();
        prepare(1); m.capture_ctrl=1;
        const uint64_t bound=uint64_t(m.frame_size)*m.frame_size*m.channels*cam_half*(m.channels+1)/sys_half;
        bool done=false;
        for(uint64_t i=0;i<bound;++i) {
            event(true);
            done=std::all_of(cameras.begin(),cameras.end(),[](auto& c){return c.state==Driver::Done;})
                 && bus.empty() && std::all_of(residuals.begin(),residuals.end(),[](auto& q){return q.empty();});
            if(done) break;
        }
        sim::require(done,"MAIN lost pixels, stream words or bus writes");
        for(unsigned i=0;i<m.fifo_capacity;++i) event(false);
        bus.check_drained(m);
        sim::require(m.capture_status,"MAIN start acknowledgment never completed");
        stop();
        std::cout<<"MAIN PASS: "<<checked<<" residuals, "<<bus.writes<<" writes; frame="<<m.frame_size
                 <<", NEAR="<<m.near_value<<", K="<<m.rice_k<<", phase="<<options.phase
                 <<", photos="<<photo_count<<", pre-status residuals="<<early_pixels
                 <<"; generated wrapper, continuous frames, long/short line flags, stalls, dirty restart\n";
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
