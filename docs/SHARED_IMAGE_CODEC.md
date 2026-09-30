# 공유 이미지 codec — NEAR=2

현재 `MAIN`의 이미지 경로는 SYSCLK 160 MHz에서 DPCM3_PIPELINE,
ENTROPY3_PIPELINE, AHB_MEM32_PIPELINE을 사용한다. 상수의 소스는
`logic/rtl/common.sv`이고, 독립 scalar reference는
`logic/sim/export_pipeline_fixtures.py`다. 이전 per-camera codec과
`codec_reference.js`의 저장된 fixtures는 legacy entropy-format 검사 용도다.

## 양자화와 복원

8비트 픽셀 X와 MED predictor P에서 signed residual r=X-P를 계산한다.
현재 NEAR=2, 간격 D=5, signed quantized residual 폭 SQ_SIZE=7이다.

```
q = sign(r) * floor((abs(r) + 2) / 5)
receiver_reconstruction = clamp(P + 5*q, 0, 255)
```

q의 범위는 -51..51이다. 모든 픽셀의 복원 오차는 절대값 2 이하다.
이전 active quantizer의 floor(r/4), clamp(P+4*q)와 양자화 의미가 다르므로
새 RTL에 이전 복원식을 사용하는 receiver를 연결하면 안 된다.
현재 PC crate는 전송 record 검증을 구현하며 이미지 decoder는 아직 구현하지 않았다.

Encoder의 ROM은 residual의 9비트 2의 보수 비트열을 주소로 사용하며,
7비트 q와 correction=r-5*q를 가리키는 5비트 one-hot mask를 반환한다.
correction은 -2..2이며 mask bit i는 correction=i-2를 의미한다.
Encoder는 ROM을 읽는 동안 clamp(X+2), clamp(X+1), X, clamp(X-1),
clamp(X-2)를 병렬 계산하고, 등록된 ROM mask로 해당 후보를 선택한다.
이것은 clamp(X-correction), 즉 receiver의 clamp(P+5*q)와 정확히 같다.
division/multiply는 ROM 초기값 계산에만 있고 runtime RTL에는 없다.

MED는 복원된 A/B/C를 사용한다. 첫 행의 첫 픽셀 predictor는128,
첫 행의 나머지는 A, 첫 열은 B다. 내부 픽셀은 C>=max(A,B)이면 min(A,B),
C<=min(A,B)이면 max(A,B), 그 외에는 A+B-C를 사용한다.
Receiver도 원본 픽셀이 아니라 동일한 복원값으로 이 context를 갱신해야 한다.

## Rice와 packing

Rice K=2와 기존 custom packing 순서는 유지한다.
signed q를 q>=0이면2*q, 아니면-2*q-1로 zigzag 변환한다.
quotient=zigzag>>2가9 미만이면 code=(1<<2)|(zigzag&3),
length=quotient+3을 사용한다. 그 외에는 length16, low7-bit raw zigzag escape다.

Bitpacker는 code의 low nibble부터 최대4비트씩 꺼내고,
buffer=(buffer<<n)|chunk로 붙인다. count>=16이면 low16을 출력하고
high remainder를 보관한다. 마지막 partial word는 frame 끝에서 shift 없이
flush한다. 이 기존 nibble/word 순서를 보존했으며 일반적인 bitstream 순서로
가정하면 안 된다. 전체 JPEG-LS 표준 bitstream 호환성을 의미하지 않는다.

AHB ring/chunk/event 동작과 전송 record header의 레이아웃은 바뀌지 않았다.
NEAR=2 도입 전 shift quantizer와 golden payload는 다르지만, 현재 후보 선택
최적화와 이전 NEAR=2 correction 방식의 packed payload는 같다.

## BRAM과 파이프라인

- Bitpacker는 한 M9K를 packed256x18 두 영역으로 사용한다. 주소는
  {C[3:0],S[3:0]}이며 normal S=min(L,8), flush S=9다.
  두 read port가 control과 keep/carry mask를 같은 시점에 반환한다.
- Quant-Recon은 별도 한 M9K의512x18 모드에서12 useful bits를 사용한다.
  subtract FF, ROM read, ROM output FF/복원 후보 FF, 선택 FF의4단계이고 valid/sel/X/frame_end도
  같은 지연을 따른다. payload FF는 reset하지 않고 valid만 reset한다.
  등록된 quantizer 결과와 tag/X가 RAM 입력을 직접 구동하므로 추가 WRBACK FF는 없다.
  MED 샘플링과 A-context commit이 같은 에지면 최신 등록 복원값을 bypass한다.
- AHB의256x36 M9K는 두 물리적18비트 절반의 output FF를 사용한다.
  외부 grouped-record snapshot FF를 대체한다. 카메라별로 두 halfword를
  하나의 32-bit AHB write로 묶고, odd-aligned tail은 halfword write로
  보낸다. 읽기 지연과 completion-time event 처리는 유지한다.
- 전체 M9K는 line buffer, AHB FIFO, bitpacker ROM, quantizer ROM의 네 개다.
- 카메라 조건은 동일한 PCLK<=14 MHz와 카메라별 최소11 SYSCLK 간격이다.
  이11클록은 CDC capture 간격이다. Arbiter 뒤의 RAM 읽기는9클록 간격까지
  압축될 수 있어 read-to-write 지연만으로 의존성을 판단하지 않는다.
  이전 복원값의 MED 사용 시점, live CDC slot의 마지막 사용, 서로 다른
  column의 RAM 접근 및 writeback 순서를 따로 검증한다.
  Overrun은 기존과 같이 UB이며 추가 backpressure hardware는 없다.

기능 변경 후 전체 regression, BRAM 변경 후 Prepare/map/explicit-seed fit을
실행하고 실제 final Fmax를 확인한다. 코드가 compile되거나 fit이 exit0으로
끝났다는 것만으로 timing 통과를 의미하지 않는다.
