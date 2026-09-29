@echo off
rem Reproduce an AGM fitter run using seed 888.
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
call "%AGM_TOOL%" -B --batch --mode NATIVE ^
  -X "set SEED 888" ^
  -X "set QUARTUS_SDC true" ^
  --retry 3 ^
  -X "set FITTING timing_more" ^
  -X "set EFFORT highest" ^
  -X "set HOLDX aggressive" ^
  -X "set SKEW boosted" ^
  -X "set SKOPE all" ^
  -X "set TUNING sharpest"
set result=%ERRORLEVEL%
popd
exit /b %result%
