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

## Reproduce from a clean folder

Prerequisites: Python 3 with **Pillow**, **GHDL** and **GTKWave**. Work in the
`face_recog_vhdl` folder (the one containing `PROJECT_CONTEXT.md`), from the
VSCode integrated terminal:

```powershell
python tools/make_images.py
powershell -File sim/run_sim.ps1
```

If PowerShell refuses to load the script ("running scripts is disabled on
this system"), use the bypass form documented in `sim/run_sim.ps1`:

```powershell
powershell -ExecutionPolicy Bypass -File sim/run_sim.ps1
```

Then open the integration waveform `sim/waves/tb.vcd` in GTKWave:

```powershell
gtkwave .\sim\waves\tb.vcd
```

`make_images.py` regenerates the deterministic synthetic gallery
(`images/img00.hex` … `images/img09.hex`, `labels.txt`, `images/README.md`).
If you instead supply real photos with
`python tools/make_images.py --real <folder>`, also run
`python tools/gen_rom.py` so the reference ROM in `src/template_rom.vhd`
matches those images before simulating.

The script analyzes `src/*.vhd` then `tb/*.vhd`, elaborates and runs four
testbenches, and prints a summary. A successful run shows `SIM OK`,
`10 results, 0 mismatches, 40960 pixels`, and
`chosen threshold=150, accuracy=100%, false_accept=0, false_reject=0`; it writes
`sim/results.csv` (1 header + 10 rows) and the VCD files in `sim/waves/`.

The equivalent direct invocation is `.\sim\run_sim.ps1` when the execution
policy allows it. See [`docs/architecture.md`](docs/architecture.md),
[`docs/results.md`](docs/results.md), [`docs/discussion.md`](docs/discussion.md),
[`docs/ise_migration.md`](docs/ise_migration.md) and
[`docs/waveform_guide.md`](docs/waveform_guide.md).

> **Full manual:** [`docs/FULL_MANUAL.docx`](docs/FULL_MANUAL.docx) is the
> complete Word-format guide: dependencies, the start-to-output workflow, what
> every file does, a line-by-line walkthrough of all VHDL and tool files, the
> verification report, limitations and troubleshooting.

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
> **Phase 6:** the full pipeline is wired in `src/face_recog_top.vhd`:
> `LOAD_IMG -> PREPROCESS -> EXTRACT (feature_lbp) -> COMPARE (distance_unit)
> -> DECIDE -> DONE`. `tools/gen_rom.py` regenerates `src/template_rom.vhd`
> (10 labelled 256-bin LBP histograms) from `images/imgNN.hex`. The
> comparator uses ten parallel generate-loop lanes and L1 histogram distance;
> `DECIDE` asserts `match_flag` when `min_distance < THRESHOLD`. `tb_face_recog`
> prints a per-image table (image, best_id, distance, match_flag). All ten
> gallery images identify themselves at identification distance 0.
>
> **Phase 7:** verification now uses the distance to the nearest **your_face**
> reference (IDs 0–2); `THRESHOLD` was selected as **150** by a 10-threshold
> sweep (accuracy 100%, 0 false accepts, 0 false rejects). `THRESHOLD_G` is a
> generic defaulting to 150. `tb/pkg_tb_image.vhd` and `tb/image_reader.vhd`
> are now shared by both `tb_face_recog` and `tb_image_reader`. `tb_face_recog`
> writes `sim/results.csv`, prints the classification table and the threshold
> sweep, and self-checks against `images/labels.txt`; the integration waveform
> is `sim/waves/tb.vcd`. See `docs/waveform_guide.md`.
>
> **Phase 6 integration test (supersedes the Phase 3 stub checks):**
> `tb/tb_face_recog.vhd` reads `img00.hex` … `img09.hex` with `textio` and drives
> all 10 images through `face_recog_top`. For each image it checks the
> start/busy handshake, streams 4096 pixels into `img_buffer`, and verifies the
> real result (`face_id` = best_id = image index, `distance_o` = L1 distance to
> the nearest your_face reference, `match_flag` from `images/labels.txt`).
> The FSM cycles 10 times:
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
