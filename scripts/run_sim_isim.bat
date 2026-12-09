@echo off
rem run_sim_isim.bat -- ISE 14.7 ISim command-line regression (fuse + isim).
rem Run from any directory: this script cd's to the repository root so the
rem textio paths (data/...) resolve exactly as in the VHDL generics.
rem
rem fuse elaborates one executable per testbench from the RTL sources plus that
rem testbench. If your ISE flow uses an already compiled work library instead,
rem replace the source-file list with the library unit names, e.g.
rem   fuse -ieee v93 -oe %%SIM%% -work work work.templates_pkg ... work.%%T%%
rem
rem ISim reports the project's "SIM OK" failing assertion as an assertion error
rem and may exit non-zero; as in the GHDL driver, the text is the success signal.
setlocal EnableDelayedExpansion

set ROOT=%~dp0..
cd /d "%ROOT%"
set WORK=%ROOT%\scripts\isim_work

if exist "%WORK%" rmdir /s /q "%WORK%"
mkdir "%WORK%" || goto fail

set RTL=rtl\templates_pkg.vhd rtl\template_rom.vhd rtl\abs_diff.vhd rtl\sad_accumulator.vhd rtl\min_tracker.vhd rtl\face_id_fsm.vhd rtl\face_id_top.vhd rtl\seg7.vhd rtl\person_display.vhd rtl\uart_rx.vhd rtl\uart_tx.vhd rtl\uart_face_id_top.vhd
set TBS=tb_abs_diff tb_sad_accumulator tb_min_tracker tb_template_rom tb_face_id_top_tb face_id_regression_tb tb_uart_rx tb_uart_tx tb_seg7 tb_person_display tb_uart_face_id_top

echo === ISim fuse + isim (VHDL-93) ===
for %%T in (%TBS%) do (
  set SIM=%WORK%\%%T.exe
  echo --- %%T ---
  fuse -ieee v93 -oe "!SIM!" -work work %RTL% tb\%%T.vhd
  if errorlevel 1 goto fail
  isim -nologo -c "!SIM!" > "%WORK%\%%T.log" 2>&1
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
)

echo === SIMULATION SUMMARY ===
echo   All 11 testbenches reached SIM OK in ISim.
echo   Logs: %WORK%\*.log
exit /b 0

:fail
echo SIMULATION FAILED
exit /b 1
