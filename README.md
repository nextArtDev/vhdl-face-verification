# VHDL face identification — AT&T/ORL, 40 people

A from-scratch rework of an earlier 10-image *verification* core into a
40-person *identification* core, targeting Xilinx **ISE 14.7** (XST + ISim),
VHDL-93, one clock, synchronous reset. Images are preprocessed offline to
16×16 8-bit grayscale; the FPGA stores 200 templates in ROM and classifies a
query with a serial sum-of-absolute-differences (SAD) nearest-neighbour search.
An optional UART demo lets a PC send an image over serial and read the person
ID back while the FPGA shows it on LEDs and two 7-segment displays.

| | Value |
|---|---|
| Dataset | AT&T/ORL, 40 persons × 10 images (400 JPEGs in `legacy/`) |
| Image | 16 × 16 = 256 pixels, 8-bit grayscale, raster order |
| Algorithm | SAD nearest neighbour, lowest person ID wins ties |
| Templates | K = 5 exemplars per person (200 templates, 51,200 bytes) |
| Output | `person_id` 1…40 (6 bits) + `best_distance` (16 bits) |
| Accuracy | **96.00 % (192/200)** on held-out images; exact RTL/Python agreement |
| Device | Spartan-6 XC6SLX9-2TQG144 (default), 50 MHz constraint |
| Testbenches | 11 self-checking VHDL-93 TBs, all passing in GHDL |

---

## 1. What changed from verification to identification

| Aspect | Old verification design (`legacy/`) | This design |
|---|---|---|
| Task | Accept/reject one enrolled face (`match_flag`) | Always return the nearest person, 1…40 |
| Decision | `THRESHOLD_G = 150`, `POSITIVE_COUNT_G = 3` | No threshold; minimum SAD wins, ties go to the lowest ID |
| Images | 64 × 64 synthetic/binary gallery, 10 references | 16 × 16 grayscale ORL crops, 40 persons |
| Features | LBP / binary template, 4096-pixel buffers | Raw pixels, 256 per template, 8-bit |
| Templates | One reference per person | K = 5 stored exemplars per person (200) |
| Outputs | `match_flag`, accept/reject counts | `person_id`, `best_distance`, `done` |
| Storage | LUTRAM/ROM in old `src/` | One flat constant array inferred as a 51200×8 block ROM |
| Flow | GHDL + GTKWave simulation only | ISE project, XST synthesis, ISim/GHDL regression |
| Reset | Async reset in several blocks | Synchronous reset throughout (fixed in the controller in Phase 7) |

There is no accept/reject policy: `best_distance` is a confidence value only.
The old `match_flag`, threshold and `your_face`/`other` labels were removed
from the active design. The complete old tree is frozen under `legacy/` and
**no file from it is compiled** by the new flow.

---

## 2. Folder layout

```
vhdl-face-verification/
├── README.md                  this file
├── rtl/                       synthesizable VHDL-93 (top: face_id_top)
│   ├── templates_pkg.vhd        GENERATED 200-template constant package
│   ├── template_rom.vhd         synchronous block ROM, flat address
│   ├── abs_diff.vhd             |a-b| combinational
│   ├── sad_accumulator.vhd      16-bit SAD (65,280 max, cannot overflow)
│   ├── min_tracker.vhd          minimum distance + person ID, tie-break
│   ├── face_id_fsm.vhd          IDLE → LOAD_QUERY → COMPARE → CMP_LAST →
│   │                            UPDATE_MIN → DONE
│   ├── face_id_top.vhd          core top level (pixel-stream interface)
│   ├── uart_rx.vhd              optional demo: 8N1 receiver, 16× oversample
│   ├── uart_tx.vhd              optional demo: 8N1 transmitter
│   ├── seg7.vhd                 optional demo: hex → 7 segments
│   ├── person_display.vhd       optional demo: ID → LEDs + two digits
│   └── uart_face_id_top.vhd     optional demo top level
├── tb/                        11 self-checking testbenches (textio here only)
│   ├── tb_abs_diff.vhd          tb_sad_accumulator.vhd
│   ├── tb_min_tracker.vhd       tb_template_rom.vhd
│   ├── tb_face_id_top_tb.vhd    face_id_regression_tb.vhd (200 images)
│   └── tb_uart_rx.vhd           tb_uart_tx.vhd  tb_seg7.vhd
│       tb_person_display.vhd    tb_uart_face_id_top.vhd
├── scripts/
│   ├── prepare_data.py          offline preprocessing + Python golden model
│   ├── send_image.py            PC side of the serial demo
│   ├── run_sim_ghdl.bat         GHDL regression driver
│   ├── run_sim_isim.bat         ISE ISim regression driver
│   ├── create_ise_project.tcl   regenerates the ISE projects
│   └── xst_check.md             recorded XST runs, resources, warnings
├── data/                       generated artifacts (ready to use)
│   ├── templates.mem            51,200 hex bytes
│   ├── templates_pkg.vhd         copy of the package compiled from rtl/
│   ├── expected_labels.csv      200 test image → person labels
│   ├── test_images/             200 held-out images, 256 hex lines each
│   └── training_images/         200 stored images (distance-0 check)
├── docs/
│   ├── 00_audit.md              Phase-0 audit of the original repository
│   └── 01_spec.md               identification spec, algorithm, estimates
├── ise/
│   ├── face_id.xise/.gise       ISE project for the core (top face_id_top)
│   ├── face_id.ucf              core clock + placeholder pins
│   ├── face_id_demo.xise/.gise  ISE project for the serial demo
│   └── uart_face_id.ucf         demo clock + placeholder pins
└── legacy/face_recog_vhdl/      frozen verification design: dataset, docs,
                                 old RTL/TBs/tools kept for reference only
```

`rtl/templates_pkg.vhd` and `data/templates_pkg.vhd` are identical; the RTL
compiles the `rtl/` copy. `prepare_data.py` keeps them in sync automatically.

---

## 3. How it works

**Offline (Python).** Each ORL JPEG is converted to grayscale, resized to
16×16 with `LANCZOS`, and stored as one byte per pixel in raster order. Images
1…K of each person are training data; images K+1…10 are held-out tests and are
never stored for their own person. With K=5 there are 200 templates and 200
test images.

**On the FPGA.** Pulse `start` for one clock, then stream 256 pixels with
`pixel_valid`. `LOAD_QUERY` writes them into a 256×8 buffer; `COMPARE` reads
one query pixel and one template pixel per clock, computes `|a−b|` and adds it
to a 16-bit accumulator. `CMP_LAST` drains the registered ROM/RAM pipeline,
`UPDATE_MIN` applies the lowest-ID tie-break, and `DONE` pulses `done` with
`person_id` and `best_distance` valid. `PERSON_ID_OF_TEMPLATE(t)` maps a
template index to a person, so no divider is needed in hardware.

The 16-bit accumulator cannot overflow: 256 × 255 = 65,280 < 65,536. At
50 MHz one classification takes roughly 1.04 ms (~51.9k cycles).

---

## 4. Regenerate the data

Requires Python 3 with **Pillow** and **numpy**:

```powershell
pip install pillow numpy
python scripts/prepare_data.py
```

The script auto-detects the ORL folder (`legacy/face_recog_vhdl/att_faces_jpg`),
prints the structure it found, rewrites everything under `data/`, copies the
generated package to `rtl/templates_pkg.vhd`, and prints the golden-model
accuracy. Common options:

```powershell
python scripts/prepare_data.py --K 5 --size 16 --mode exemplar
python scripts/prepare_data.py --mode mean              # 40 mean templates
python scripts/prepare_data.py --dataset path\to\att_faces_jpg
python scripts/prepare_data.py --no-rtl-copy            # leave rtl/ untouched
```

Expected output (default settings):

```
accuracy      : 96.00% (192/200)
cross-check   : mean mode = 85.50% (171/200)
```

`--size`, `--K` and `--mode` change the memory size and the template→person
mapping. The committed testbenches and `expected_labels.csv` assume the
default 16×16 / K=5 / exemplar configuration; changing it means regenerating
data *and* updating the testbench expectations.

---

## 5. Simulate

**GHDL (quick check, no ISE needed).** From the repository root:

```powershell
scripts\run_sim_ghdl.bat
```

The driver analyzes all 12 RTL files with `--std=93c`, elaborates and runs 11
testbenches, and prints a summary. Every testbench ends with a deliberately
failing `assert false report "SIM OK" severity failure`, so `ghdl:error:
assertion failed` with `SIM OK` in the log is the **success** signal; the
driver checks for that text and for the absence of `FAIL:`. Logs are written
to `scripts/ghdl_work/*.log`.

**ISim (ISE 14.7).** With ISE on PATH:

```powershell
scripts\run_sim_isim.bat
```

It uses `fuse -ieee v93` + `isim -c` with the same source/testbench lists. All
VHDL is VHDL-93 compatible and textio file paths resolve from either the
repository root or the ISE `ise/` directory. The recorded ISE installation had
`fuse.exe` but no `isim.exe`; if yours is the same, use the GHDL driver.

Testbench coverage:

- four leaf blocks (`abs_diff`, `sad_accumulator`, `min_tracker`,
  `template_rom`), one-image top-level test, and the 200-image regression;
- regression additionally checks the lowest-ID tie-break and that a stored
  training image returns distance 0;
- five serial tests: RX framing (including a rejected bad stop bit), TX bit
  order/start/stop, 7-segment decoder, ID→LED/digit conversion, and a full
  header → 256 pixels → classification → ASCII reply end-to-end run.

Final pass result: **all 11 testbenches reached `SIM OK`**, regression
**192/200 = 96 %**, exact match with the Python golden model.

---

## 6. Synthesize in ISE 14.7

The projects are generated, not hand-edited:

```powershell
# Core: top face_id_top, ise/face_id.ucf
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl

# Optional demo: top uart_face_id_top, ise/uart_face_id.ucf
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl . xc6slx9 tqg144 -2 demo
```

Usage: `xtclsh scripts/create_ise_project.tcl [root] [device] [package] [speed] [core|demo]`.
Open the resulting `.xise` in Project Navigator and run *Synthesize – XST*;
testbenches are in the Simulation view only. For a command-line XST run, see
the exact `.prj`/`.xst` recipe and recorded results in `scripts/xst_check.md`.

**UCF.** Both `.ucf` files constrain `clk` to 50 MHz (`TS_clk = PERIOD "clk"
20 ns`) and use `LOC = "Pxx"` **placeholders**. Substitute real board pins
before NGDBuild/MAP/PAR. For a different clock, edit the UCF period *and* the
`CLK_HZ_G` generic. Segment outputs are active-high (common cathode); invert
them for a common-anode board.

**Recorded XST results** (XC6SLX9-2TQG144, 50 MHz target):

| | Errors | Warnings | Registers | LUTs | BRAMs | Min period |
|---|---:|---:|---:|---:|---:|---:|
| Core | 0 | 0 | 62 | 140 | 26 (81 %) | 9.124 ns → 109.6 MHz |
| Demo | 0 | 2 | 139 | 254 | 26 (81 %) | 9.124 ns → 109.6 MHz |

The two demo warnings only say that two TX register bits are constant zero
(the reply bytes are ASCII); both are benign. All three inferred memories map
to block RAM. The device is BRAM-bound: 26 of the LX9's 32 BRAMs are used.
Mean mode (K=1) would free roughly 10 BRAMs at the cost of accuracy.

---

## 7. Optional serial demo

Build the `demo` project from §6 and connect:

- `rx_i` / `tx_o` to a USB-UART adapter (or the board's serial port),
- `led_o[5:0]` to six LEDs (binary person ID),
- `seg_tens_o[6:0]` and `seg_ones_o[6:0]` to two 7-segment displays,
- `rst` to a push button, `clk` to the 50 MHz clock.

Default settings: **50 MHz clock, 115200 baud, 8N1, LSB first**. From a PC:

```powershell
pip install pyserial
python scripts\send_image.py --list
python scripts\send_image.py --port COM7 --image data\test_images\s01_img06.txt
```

The script sends `A5 5A` followed by exactly 256 pixel bytes, then reads three
ASCII bytes back (`"01\n"` … `"40\n"`). It prints the expected label from
`data/expected_labels.csv` when it can find one. A hardware-free dry run writes
the exact byte stream to a file:

```powershell
python scripts\send_image.py --image data\test_images\s23_img10.txt --dump frame.bin
```

The script also accepts a JPEG/PNG path (converted with Pillow exactly like
`prepare_data.py`). A transfer takes about 22 ms at 115200 baud plus about
1 ms for classification. The ID stays on the LEDs/displays until the next run.

---

## 8. Measured accuracy

Protocol: for each K, train on images 1…K of every person, test on K+1…10.
All rounding and preprocessing happen offline; the integer SAD makes the
Python golden model and the RTL bit-exact.

| Mode (16×16) | Held-out images | Accuracy |
|---|---:|---:|
| K=5 exemplars (shipped) | 200 | **96.00 % (192/200)** |
| K=5 mean template | 200 | 85.50 % (171/200) |

The regression testbench fails unless the RTL matches 96.00 % *exactly*, and
also verifies the tie-break and a stored-image distance of 0. The trivially
perfect result from matching a stored image to itself is deliberately **not**
reported as accuracy. See `docs/01_spec.md` §4 for the full K sweep.

---

## 9. Cleanup and legacy

All verification code was moved to `legacy/face_recog_vhdl/` in Phase 4 and is
kept there as a frozen reference: its dataset is the source for
`prepare_data.py`, and its docs/manual record how the project started. In
Phase 7 the remaining dead generated artifacts were deleted — 769 MB of old
VCD waveform dumps, the stale GHDL work library and Python bytecode cache.
No verification source is compiled, simulated or synthesized by the current
flow. The controller's reset was also made truly synchronous, matching the
documented design rules.
