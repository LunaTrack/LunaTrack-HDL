#include "Vlifecycle_wrapper.h"
#include "sim_support.hpp"

int main(int argc,char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::Simulation<Vlifecycle_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.clk=0; m.nrst=0; m.capture_ctrl=0; m.camera_mask=0; m.pc=0; m.vs=0; m.hs=0;
        sim.eval();
        for(unsigned c=0;c<m.channels;++c) m.data[c]=0;
        sim.reset();
        const unsigned all=(1U<<m.channels)-1;
        auto clocks=[&](unsigned mask) {
            m.pc=0; sim.eval(); sim.tick();
            m.pc=mask; sim.eval(); sim.tick();
            m.pc=0; sim.eval();
        };
        auto settle=[&] { for(unsigned i=0;i<m.frame_size;++i) clocks(all); };
        settle();
        sim::require(!m.capture_status && !m.capture_gate && m.pipeline_nrst,"initial stopped state");
        for(unsigned epoch=0;epoch<m.channels+1;++epoch) {
            m.capture_ctrl=1; settle();
            sim::require(m.capture_gate==all && m.pipeline_nrst && !m.capture_status && !m.active,
                         "start must await VSYNC");
            for(unsigned c=0;c<m.channels;++c) {
                m.vs=1U<<c; settle(); m.vs=0;
                sim::require(m.active==((1U<<(c+1))-1),"staggered camera acknowledgment");
                sim::require(bool(m.capture_status)==(c+1==m.channels),"premature start acknowledgment");
            }
            for(unsigned c=0;c<m.channels;++c)
                for(unsigned y=0;y<m.frame_size;++y) {
                    for(unsigned x=0;x<m.frame_size;++x) {
                        m.hs=1U<<c; m.data[c]=random.next();
                        const auto before=m.req;
                        clocks(all);
                        sim::require((m.req^before)==(1U<<c),"lost, duplicate or wrong-camera pixel");
                        sim::require(m.pixel_data[c]==m.data[c] && m.pixel_x[c]==x,
                                     "pixel data/coordinate mismatch");
                        sim::require(bool(m.pixel_first_row&(1U<<c))==(y==0),"first-row metadata");
                        sim::require(bool(m.pixel_end&(1U<<c))==(x+1==m.frame_size && y+1==m.frame_size),"frame-end metadata");
                    }
                    // HS falling edge ends the row; DVP increments y on it. Also covers the final row.
                    m.hs=0; clocks(all);
                }
            m.hs=0; m.capture_ctrl=0;
            sim.tick();
            sim::require(!m.pipeline_nrst && !m.capture_gate && m.capture_status,"STOP must reset immediately and keep status high");
            for(unsigned c=0;c<m.channels;++c) {
                for(unsigned i=0;i<m.frame_size;++i) clocks(1U<<c);
                sim::require(!(m.active&(1U<<c)) && !(m.req&(1U<<c)),"STOP camera/toggle baseline");
                if(c+1<m.channels) sim::require(!m.pipeline_nrst && m.capture_status,"STOP completed before last camera");
            }
            settle();
            sim::require(m.pipeline_nrst && !m.capture_status && !m.active && !m.req,"STOP acknowledgment and reset release");
        }
        // A masked camera gets no gate, is not waited for at the start and does
        // not hold the stop. Masking a camera that never armed while STARTING
        // completes the start at once.
        for(unsigned masked=0;masked<m.channels;++masked) {
            const unsigned bit=1U<<masked, others=all&~bit;
            m.camera_mask=bit; settle();
            m.capture_ctrl=1; settle();
            sim::require(m.capture_gate==others,"masked camera must not get the gate");
            m.vs=all; settle(); m.vs=0;
            sim::require(m.active==others && m.capture_status,"start must not wait for the masked camera");
            m.hs=all; clocks(all); m.hs=0; clocks(all);
            sim::require(!(m.req&bit),"masked camera must not deliver pixels");
            m.capture_ctrl=0; settle();
            sim::require(m.pipeline_nrst && !m.capture_status && !m.active,"stop with a masked camera");

            // The same camera silent (no VSYNC) and masked only while STARTING.
            m.camera_mask=0; settle();
            m.capture_ctrl=1; settle();
            m.vs=others; settle(); m.vs=0;
            sim::require(m.active==others && !m.capture_status,"silent camera must hold the start");
            m.camera_mask=bit; settle();
            sim::require(m.capture_status && m.capture_gate==others,"masking the silent camera completes the start");
            m.capture_ctrl=0; settle();
            sim::require(m.pipeline_nrst && !m.capture_status && !m.active,"stop after masking");
            m.camera_mask=0; settle();
        }

        m.capture_ctrl=1; m.vs=all; settle();
        m.nrst=0; sim.eval();
        sim::require(!m.capture_gate && !m.capture_status && !m.pipeline_nrst && !m.active && !m.req,"asynchronous system reset");
        std::cout<<"LIFECYCLE PASS: staggered start/stop, full pixel metadata, zero toggle baseline, camera mask, restart and system reset\n";
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
