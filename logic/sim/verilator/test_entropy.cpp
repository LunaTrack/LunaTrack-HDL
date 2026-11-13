#include "Ventropy_wrapper.h"
#include "codec_reference.hpp"
#include "sim_support.hpp"
#include <deque>

// Raw codewords must be clean: bits at or above raw_length are zero.
static uint16_t clean_raw(uint32_t value,unsigned length) {
    constexpr unsigned width=8*sizeof(uint16_t);
    return length>=width ? uint16_t(value) : uint16_t(value&((1U<<length)-1));
}

int main(int argc,char** argv) {
    try {
        auto options=sim::parse_options(argc,argv);
        sim::Simulation<Ventropy_wrapper> sim(options);
        sim::Random random(options.seed);
        auto& m=sim.model;
        m.raw_mode=1; m.raw_valid=0; m.residual_valid=0;
        m.raw_sel=0; m.residual_sel=0; m.residual_frame_end=0; m.residual_frame_bad=0;
        sim.reset();
        std::vector<codec::Bitpacker> streams;
        for(unsigned cam=0;cam<m.channels;++cam) streams.emplace_back(m.word_bits);
        std::vector<std::deque<codec::Codeword>> rice_expected(m.channels);
        std::vector<std::deque<uint16_t>> expected(m.channels);
        uint64_t codes=0,words=0;
        auto tick=[&] {
            sim.tick([&] {
                codec::Codeword input;
                if(m.raw_mode) input={m.raw_data,m.raw_length,bool(m.raw_valid),m.raw_sel};
                else input={m.rice_data,m.rice_length,bool(m.rice_valid),m.rice_sel};
                if(input.valid)
                    for(auto word:streams[input.sel].accept(input)) expected[input.sel].push_back(word.data);
            },[&] {
                if(m.rice_valid && !m.raw_mode) {
                    auto& queue=rice_expected.at(m.rice_sel);
                    sim::require(!queue.empty(),"unexpected Rice codeword or delimiter");
                    auto code=queue.front(); queue.pop_front();
                    sim::require(code.data==m.rice_data && code.length==m.rice_length,"Rice data/length mismatch");
                    ++codes;
                }
                if(m.packed_valid) {
                    auto& queue=expected.at(m.packed_sel);
                    sim::require(!queue.empty(),"unexpected packed word");
                    sim::require(queue.front()==m.packed_data,"MSB-first continuous stream mismatch");
                    queue.pop_front(); ++words;
                }
            });
        };
        auto idle=[&] {
            m.raw_valid=0; m.residual_valid=0;
            for(unsigned i=0;i<m.word_bits*(m.channels+1);++i) tick();
            for(auto& q:expected) sim::require(q.empty(),"missing packed word");
            for(auto& q:rice_expected) sim::require(q.empty(),"missing Rice codeword/delimiter");
        };
        auto reset=[&] {
            m.raw_valid=0; m.residual_valid=0; sim.reset();
            streams.clear(); for(unsigned c=0;c<m.channels;++c) streams.emplace_back(m.word_bits);
            for(auto& q:expected) q.clear(); for(auto& q:rice_expected) q.clear();
            sim::require(!m.packed_valid && !m.rice_valid,"reset must clear output validity");
        };
        for(unsigned pos=0;pos<m.word_bits;++pos)
            for(unsigned length=1;length<=m.word_bits;++length) {
                reset();
                for(unsigned c=0;c<m.channels;++c) {
                    m.raw_sel=c; m.raw_valid=pos!=0; m.raw_length=pos; m.raw_data=clean_raw(random.next(),pos); tick();
                }
                for(unsigned i=0;i<m.word_bits;++i)
                    for(unsigned c=0;c<m.channels;++c) {
                        m.raw_sel=c; m.raw_valid=1; m.raw_length=length; m.raw_data=clean_raw(random.next(),length); tick();
                    }
                idle();
            }
        for(unsigned phase=0;phase<m.word_bits;++phase) {
            m.raw_valid=1; m.raw_length=1; m.raw_sel=phase%m.channels; m.raw_data=clean_raw(random.next(),1); tick();
            reset();
        }
        m.raw_mode=0; reset();
        const int minimum=-(1<<(m.sq_size-1)),maximum=(1<<(m.sq_size-1))-1;
        if(m.rice_k==0) {
            // K=0: zigzag 0 is the one-bit codeword "1"; zigzag 9 is the smallest escape.
            const auto zero=codec::rice(0,m.sq_size,0,0,true,m.word_bits);
            const auto escape=codec::rice(-5,m.sq_size,0,0,true,m.word_bits);
            const auto longest=codec::rice(4,m.sq_size,0,0,true,m.word_bits);
            sim::require(zero.data==1 && zero.length==1,"K=0 reference: zigzag 0 must be \"1\"");
            sim::require(longest.data==1 && longest.length==9,"K=0 reference: zigzag 8 must be 8 zeros and a one");
            sim::require(escape.data==9 && escape.length==m.word_bits,"K=0 reference: zigzag 9 must escape");
        }
        for(unsigned epoch=0;epoch<m.channels+1;++epoch) {
            for(int q=minimum;q<=maximum;++q)
                for(unsigned c=0;c<m.channels;++c) {
                    const bool end=q==maximum;
                    // A bad frame (wrong DVP line length) ends with the long delimiter.
                    const bool bad=(epoch+c)%2==1;
                    m.residual_q=q; m.residual_sel=c; m.residual_valid=1; m.residual_frame_end=end;
                    m.residual_frame_bad=bad;
                    rice_expected[c].push_back(codec::rice(q,m.sq_size,m.rice_k,c,true,m.word_bits));
                    if(end) {
                        rice_expected[c].push_back({0,m.word_bits,true,c});
                        if(bad) rice_expected[c].push_back({0,m.word_bits,true,c});
                        rice_expected[c].push_back({1,m.word_bits,true,c});
                    }
                    tick();
                    m.residual_valid=0; tick();
                }
            idle();
        }
        reset();
        std::cout<<"ENTROPY PASS: "<<codes<<" Rice codes/delimiters, "<<words
                 <<" words; all residuals, all placements/lengths, II=1, interleaving, continuous frames, good and bad delimiters, resets; K="<<m.rice_k<<'\n';
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
