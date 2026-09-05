@echo off
rem Successful AGM fit for the Rice16 + M9K-backed AHB staging revision.
rem Seed 888 produced 111.346 MHz routed SYSCLK at SYSCLK=96 MHz
rem (setup slack +1.436 ns, 0 errors/fatals).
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
