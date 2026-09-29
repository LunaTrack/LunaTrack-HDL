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
set "AGM_TOOL=%AGM_TOOL_PATH%"
if "%AGM_TOOL%"=="" set "AGM_TOOL=af_cmd.bat"
if /I "%AGM_TOOL%"=="af_cmd.bat" (
  where af_cmd.bat >nul 2>&1
  if errorlevel 1 (
    echo Set AGM_TOOL_PATH or add af_cmd.bat to PATH. 1>&2
    exit /b 2
  )
) else if not exist "%AGM_TOOL%" (
  echo AGM_TOOL_PATH does not point to an existing af_cmd executable. 1>&2
  exit /b 2
)

pushd "%~dp0..\logic"
start "" /wait /b /affinity %AFFINITY% "%AGM_TOOL%" ^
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
