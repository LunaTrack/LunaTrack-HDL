#include "Vag32_wrapper.h"
#include "bus_scoreboard.hpp"

int main(int argc,char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::Simulation<Vag32_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.clk=0; m.nrst=0; m.word_valid=0; m.word_sel=0; m.word_data=0; m.debug_sram_address=0;
        sim.eval();
        for(unsigned i=0;i<m.sram_words && !m.sdk_resetn;++i) sim.tick();
        sim::require(m.sdk_resetn,"SDK reset timeout");
        sim.reset();
        std::vector<uint32_t> memory(m.sram_words);
        auto read=[&](unsigned i) { m.debug_sram_address=i; sim.eval(); return uint32_t(m.debug_sram_data); };
        for(unsigned i=0;i<m.sram_words;++i) memory[i]=read(i);
        BusScoreboard score(m); score.sram=&memory;
        auto tick=[&]{sim.tick([&]{score.observe(m);},[]{});};
        auto drain=[&] {
            m.word_valid=0;
            for(unsigned i=0;i<m.fifo_capacity*m.fifo_capacity && !score.empty();++i) tick();
            for(unsigned i=0;i<m.slave_latency+m.word_bytes*m.channels;++i) tick();
            score.check_drained(m);
            sim::require(!m.overflow,"SDK workload overflow");
        };
        const unsigned batch=m.fifo_capacity/(m.channels+1);
        const unsigned count=m.ring_words+m.chunk_words;
        for(unsigned base=0;base<count;base+=batch) {
            for(unsigned i=base;i<std::min(base+batch,count);++i)
                for(unsigned cam=0;cam<m.channels;++cam) {
                    m.word_valid=1; m.word_sel=cam; m.word_data=random.next();
                    score.enqueue(cam,m.word_data); tick();
                }
            drain();
        }
        for(unsigned i=0;i<m.sram_words;++i)
            sim::require(read(i)==memory[i],"SDK SRAM contents/untouched word mismatch at "+std::to_string(i));
        std::cout<<"AG32 PASS: "<<score.writes<<" writes; SDK latency="<<m.slave_latency
                 <<", ring wraps/chunks/stalls and all "<<m.sram_words<<" SRAM words including untouched memory\n";
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
