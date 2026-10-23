#include "Vahb_wrapper.h"
#include "bus_scoreboard.hpp"

int main(int argc,char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::Simulation<Vahb_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.ready=1; m.word_valid=0; m.word_sel=0; m.word_data=0;
        sim.reset(); BusScoreboard score(m);
        auto tick=[&] { sim.tick([&]{score.observe(m);},[]{}); };
        auto drain=[&] {
            m.word_valid=0;
            for(unsigned i=0;i<m.fifo_capacity*m.fifo_capacity && !score.empty();++i) {
                m.ready=random.bounded(m.word_bytes)!=0; tick();
            }
            m.ready=1;
            for(unsigned i=0;i<m.word_bytes*m.channels;++i) tick();
            score.check_drained(m);
            sim::require(!m.overflow,"unexpected overflow within bounded queue");
        };
        const unsigned batch=m.fifo_capacity/(m.channels+1);
        const unsigned count=m.ring_words+m.chunk_words;
        for(unsigned base=0;base<count;base+=batch) {
            for(unsigned i=base;i<std::min(base+batch,count);++i)
                for(unsigned cam=0;cam<m.channels;++cam) {
                    m.word_valid=1; m.word_sel=cam; m.word_data=random.next();
                    score.enqueue(cam,m.word_data);
                    m.ready=random.bounded(m.word_bytes)!=0; tick();
                }
            drain();
        }
        // Abort a queued, stalled epoch, then verify a fresh ring and fresh payload.
        m.ready=0;
        for(unsigned i=0;i<m.fifo_capacity/2;++i) {
            m.word_valid=1; m.word_sel=i%m.channels; m.word_data=random.next();
            score.enqueue(m.word_sel,m.word_data); tick();
        }
        m.word_valid=0; m.nrst=0; sim.eval(); tick();
        sim::require(!m.hsel && !m.interrupts && !m.overflow,"reset bus/events");
        score.reset(); m.ready=1; sim.reset();
        for(unsigned cam=0;cam<m.channels;++cam) {
            m.word_valid=1; m.word_sel=cam; m.word_data=random.next();
            score.enqueue(cam,m.word_data); tick();
        }
        drain();
        // Abort first-word startup at successive edges, including RAM reads
        // still in flight, then require only fresh-epoch payloads on the bus.
        for(unsigned delay=0;delay<m.word_bytes+m.channels;++delay) {
            sim.reset(); score.reset(); m.ready=0;
            m.word_valid=1; m.word_sel=0; m.word_data=random.next(); tick();
            m.word_valid=0;
            for(unsigned i=0;i<delay;++i) tick();
            m.nrst=0; sim.eval(); tick();
            score.reset(); m.ready=1; m.nrst=1; sim.eval();
            for(unsigned cam=0;cam<m.channels;++cam) {
                m.word_valid=1; m.word_sel=cam; m.word_data=random.next();
                score.enqueue(cam,m.word_data); tick();
            }
            drain();
        }
        // Overflow is a sticky fault; corrupted data is discarded with this epoch.
        m.ready=0;
        for(unsigned i=0;i<m.fifo_capacity+m.channels*m.word_bytes;++i) {
            m.word_valid=1; m.word_sel=0; m.word_data=random.next(); sim.tick();
        }
        sim::require(m.overflow,"FIFO wrap/full did not raise overflow");
        m.word_valid=0;
        for(unsigned i=0;i<m.channels;++i) sim.tick();
        sim::require(m.overflow,"overflow was not sticky");
        sim.reset(); sim::require(!m.overflow,"reset did not clear overflow");
        std::cout<<"AHB PASS: "<<score.writes<<" writes, "<<score.stalls
                 <<" stall cycles; all ring wraps, chunks, ordering, reset/restart, sticky overflow\n";
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
