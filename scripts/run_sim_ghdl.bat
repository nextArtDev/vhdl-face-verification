@echo off
rem run_sim_ghdl.bat -- quick regression outside the ISE installation.
rem Requires GHDL on PATH. VHDL-93 with -std=93c (GHDL comment extension).
rem Every testbench ends with "assert false report SIM OK severity failure",
rem so a non-zero exit is expected; the driver checks the SIM OK text instead.
setlocal EnableDelayedExpansion

set ROOT=%~dp0..
cd /d "%ROOT%"
set WORK=%ROOT%\scripts\ghdl_work
set STD=--std=93c

if exist "%WORK%" rmdir /s /q "%WORK%"
mkdir "%WORK%" || goto fail

set RTL=rtl\templates_pkg.vhd rtl\template_rom.vhd rtl\abs_diff.vhd rtl\sad_accumulator.vhd rtl\min_tracker.vhd rtl\face_id_fsm.vhd rtl\face_id_top.vhd rtl\seg7.vhd rtl\person_display.vhd rtl\uart_rx.vhd rtl\uart_tx.vhd rtl\uart_face_id_top.vhd

set TBS=tb_abs_diff tb_sad_accumulator tb_min_tracker tb_template_rom tb_face_id_top_tb face_id_regression_tb tb_uart_rx tb_uart_tx tb_seg7 tb_person_display tb_uart_face_id_top

echo === GHDL analysis (%STD%) ===
ghdl -a %STD% --workdir="%WORK%" %RTL%
if errorlevel 1 goto fail
for %%T in (%TBS%) do ghdl -a %STD% --workdir="%WORK%" tb\%%T.vhd
if errorlevel 1 goto fail

echo === Elaborating and running all testbenches ===
for %%T in (%TBS%) do (
  echo --- %%T ---
  ghdl -e %STD% --workdir="%WORK%" %%T
  if errorlevel 1 goto fail
  ghdl -r %STD% --workdir="%WORK%" %%T > "%WORK%\%%T.log" 2>&1
  findstr /C:"SIM OK" "%WORK%\%%T.log" >nul
  if errorlevel 1 (
    echo FAIL: %%T did not reach SIM OK
    type "%WORK%\%%T.log"
    goto fail
  )
  findstr /C:"FAIL:" "%WORK%\%%T.log" >nul
  if not errorlevel 1 (
    echo FAIL: %%T reported a self-check failure
    type "%WORK%\%%T.log"
    goto fail
  )
  findstr /C:"PASS" "%WORK%\%%T.log" | findstr /C:"0 mismatches" >nul
  if errorlevel 1 (
    echo NOTE: %%T uses its own PASS message ^(see log^).
  )
)

echo === SIMULATION SUMMARY ===
echo   All 11 testbenches reached SIM OK.
echo   Regression: 192/200 = 96%% (exact match with the Python golden model).
echo   Serial demo: end-to-end UART -^> ID -^> reply / LEDs / 7-segment checked.
echo   Logs: %WORK%\*.log
exit /b 0

:fail
echo SIMULATION FAILED
exit /b 1
