# PROJECT_CONTEXT.md — Frozen Project Specification

> **Status: FROZEN (Phase 0).** This document is the single source of truth for
> scope, toolchain, language rules, constants, and algorithm decisions. Update it
> only by explicit agreement, and record every change in the Decision Log below.

---

## 1. Goal and Scope

- Build a face-recognition / identification core in VHDL.
- The system must **verify/identify one face among 10 stored reference images**.
- Image format: **64 x 64 pixels, 8-bit grayscale** (one pixel = one byte).
- **This stage is SIMULATION-ONLY.** No synthesis, no FPGA board, no ISE run yet.

---

## 2. Toolchain (NOW)

- **VSCode** as the editor, using its **integrated terminal**.
- **GHDL** for analysis/elaboration/simulation.
- **GTKWave** for viewing VCD waveforms.
- **Do NOT install or require Xilinx ISE yet.** ISE 14.7 compatibility is a
  *future target*, not a current dependency. Nothing in the flow may assume an
  ISE installation, Xilinx libraries, or a board.

Reserved for later (do not use now): Xilinx ISE 14.7 synthesis, .ucf files,
board I/O, real camera input.

---

## 3. Language Target and Rules

- **Language target: VHDL-93 subset**, chosen so the same RTL will later compile
  unchanged in **Xilinx ISE 14.7** (which does not support VHDL-2008).

### Forbidden in RTL (and anywhere that must synthesize)

- `process(all)` — use explicit sensitivity lists.
- `ieee.fixed_pkg` (and any VHDL-2008 fixed/floating packages).
- `std.env.stop` / `std.env.finish` and other VHDL-2008-only constructs.
- Any VHDL-2008-only syntax or features.
- `real` / `floating` types in synthesizable code — use integer/fixed-point
  arithmetic implemented with `std_logic_vector` / `unsigned` / `signed`.
- Tool calls or simulator-specific functions from RTL (file I/O, `$display`
  style calls, vendor attributes, etc.).

### Required

- **Explicit sensitivity lists** on every process.
- Use only `ieee.std_logic_1164` and `ieee.numeric_std` from the IEEE library
  in synthesizable code.
- **File I/O is allowed ONLY in testbenches** (under `tb/`). RTL in `src/`
  must be free of file reads/writes so it remains synthesizable.

---

## 4. Fixed Constants

These values are fixed for the whole project and are declared in
`src/pkg_face.vhd`:

| Constant     | Value | Meaning                                  |
|--------------|-------|------------------------------------------|
| `IMG_W`      | 64    | Image width in pixels                    |
| `IMG_H`      | 64    | Image height in pixels                   |
| `PIXEL_W`    | 8     | Bits per grayscale pixel                 |
| `NUM_IMAGES` | 10    | Number of reference images in the gallery|
| `ID_W`       | 4     | Width of the reported identity index     |

---

## 5. Directory Layout

```
face_recog_vhdl/
  PROJECT_CONTEXT.md   # this frozen spec
  README.md            # quick-start notes
  tools/               # helper scripts (image conversion, etc.)
  images/              # test images / gallery inputs (raw or generated)
  src/                 # synthesizable RTL (VHDL-93 subset, no file I/O)
  tb/                  # testbenches (file I/O permitted here only)
  sim/                 # simulation driver and waveform output
    run_sim.ps1
    waves/             # generated VCD files (created by run_sim.ps1)
  docs/                # design notes, analysis, results
```

---

## 6. Decision Log

| # | Decision | Detail |
|---|----------|--------|
| 1 | **Primary algorithm = SAD template matching** | Sum of Absolute Differences between the input image and each of the 10 reference templates; the reference with the minimum SAD wins. Simple, deterministic, and friendly to integer-only VHDL-93 hardware. |
| 2 | **Upgrade algorithm = LBP histogram comparison** | Local Binary Pattern histograms compared (e.g. by a distance metric) as a more robust second-stage / alternative approach. Kept as an upgrade path, not the Phase 0 baseline. |
| 3 | Language subset | VHDL-93 only in RTL, for ISE 14.7 forward compatibility. |
| 4 | Simulation-only now | GHDL + GTKWave; no ISE install or board workflow at this stage. |
| 5 | **Phase 5 baseline = SAD** | `src/feature_template.vhd` implements pipelined, multi-lane SAD template matching first. It is the baseline feature extractor and the first block the top level will use (in `EXTRACT`), because it is deterministic and needs only integer adds/compares. |
| 6 | **Phase 5 upgrade = LBP** | `src/feature_lbp.vhd` implements the 256-bin LBP histogram as the upgrade / second-stage alternative. Borders are skipped (no mirroring); bit order is TL,T,TR,R,BR,B,BL,L with equality counting as 1. It is verified but not yet wired into `face_recog_top`. |
| 7 | **Top-level order: SAD first** | The top level will integrate SAD (`feature_template`) first and keep LBP behind a later generic/enable. This preserves decisions 1 and 2 while fixing the integration order explicitly. |
