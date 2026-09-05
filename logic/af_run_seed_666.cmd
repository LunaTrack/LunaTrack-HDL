@echo off
rem Reproduce the best known AGM fitter seed for this netlist.
rem SEED=666 is the default successful seed recorded in alta_logs/run.log.
rem The fitter remains placement/route-sensitive at this 2K utilization.
af_cmd.bat -B --batch --mode NATIVE ^
  -X "set SEED 666" ^
  -X "set QUARTUS_SDC true" ^
  --retry 5 ^
  -X "set FITTING timing_more" ^
  -X "set EFFORT highest" ^
  -X "set HOLDX aggressive" ^
  -X "set SKEW boosted" ^
  -X "set SKOPE all" ^
  -X "set TUNING sharpest"
