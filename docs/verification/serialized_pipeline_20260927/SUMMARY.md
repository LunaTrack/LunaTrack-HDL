# RAM 출력 FF와 speculative NEAR 복원 검증

보관 상태(2026-09-27): 사용자 요청에 따라 이전 build 41개 항목, 5.273 GiB를 삭제했다. 최신 검증 폴더와 최종 36설정 fit 배치는 유지했다. 아래에서 언급하는 이전 배치의 전체 산출물은 삭제되었으며 작은 비교 요약/설정만 final/historical_reports에 보관한다. final_audit.py는 이 보관본을 사용하여 삭제 후에도 통과했다. 삭제 목록과 보호 산출물 hash는 final/cleanup_manifest.json에 있다.

2026-09-27. SYSCLK160 MHz / 동일 PCLK<=14 MHz. 세 제안을 적용하고 전체 회귀, Prepare/map, 두36설정/retry3 배치를 완료했다.

## 구현

- Bitpacker는 기존 두 ingress 단계에서 length>8을 카메라별 one-hot long0/long1으로 미리 계산한다. mailbox에서 늦게 비교하던 경로를 제거했고 입력 지연, camera slot recurrence와 packed 출력 순서는 유지한다.
- AHB의256x36 M9K는 두 물리적18비트 출력 FF를 모두 사용한다. 외부35비트 ram_snapshot FF를 대체하고 기존 read_pending/read_delivery, 스톨 ownership, 한 word/두 clocks 처리와 이벤트 시점을 유지한다.
- NEAR2 ROM은 q7+correction one-hot5의12 useful bits를 저장하고 PORTA_OUTREG=yes를 사용한다. ROM을 기다리는 동안 clamp(X+2), clamp(X+1), X, clamp(X-1), clamp(X-2)를 병렬 계산하여40 FF에 저장한다. 마지막 FF는 등록된 mask로 후보를 선택한다. 양자화는4단계이며 수학과 출력 포맷은 이전 NEAR2와 같다.
- Quantizer 마지막 결과가 이미 FF이므로 추가 WRBACK FF는 제거했다. 등록된 결과/tag/X가 RAM 입력을 직접 구동한다. MED와 A commit이 같은 에지면 최신 등록 복원값을 bypass한다.
- A-context를 packed24비트의 고정 세 lane으로 쓰고 lane별 always_ff/load를 사용한다. unpacked memory+write-first bypass에 대한 memory_dff 변환은 A sample FF8개를 제거해 camera select와 comparator를 한 클록으로 묶었다. 최종은 MED 입력26 FF를 유지하며 새로운 keep/dffeas/강제 mux 속성을 쓰지 않는다.

## 자원과36설정 timing 비교

| 구조 | LUT / FF / M9K | PASS / TIMING_FAIL / TOOL_ERROR | 최고 clean MHz | clean 중앙값 MHz |
| --- | --- | --- | ---: | ---: |
| 이전 CE+bitpacker output FF | 906/1098/4 | 15/18/3 | 173.190 | 158.504 |
| 최초 후보 / A sample FF 축약 | 968/1085/4 | 2/34/0 | 168.634 | 149.813 |
| 최종 / packed 고정 A lanes | 969/1093/4 | 24/12/0 | 184.230 | 164.745 |

동일 설정의 양쪽 결과가 clean인 33쌍에서 최종-이전 Fmax 변화의 중앙값은 +0.883 MHz다. 원래36 rows와 jobs6/retry3을 그대로 사용했다. 설정별 한 번의 결과이며 반복 성공 확률이나 개별 변경의 단독 Fmax 개선을 확정하는 통계 실험은 아니다.

## 최선의 최종 후보

- seed777_basic_default_timing_highest: seed777, SKEW=basic, HOLDX=default, FITTING=timing, EFFORT=highest, retry3.
- SYSCLK Fmax 184.230 MHz, setup +0.822 ns, hold +0.285 ns.
- 1541/2112 physical slices (72.96%). 모든 PCLK14 MHz 제약 통과. BUSCLK는 제거되어 보고서에 없다.
- native exit0, tool errors0, final routing overflow/conflict0/0. 저장된 PASS 바이너리와 최종 netlist hash를 검증했다.
- Binary: D:\_esp32\facial_v2_hdl\logic\build\timing_batch_clever_pipeline_fixed_a_20260927\seed777_basic_default_timing_highest/board.bin
- SHA256: BE31ED23BBDA6785A1A2230A6B15FB39F4E4CCCF8410BF61C39576DE35C40E7E
- VQM SHA256: D8B740A56A64DB48E104236355A19144465535A5D6D3B286361E57354C044CD1
- User timing coverage: 97.9%. Qualification은 이 제약 coverage 안에서의 판정이다.

## 최종 최악 경로

- linebuf_RAM: setup +0.822 ns. Setup from macro_inst|main|linebuf.mem.0.0|inst|ram_inst to macro_inst|main|dpcm.c[2][0]_reg, clock pll_inst|clkout0, constraint 6.250, skew 0.108, data 4.851
- bitpacker_ROM: setup +0.884 ns. Setup from macro_inst|main|entropy|packer|control_rom|ram_inst to macro_inst|main|entropy|packer|s1[47]_reg, clock pll_inst|clkout0, constraint 6.250, skew 0.108, data 4.798
- AHB_logic: setup +1.017 ns. Setup from macro_inst|main|ahb_ctrl.offset2_lo[5]_reg to macro_inst|main|ahb_ctrl.counter_decode[2].flags|q[3]_reg, clock pll_inst|clkout0, constraint 6.250, skew -0.053, data 4.748
- quant_candidates: setup +1.299 ns. Setup from macro_inst|main|dpcm.dpcm_quant|x_chain[1][0]_reg to macro_inst|main|dpcm.dpcm_quant|candidates[3][1]_reg, clock pll_inst|clkout0, constraint 6.250, skew -0.053, data 4.075
- DPCM_logic: setup +1.332 ns. Setup from macro_inst|main|dpcm.cdc_instances[2].cdc|req_ff2_reg to clken_ctrl_X10020_Y10001_N1, clock pll_inst|clkout0, constraint 6.250, skew -0.332, data 4.427
- other: setup +1.387 ns. Setup from rv32 to clken_ctrl_X10004_Y10001_N0, clock pll_inst|clkout0, constraint 6.250, skew 1.613, data 6.386
- bitpacker_logic: setup +1.476 ns. Setup from macro_inst|main|entropy|packer|slot_hot[1]_reg to macro_inst|main|entropy|packer|s0[5]_reg, clock pll_inst|clkout0, constraint 6.250, skew -0.053, data 4.276
- AHB_RAM: setup +1.548 ns. Setup from macro_inst|main|ahb_ctrl.fifo_ram|ram_inst to macro_inst|main|ahb_ctrl.read_capture|q[19]_reg, clock pll_inst|clkout0, constraint 6.250, skew 0.108, data 3.592
- quant_ROM: setup +1.593 ns. Setup from macro_inst|main|dpcm.dpcm_quant|quant_rom|ram_inst to macro_inst|main|dpcm.dpcm_quant|x_recon[6]_reg, clock pll_inst|clkout0, constraint 6.250, skew 0.108, data 3.992
- quant_logic: setup +2.577 ns. Setup from macro_inst|main|dpcm.quant_input_predictor[3]_reg to macro_inst|main|dpcm.dpcm_quant|residual[8]_reg, clock pll_inst|clkout0, constraint 6.250, skew -0.053, data 3.000

M9K clock-to-output arcs: {'linebuf_RAM': [3.373], 'bitpacker_ROM': [1.006], 'AHB_RAM': [1.006], 'quant_ROM': [1.006]}. Clock tree의 clken_ctrl 이름만으로 enable logic을 병목이라 판정하지 않는다. 실제 data path의 ClkEn/ena/SyncReset pin을 따로 검사했다.

## 기능 및 의존성 검증

- scripts/run_regression.ps1 최종 전체 PASS: MED497054, quant65536 X/predictor pairs, Rice27384/packed57292, AHB11000 words/camera wrap/stall/reset/cadence.
- 실제 MAIN staggered/aligned/near-wrap 각 두 frames/camera PASS. 모두20146/19814/19886 words이며 이전 NEAR2 golden과 동일하다. near-wrap case는 정식 회귀의 ALIGNED=2로 추가했다.
- 추가9 위상은 각각 첫6행/1344 pixels per camera를 검사했다. 전체 프레임 테스트와 구별한다. 모든 residual 및 emitted packed words가 golden prefix와 일치한다.
- Physical read/write10 clocks(limit11), CDC min spacing11, last live use8/10, CDC/physical write13/15. Arbiter 뒤의 same-camera read spacing은9까지 짧아진다. 따라서 CDC->write 또는 next-read 이전 write 완료만으로 처리 한계를 판정하지 않는다.
- 실제 A dependency는 MED의 input FF sampling edge다. 최신 reconstruction commit과 sampling이 겹칠 때 bypass가 해결한다. 테스트는 두 outstanding adjacent-column reads의 순서/주소, 같은 주소 충돌, live-slot overwrite와 context ownership을 따로 검사한다.
- bypass를 제거한 negative control은 실제 stale MED context로 실패한다. 최종 bypass의 positive case는 전체 near-wrap 두 frames에서도 통과했다. 추가 backpressure/overrun hardware는 없고 기존 계약 위반은 UB다.
- 원본 vendor RAM quant65536 및 AHB 전체 stress PASS. 새 x36 Icarus model은4096 cycles/nonzero INIT/모든 주소/부분 byte writes/read-write collisions/output latency를 원본과 대조하여 PASS했다.
- Mapping independently verifies all512 quant INIT entries, unchanged packed bitpacker INIT, constant ROM/FIFO clocks/read enables, disabled ROM writes, both AHB output FFs, quant output FF,40 candidates,6 long flags and26 MED input FFs.

## 산출물과 한계

- final/final_audit.json: 현재 source/manifest/snapshot, 모든36 Tcl settings/netlists, 모든 PASS binary hashes와 setup/hold를 검사한다.
- final/batch_analysis.json, final/regression.log, final/map/ 및 timing_batch_clever_pipeline_fixed_a_20260927 각 fmax/setup/hold 보고서가 최종 근거다.
- timing_batch_clever_pipeline_20260927은 최초 축약된 A-stage 후보의 비교 자료이며 최종 RTL과 다르다. 별도 keep 실험은 문제를 해결하지 못했고 일부 map은 Tcl stdout error로 끝나 qualification에서 제외했다. 최종 packed-A map은 exit0이다.
- 운영 PLL/제약은160 MHz다. 보고서의 더 높은 Fmax는200 MHz 설정/하드웨어 검증을 의미하지 않는다. root logic/board.bin SHA256303A2F095DFC4F2E1B387D8DB0D7A3940002364CBDF3282898BAAF65989A3A71는 유지했고 promotion/flashing은 하지 않았다.
