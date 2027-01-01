@echo off
rem CPU sample recordings of the whole PC (no stacks; #543, docs/TICK_AND_PERFORMANCE.md "What a CPU trace shows").
rem Run it in an ADMINISTRATOR terminal. Windows built-ins only. Read with: node tools/cpu-trace-read.js <file.etl>
rem The recordings go to local\cpu-trace\ (git-ignored: they name every process and its command line on the PC).
rem
rem   tools\cpu-trace.bat plan             START THIS ONCE when the lobby game begins loading (hero pick), then play.
rem                                 It records 60 seconds at 12, 32 and 50 minutes from now (trace-m12.etl,
rem                                 trace-m32.etl, trace-m50.etl), so Dota is never alt-tabbed while it records.
rem   tools\cpu-trace.bat plan 10 25 40    the same with other minutes (one to three, rising)
rem   tools\cpu-trace.bat trial 10         one recording now: trace-trial.etl, 10 seconds
rem   tools\cpu-trace.bat early            one recording now: trace-early.etl, 60 seconds
rem TRACE_DRY=1 prints what it would do, without recording (a test of this file).
setlocal
set DIR=%~dp0..\local\cpu-trace\
if not exist "%DIR%" mkdir "%DIR%"
if defined TRACE_DRY goto start
fltmc >nul 2>&1
if errorlevel 1 (
  echo NOT an administrator terminal: nothing would be recorded. Open one and run this again.
  exit /b 1
)
:start
if /i "%1"=="plan" goto plan
set NAME=%1
if "%NAME%"=="" set NAME=one
set SECS=%2
if "%SECS%"=="" set SECS=60
call :record %NAME% %SECS%
exit /b %errorlevel%

:plan
set M1=%2
set M2=%3
set M3=%4
if "%M1%"=="" (
  set M1=12
  set M2=32
  set M3=50
)
set DONE=0
for %%M in (%M1% %M2% %M3%) do call :planstep %%M
echo plan finished.
exit /b 0

:planstep
set /a WAIT=%1*60-DONE
if %WAIT% lss 0 set WAIT=0
echo waiting %WAIT% seconds, then recording 60 seconds as trace-m%1.etl (Ctrl+C to stop the plan) ...
if not defined TRACE_DRY timeout /t %WAIT% /nobreak >nul
call :record m%1 60
set /a DONE=%1*60+60
exit /b 0

:record
set OUT=%DIR%trace-%1.etl
if defined TRACE_DRY (
  echo DRY: would record %2 seconds to %OUT%
  exit /b 0
)
if exist "%OUT%" del "%OUT%"
logman start "NT Kernel Logger" -p "Windows Kernel Trace" (process,thread,img,profile) -o "%OUT%" -ets -bs 1024 -nb 64 256
if errorlevel 1 (
  echo could not start: is this an administrator terminal?
  exit /b 1
)
echo %time% recording %2 seconds to %OUT% ...
timeout /t %2 /nobreak >nul
logman stop "NT Kernel Logger" -ets
echo %time% done: %OUT%
exit /b 0
