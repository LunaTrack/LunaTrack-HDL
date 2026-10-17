#pragma once
#include "sim_support.hpp"
#include <deque>
#include <optional>
#include <tuple>

// Consumer-side oracle. Only completed bus writes consume expected words.
template<class Model> class BusScoreboard {
    struct Transfer { uint32_t address,data,cam; };
    using Fields=std::tuple<uint32_t,uint32_t,unsigned,unsigned,unsigned,unsigned>;
    std::optional<Transfer> transfer;
    std::optional<Fields> held;
    std::vector<std::deque<uint32_t>> expected;
    std::vector<uint64_t> completed,published;
    unsigned interrupts=0;
    Fields fields(Model& m) { return {m.haddr,m.hwdata,m.htrans,m.hsel,m.hsize,m.hwrite}; }
public:
    uint64_t writes=0,stalls=0;
    std::vector<uint32_t>* sram=nullptr;
    explicit BusScoreboard(Model& m) : expected(m.channels),completed(m.channels),published(m.channels) {}
    void enqueue(unsigned cam,uint32_t data) { expected.at(cam).push_back(data); }
    void reset() {
        transfer.reset(); held.reset(); interrupts=0;
        for(auto& q:expected) q.clear();
        std::fill(completed.begin(),completed.end(),0);
        std::fill(published.begin(),published.end(),0);
    }
    bool empty() const {
        return !transfer && std::all_of(expected.begin(),expected.end(),[](auto& q){return q.empty();});
    }
    void observe(Model& m) {
        if(!m.nrst) { reset(); return; }
        const auto current=fields(m);
        if(held) sim::require(*held==current,"AHB fields changed through a wait state");
        held=(m.hsel && !m.hreadyout)?std::optional<Fields>(current):std::nullopt;
        if(m.hsel && !m.hreadyout) ++stalls;
        if(transfer && m.hreadyout) {
            auto t=*transfer; transfer.reset();
            auto& queue=expected.at(t.cam);
            sim::require(!queue.empty(),"unexpected AHB write");
            sim::require(m.hwdata==queue.front(),"AHB payload mismatch");
            queue.pop_front(); ++completed[t.cam]; ++writes;
            if(sram) (*sram).at((t.address/m.word_bytes)%sram->size())=m.hwdata;
        }
        if(m.hsel && m.htrans==2 && m.hreadyout) {
            sim::require(!transfer,"overlapping non-pipelined AHB transfers");
            sim::require(m.haddr>=m.base_addr && (m.haddr-m.base_addr)%m.word_bytes==0,"AHB address alignment/base");
            unsigned offset=(m.haddr-m.base_addr)/m.word_bytes;
            unsigned cam=offset/m.ring_words;
            sim::require(cam<m.channels,"AHB camera address outside ring");
            sim::require(offset%m.ring_words==completed[cam]%m.ring_words,"AHB per-camera address/wrap mismatch");
            sim::require((1U<<m.hsize)==m.word_bytes && m.hwrite && !m.hburst,"AHB word-write control mismatch");
            transfer=Transfer{m.haddr,m.hwdata,cam};
        }
        unsigned changes=m.interrupts^interrupts;
        for(unsigned cam=0;cam<m.channels;++cam) if(changes&(1U<<cam)) {
            ++published[cam];
            sim::require(published[cam]<=completed[cam]/m.chunk_words,"chunk interrupt before write completion");
        }
        interrupts=m.interrupts;
    }
    void check_drained(Model& m) {
        sim::require(empty(),"AHB lost queued writes");
        for(unsigned cam=0;cam<m.channels;++cam)
            sim::require(published[cam]==completed[cam]/m.chunk_words,"missing/duplicate chunk interrupt");
    }
};
