@echo off
rem Timing-clean AGM fit for the current round-robin AHB-master revision.
rem Seed 888 produced 123.824 MHz routed SYSCLK at SYSCLK=112 MHz.
"C:\Users\user\Desktop\AGM_MCU\pio\AgRV_pio\packages\tool-agrv_logic\bin\af_cmd.bat" -B --batch --mode NATIVE ^
  -X "set SEED 888" ^
  -X "set QUARTUS_SDC true" ^
  --retry 5 ^
  -X "set FITTING timing_more" ^
  -X "set EFFORT highest" ^
  -X "set HOLDX aggressive" ^
  -X "set SKEW boosted" ^
  -X "set SKOPE all" ^
  -X "set TUNING sharpest"
