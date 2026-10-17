#include "Vpacker16_32_wrapper.h"
#include "sim_support.hpp"
#include <deque>
#include <optional>

int main(int argc, char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::Simulation<Vpacker16_32_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.valid=0; m.sel=0; m.data=0;
        sim.reset();
        std::vector<std::optional<uint32_t>> halves(m.channels);
        struct Word { uint32_t data, sel; };
        std::deque<Word> expected;
        uint64_t checked=0;
        auto tick=[&](bool valid,unsigned sel,uint32_t data) {
            m.valid=valid; m.sel=sel; m.data=data;
            if(valid) {
                if(halves[sel]) {
                    expected.push_back({(data<<m.half_bits)|*halves[sel],sel});
                    halves[sel].reset();
                } else halves[sel]=data;
            }
            sim.tick();
            if(m.packed_valid) {
                sim::require(!expected.empty(),"unexpected 32-bit word");
                auto word=expected.front(); expected.pop_front();
                sim::require(m.packed_data==word.data && m.packed_sel==word.sel,
                             "halfword order, data or camera mismatch");
                ++checked;
            }
        };
        const uint32_t mask=(uint32_t(1)<<m.half_bits)-1;
        for(uint32_t data=0;data<=mask;++data)
            for(unsigned cam=0;cam<m.channels;++cam) {
                tick(true,cam,data); tick(true,cam,mask^data);
                if(random.bounded(m.channels+1)==0) tick(false,cam,random.next()&mask);
            }
        for(unsigned phase=0;phase<m.channels+1;++phase) {
            for(unsigned cam=0;cam<m.channels;++cam) tick(true,cam,random.next()&mask);
            m.valid=0; sim.reset();
            sim::require(!m.packed_valid,"reset output valid");
            halves.assign(m.channels,{}); expected.clear();
            for(unsigned cam=0;cam<m.channels;++cam) {
                tick(true,cam,random.next()&mask);
                sim::require(!m.packed_valid,"old orphan halfword survived reset");
            }
            for(unsigned cam=m.channels;cam-->0;) tick(true,cam,random.next()&mask);
        }
        tick(false,0,0);
        sim::require(expected.empty(),"lost paired output");
        std::cout<<"PACKER16_32 PASS: "<<checked<<" words; exhaustive halves, interleaving, bubbles, orphan reset\n";
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
