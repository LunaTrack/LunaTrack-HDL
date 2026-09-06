@echo off
rem Run an AGM fit with the fitter process restricted to one logical CPU.
rem Arguments: seed result_dir retry affinity_mask
if "%~1"=="" exit /b 2
if "%~2"=="" exit /b 2
if "%~3"=="" exit /b 2

set "SEED=%~1"
set "RESULT_DIR=%~2"
set "RETRY=%~3"
set "AFFINITY=%~4"
if "%AFFINITY%"=="" set "AFFINITY=1"

pushd "%~dp0..\logic"
start "" /wait /b /affinity %AFFINITY% C:\Users\user\Desktop\AGM_MCU\pio\AgRV_pio\packages\tool-agrv_logic\bin\af_cmd.bat ^
  -B --batch --mode NATIVE ^
  -X "set SEED %SEED%" ^
  -X "set RESULT_DIR %RESULT_DIR%" ^
  -X "set QUARTUS_SDC true" ^
  --retry %RETRY% ^
  -X "set FITTING timing_more" ^
  -X "set EFFORT highest" ^
  -X "set HOLDX aggressive" ^
  -X "set SKEW boosted" ^
  -X "set SKOPE all" ^
  -X "set TUNING sharpest"
set "STATUS=%errorlevel%"
popd

exit /b %STATUS%
