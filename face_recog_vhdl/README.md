# face_recog_vhdl

Face-recognition / identification core in VHDL — **simulation-only** at this
stage. The frozen specification lives in [`PROJECT_CONTEXT.md`](PROJECT_CONTEXT.md);
consult it before making changes.

## Scope

- Identify one face among **10** reference images.
- Images are **64 x 64, 8-bit grayscale**.
- Toolchain: **VSCode + integrated terminal + GHDL + GTKWave**.
- No Xilinx ISE install or FPGA board is required (yet).

## Layout

```
face_recog_vhdl/
  PROJECT_CONTEXT.md   frozen spec + decision log
  README.md            this file
  tools/               helper scripts (image conversion, etc.)
  images/              test images / gallery inputs
  src/                 synthesizable RTL (VHDL-93 subset, NO file I/O)
  tb/                  testbenches (file I/O allowed here only)
  sim/
    run_sim.ps1        analyze -> elaborate -> run -> VCD
    waves/             generated .vcd files
  docs/                design notes and results
```

## Quick start

From the `face_recog_vhdl` folder, in the VSCode integrated terminal:

```powershell
.\sim\run_sim.ps1
```

The script analyzes `src/*.vhd` then `tb/*.vhd`, elaborates `tb_face_recog`,
runs it with a VCD dump, and prints a summary. Open the waveform with:

```powershell
gtkwave .\sim\waves\tb_face_recog.vcd
```

> **Phase 4:** `src/preprocess.vhd` normalizes (`pixel*GAIN/128`) and binarizes
> (`>= THRESH -> 0xFF`) the image into a second buffer between `LOAD_IMG` and
> `EXTRACT`. `tb/tb_preprocess.vhd` self-checks all 4096 ramp bytes against
> exact expected values (`0x00` below threshold, `0xFF` at/above it);
> `run_sim.ps1` runs both testbenches and reports their VCD files.
>
> **Phase 5:** `src/feature_template.vhd` (pipelined multi-lane SAD) and
> `src/feature_lbp.vhd` (256-bin LBP histogram, borders skipped) are verified by
> `tb/tb_feature.vhd` with a hand-checkable 8x8 pyramid. It asserts SAD = 80
> (`|P-2|` against a constant-2 template) and the LBP code of the 3x3 window at
> centre (2,3): `01111100` (0x7C, bin count 6), plus the full 36-window
> histogram. SAD is the baseline the top level will use first; LBP is the
> upgrade path. See the decision log in `PROJECT_CONTEXT.md`.
>
> **Phase 3 (still valid):** `tb/tb_face_recog.vhd` reads `img00.hex` … `img09.hex` with
> `textio` and drives all 10 images through `face_recog_top`. For each image it
> checks the start/busy handshake, streams 4096 pixels into `img_buffer`, and
> verifies one result (`face_id` = index, `distance_o` = 0, `match_flag` = 0 —
> pass-through stubs). The FSM cycles 10 times:
> `IDLE -> LOAD_IMG -> PREPROCESS -> EXTRACT -> COMPARE -> DECIDE -> DONE -> IDLE`.
> The testbench ends with `assert false report "SIM OK" severity failure;` (so
> GHDL exits non-zero by design; `run_sim.ps1` recognises this as success). The
> console must show `SIM OK`, `10 results`, `40960 pixels`, and `0 mismatches`.
> The FSM state is visible in the VCD as `dut.state_debug[2:0]`
> (0=IDLE, 1=LOAD_IMG, 2=PREPROCESS, 3=EXTRACT, 4=COMPARE, 5=DECIDE, 6=DONE).

## Language rules (short version)

- VHDL-93 subset only, so the RTL will later compile in Xilinx ISE 14.7.
- Explicit sensitivity lists; `ieee.std_logic_1164` and `ieee.numeric_std` only.
- Forbidden: `process(all)`, `ieee.fixed_pkg`, `std.env.stop`, VHDL-2008-only
  constructs, `real`/`float` in synthesizable code, tool calls from RTL.
- File I/O is **testbench-only**.

See [`PROJECT_CONTEXT.md`](PROJECT_CONTEXT.md) for the complete rules,
constants, and decision log.
