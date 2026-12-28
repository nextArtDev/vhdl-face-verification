# VHDL Face Identification — Developer Manual

**Project:** `vhdl-face-verification` — 40-person face identification on a Spartan-6 FPGA

**Toolchain:** Xilinx ISE 14.7 (XST + ISim), VHDL-93, one clock, synchronous reset

**Companion files:** this manual is also available as `docs/MANUAL.pdf` (print version) and the original short overview is `README.md`.

<!--TOC-->

---

## 0. Read this first (the 60-second version)

| Item | Value |
|---|---|
| What it does | Takes one 16×16 grayscale face image and returns **which of 40 people** it is (ID 1…40) plus a confidence number. |
| Task type | **Identification** (always pick the nearest person), *not* verification (accept/reject). |
| Algorithm | Sum of Absolute Differences (SAD) nearest neighbour, lowest person ID wins ties. |
| Data | AT&T/ORL set: 40 people × 10 JPEGs = 400 images, stored in `legacy/face_recog_vhdl/att_faces_jpg/`. |
| Images | 16×16 = 256 pixels, 8-bit grayscale, raster order (`index = y*16 + x`). |
| Templates | 5 training images per person → 40 × 5 = 200 templates → 51,200 bytes in ROM. |
| Accuracy | **96.00 % (192/200)** on held-out images; the RTL matches the Python golden model bit-for-bit. |
| Main module | `rtl/face_id_top.vhd` (core) and `rtl/uart_face_id_top.vhd` (optional PC serial demo). |
| Speed | ≈51.9k clock cycles per classification ≈ 1.04 ms at 50 MHz. |
| Device | Spartan-6 XC6SLX9-2TQG144 (default); 26 of 32 block RAMs used; timing ~109.6 MHz (target 50 MHz). |
| Tests | 11 self-checking VHDL testbenches, all reaching `SIM OK` in GHDL. |
| Simulate fast | `scripts\run_sim_ghdl.bat` from a PowerShell terminal at the repository root. |
| Regenerate data | `python scripts/prepare_data.py` (needs Pillow + numpy). |

**Three things that surprise everyone at first:**

1. Every testbench deliberately ends with `assert false report "SIM OK" severity failure`. A GHDL/ISim run that stops with `assertion failed` **and prints `SIM OK` is a PASS**, not a crash.
2. `rtl/templates_pkg.vhd` is a **generated file** (≈398 KB). Never edit it by hand — regenerate it with `prepare_data.py`.
3. `person_id` and `best_distance` are only valid during the one-cycle `done` pulse. One clock after the FSM returns to `IDLE` it asserts `min_clear`, so the outputs drop to `person_id = 0`, `best_distance = 65,535`. Latch them when `done` is high (the UART demo does exactly that in `result_id`).

---

## 1. What the project is, and how it was developed

### 1.1 Identification, not verification

The task is **identification**: given one 16×16 grayscale face image, return which of 40 enrolled people it is. The answer is always one of the 40 IDs plus a distance value; there is no threshold and no reject option.

A related but different task is **verification** ("is this person X, yes or no?"), which needs an accept/reject threshold. This project does not implement that. The data folder is still named `face_recog_vhdl` for historical reasons, and `legacy/` holds an archived prototype, but nothing in it is compiled or synthesized by the current flow — the design is entirely `rtl/`, `tb/`, `scripts/`, `data/` and `ise/`.

### 1.2 Development phases (useful to explain to a teacher)

The file `docs/_mine.md` records the original phase-by-phase plan, and the git history shows the work was committed in exactly that order:

| Phase | What was done | Evidence in repo |
|---|---|---|
| 0 | Audit of the starting repository; set the project rules (ISE 14.7, VHDL-93 only, `ieee.std_logic_1164` + `ieee.numeric_std`, synchronous design, file I/O only in testbenches, one testbench per entity). | `docs/00_audit.md` |
| 1 | Specification: choose SAD nearest neighbour, 16×16 images, K=5 exemplars vs mean template, accuracy protocol, bit widths, interface, latency/BRAM estimates. | `docs/01_spec.md` |
| 2 | Offline Python preprocessing + golden reference model. | `scripts/prepare_data.py`, `data/` |
| 3 | Core RTL building blocks + one testbench each. | `rtl/{template_rom,abs_diff,sad_accumulator,min_tracker}.vhd`, matching `tb/tb_*.vhd` |
| 4 | Controller and top level. | `rtl/{face_id_fsm,face_id_top}.vhd`, `tb/tb_face_id_top_tb.vhd` |
| 5 | Full 200-image regression, GHDL + ISim command-line drivers. | `tb/face_id_regression_tb.vhd`, `scripts/run_sim_*.bat` |
| 6 | ISE project generation, UCF, successful command-line XST run and resource report. | `scripts/create_ise_project.tcl`, `ise/`, `scripts/xst_check.md` |
| 7 | Optional UART demo, final cleanup and README. | `rtl/{uart_rx,uart_tx,seg7,person_display,uart_face_id_top}.vhd`, `scripts/send_image.py` |

A phase-7 detail worth mentioning: `face_id_fsm.vhd` was changed from an asynchronous to a truly synchronous reset so that *every* RTL block follows the documented design rule; the XST results did not change.

---

## 2. Repository map — what every folder and file is for

```
vhdl-face-verification/
├── README.md                  Short project overview (start here for a summary)
├── docs/
│   ├── MANUAL.md              This manual (readable source)
│   ├── MANUAL.pdf             Print/PDF version of this manual
│   ├── 00_audit.md            Phase-0 audit of the original repository
│   ├── 01_spec.md             Phase-1 specification, algorithm and estimates
│   └── _mine.md               The original phase-by-phase prompt list (how the work was ordered)
├── rtl/                       Synthesizable VHDL-93 — this is the actual design
│   ├── templates_pkg.vhd      GENERATED 200-template constant package (do not edit)
│   ├── template_rom.vhd       Synchronous-read block ROM, flat address
│   ├── abs_diff.vhd           Combinational |a-b| on 8-bit unsigned pixels
│   ├── sad_accumulator.vhd    16-bit sum of up to 256 differences
│   ├── min_tracker.vhd        Minimum distance + person ID, lowest ID wins ties
│   ├── face_id_fsm.vhd        Controller: IDLE → LOAD_QUERY → COMPARE → CMP_LAST → UPDATE_MIN → DONE
│   ├── face_id_top.vhd        Core top level: pixel-stream interface
│   ├── uart_rx.vhd            Optional demo: 8N1 receiver, 16× oversampling
│   ├── uart_tx.vhd            Optional demo: 8N1 transmitter
│   ├── seg7.vhd               Optional demo: hex → 7-segment decoder
│   ├── person_display.vhd     Optional demo: ID → 6 LEDs + two digits
│   └── uart_face_id_top.vhd   Optional demo top level (wraps face_id_top)
├── tb/                        11 self-checking testbenches (textio is allowed here only)
├── scripts/
│   ├── prepare_data.py        Offline preprocessing + Python golden model
│   ├── send_image.py          PC side of the serial demo
│   ├── run_sim_ghdl.bat       GHDL regression driver (fast, no ISE needed)
│   ├── run_sim_isim.bat       ISE ISim regression driver (fuse + isim)
│   ├── create_ise_project.tcl Regenerates the ISE projects from scratch
│   ├── xst_check.md           Recorded real XST run: commands, resources, warnings
│   └── ghdl_work/             Generated GHDL library + per-testbench logs
├── data/                      Generated artifacts, ready to use
│   ├── templates.mem          51,200 hex bytes (one byte per line)
│   ├── templates_pkg.vhd       Exact copy of the RTL package
│   ├── expected_labels.csv    200 rows: "file,person_id"
│   ├── test_images/           200 held-out images, 256 hex lines each
│   └── training_images/       200 stored images (used for the distance-0 self-check)
├── ise/
│   ├── face_id.xise / .gise   ISE project for the core (top face_id_top)
│   ├── face_id.ucf            Core clock constraint + placeholder pins
│   ├── face_id_demo.xise/.gise ISE project for the serial demo
│   └── uart_face_id.ucf       Demo clock constraint + placeholder pins
└── legacy/face_recog_vhdl/    Archived earlier prototype (not compiled; holds the source JPEGs)
    └── att_faces_jpg/         The original 400 JPEGs — the source dataset
```

**Important generated/copied relationships:** `data/templates_pkg.vhd` and `rtl/templates_pkg.vhd` are byte-identical; whichever you change by hand will be overwritten the next time you run `prepare_data.py`. The RTL compiles the `rtl/` copy. The ISE `.xise/.gise/.ucf` files are generated by the Tcl script but are committed so you can open the project directly.

---

## 3. The data and the offline pipeline

### 3.1 The dataset

The AT&T/ORL dataset has 40 subjects (`s01`…`s40` in the generated data; the JPEG folders are `s1`…`s40`), each with 10 grayscale photos. The JPEGs live in `legacy/face_recog_vhdl/att_faces_jpg/`. Nothing is decoded in hardware: Python converts every image once, offline, and the FPGA only sees bytes.

### 3.2 The train/test split (this is what makes the accuracy meaningful)

For each person:

- Images **1…K** (default K=5) are **training** images → stored in ROM as templates.
- Images **K+1…10** are **held-out test** images → never stored for their own person.

With K=5 that gives 40×5 = 200 templates and 40×5 = 200 test images. Because a query is never one of its own templates, the reported 96 % measures generalisation to unseen photos of a known person — not memorisation. Matching a stored image to itself gives distance 0 and is used only as a sanity check in the regression testbench, never as accuracy.

### 3.3 What `scripts/prepare_data.py` does, step by step

1. **CLI parsing.** Defaults: `--size 16`, `--K 5`, `--mode exemplar`, output to `<repo>/data`, dataset auto-detected.
2. **Dataset discovery.** It looks for `att_faces_jpg`, `att_faces_jpgfile`, the legacy path, or the current directory; accepts either `s1/1.jpg` subject folders or flat `s1_1.jpg` names; and prints the structure it found (number of subjects, images per subject, source image format/size).
3. **Image conversion.** For each JPEG: `convert("L")` → grayscale; resize to 16×16 with Pillow `LANCZOS` if needed; flatten to raster order so pixel index = `y*16 + x`; store as `uint8`.
4. **Template building.**
   - `exemplar` mode (default): keep all K training images of a person unchanged → 200 templates. A person's score is the *minimum* SAD over those 5 images (nearest exemplar, **not** the sum over them).
   - `mean` mode: compute `round_half_up(sum/K)` per pixel, clamped to 0…255 → 40 templates. All rounding is offline, so no divider in hardware.
5. **Writing artifacts into `data/`:**
   - `templates.mem`: one two-digit uppercase hex byte per line, all templates concatenated (51,200 lines).
   - `templates_pkg.vhd`: a VHDL-93 package with constants (`IMG_SIZE`, `IMG_PIXELS`, `PERSONS`, `EXEMPLARS`, `TEMPLATES_N`, `PIXEL_W`, `PERSON_ID_W`), the 2-D `TEMPLATES` constant array, and the `PERSON_ID_OF_TEMPLATE` lookup vector.
   - `test_images/sXX_imgYY.txt`: 256 hex lines per held-out image.
   - `training_images/sXX_imgYY.txt`: the same for stored images (used by the regression TB).
   - `expected_labels.csv`: `file,person_id` for the 200 test images.
   - Unless `--no-rtl-copy` is given and the output directory is the default, the package is also copied to `rtl/templates_pkg.vhd` so the RTL always compiles what was just generated.
6. **Validation.** It checks that `templates.mem` has exactly `persons × (K or 1) × pixels` lines.
7. **Golden model.** It reads the generated files *back from disk* (so it validates the artifacts, not just the in-memory arrays), runs a pure-Python integer SAD nearest-neighbour classifier with the same lowest-ID tie-break, and prints accuracy. It also computes the *other* mode on the same test images as a cross-check.

### 3.4 Commands (PowerShell, from the repository root)

```powershell
pip install pillow numpy
python scripts/prepare_data.py
```

Typical output (default settings):

```
=== Dataset structure detected ===
  root             : ...\legacy\face_recog_vhdl\att_faces_jpg
  subjects         : 40 (IDs 1..40)
  images/subject   : min=10, max=10, total=400
...
=== Golden reference model (pure Python integer SAD) ===
  selected mode : exemplar, K=5, size=16x16
  templates     : 200 (40 persons x 5)
  test images   : 200 (held out: images 6..10 of each person)
  accuracy      : 96.00% (192/200)
  cross-check   : mean mode = 85.50% (171/200)
```

Useful variants:

```powershell
python scripts/prepare_data.py --K 5 --size 16 --mode exemplar
python scripts/prepare_data.py --mode mean                 # 40 mean templates
python scripts/prepare_data.py --dataset path\to\att_faces_jpg
python scripts/prepare_data.py --out-dir some\other\dir    # experiment; no RTL copy
python scripts/prepare_data.py --no-rtl-copy               # leave rtl/ untouched
```

**Warning:** the committed testbenches and `expected_labels.csv` assume the default 16×16 / K=5 / exemplar configuration. If you change `--size`, `--K` or `--mode`, you must regenerate the data **and** update the testbench expectations (e.g. `GOLDEN_CORRECT`, `GOLDEN_TOTAL`, `TEST_DIR` in `face_id_regression_tb.vhd`) and the UART script's 256-byte assumption.

### 3.5 File formats at a glance

| File | Format |
|---|---|
| `data/templates.mem` | 51,200 lines, each two hex digits (`2E` = 46). One byte per pixel. |
| `data/test_images/s01_img06.txt` | 256 lines of two hex digits; the query image in raster order. |
| `data/expected_labels.csv` | Header `file,person_id`, then e.g. `s01_img06.txt,1`. |
| `rtl/templates_pkg.vhd` | `TEMPLATES(t)(p)` = pixel `p` of template `t`; `PERSON_ID_OF_TEMPLATE(t)` = person (6-bit binary string). |

---

## 4. The classification algorithm and its mathematics

### 4.1 The core formula

For a query image `Q` and a stored template `T`, both 256 bytes:

```
SAD(Q,T) = Σ(p=0..255) | Q[p] − T[p] |
```

The template with the smallest SAD wins and its person number is the output. If two templates have the same distance, the one belonging to the **lowest person ID** wins (templates are scanned in ascending person order and `min_tracker` only replaces on a strict `<`).

There is **no threshold**. The design always answers 1…40; `best_distance` is a confidence measure (small = likely correct).

### 4.2 Why SAD, why 16×16, why 5 exemplars — the justifications

- **SAD** is pure integer arithmetic: 8-bit subtract, absolute value, 16-bit add, 16-bit compare. No `real`, no floating point, no multiplier, no divider. That makes it bit-exact, so the Python model and the RTL can be compared exactly (any mismatch is a bug), and it fits a small Spartan-6 and VHDL-93. PCA/eigenfaces or a CNN would need linear algebra/fixed-point MAC arrays and are out of scope for ISE 14.7 on this device.
- **16×16** gives the best measured multi-exemplar accuracy on this set (96.00 %, tied with 24×24, better than 8×8's 91 % and 32×32's 94.5 %), keeps the serial loop short and makes the arithmetic exact in 16 bits.
- **K=5 exemplars** raises accuracy from 85.50 % (mean template) to 96.00 % — 29 more correct answers out of 200 — at the cost of 40 KB more ROM (about ten spare BRAMs). The nearest-exemplar rule (minimum over the 5 images) preserves true nearest-neighbour behaviour; summing distances would reward "consistent" people instead.

Measured sweep (held-out images, 16×16):

| K | Test images | Mean template | K exemplars |
|---:|---:|---:|---:|
| 1 | 360 | 74.72 % (269/360) | 74.72 % (269/360) |
| 2 | 320 | 83.75 % (268/320) | 85.31 % (273/320) |
| 3 | 280 | 84.29 % (236/280) | 88.21 % (247/280) |
| 4 | 240 | 83.75 % (201/240) | 92.50 % (222/240) |
| **5 (shipped)** | **200** | **85.50 % (171/200)** | **96.00 % (192/200)** |

(Values come from `docs/01_spec.md`; Phase 2's `prepare_data.py` reproduces the K=5 row exactly.)

### 4.3 The 16-bit overflow proof (a good thing to say out loud)

One absolute difference is at most 255. With 256 pixels:

```
max SAD = 256 × 255 = 65,280  <  65,536 = 2^16
```

So a 16-bit accumulator can never wrap, and no saturation logic or overflow flag is needed. `sad_accumulator.vhd` checks this at elaboration time with a concurrent assertion:

```vhdl
assert (2 ** ACC_W - 1) >= N * (2 ** DATA_W - 1)
  report "sad_accumulator: accumulator too narrow ..." severity failure;
```

The "empty" minimum in `min_tracker` is all ones (65,535), which is strictly greater than 65,280, so the first valid template always registers as the new minimum.

### 4.4 Latency

One serial SAD datapath, one pixel pair per clock:

| Phase | Cycles (K=5) | Time @ 50 MHz |
|---|---:|---:|
| Load 256 query pixels | 256 | 5.12 µs |
| Compare 200 templates × 256 pixels + pipeline drain + min update (≈258/template) | ≈51,600 | ≈1.03 ms |
| Done / return to idle | ≈2 | 40 ns |
| **Total** | **≈51.9k** | **≈1.04 ms** |

Mean mode (40 templates) would be ≈10.6k cycles ≈ 0.21 ms. A future 4-pixel-wide variant (`PIXELS_PER_CLK_G = 4`) is reserved but not implemented; the RTL asserts at elaboration that only 1 is allowed.

---

## 5. Hardware architecture — the main function, step by step

### 5.1 Block diagram

```
                         clk, rst (synchronous)
                                  │
        ┌─────────────────────────┼──────────────────────────────┐
        │                         │                              │
   pixel_i / pixel_valid      face_id_fsm                  (control signals:
        │                  (6-state controller)            load_we, acc_clear,
        │                         │                         acc_enable, min_clear,
        ▼                         │                         min_valid, addresses)
  256×8 query RAM  ◄──────────────┤                              │
   (distributed)                  │                              │
        │  query_dout             │ rom_addr = t & p              │
        ▼                         ▼                              │
     abs_diff  ◄──────────  template ROM  (51200×8, BRAM)         │
     |a-b|                  from templates_pkg                   │
        │ diff                    │ rom_dout                     │
        ▼                         │                              │
   sad_accumulator (16-bit)  ◄────┘                              │
        │ sad_sum                                                │
        ▼                                                        │
   min_tracker ◄────── PERSON_ID_OF_TEMPLATE(t) ─────────────────┘
        │
        ├──► person_id[5:0]   (1…40; 0 while idle)
        └──► best_distance[15:0]
   face_id_fsm ──► done (one-clock pulse)
```

`face_id_top.vhd` is the top of the core: it instantiates the FSM, the query RAM, the ROM, the absolute-difference block, the accumulator and the min tracker, and wires the control signals from the FSM. All blocks use the same `clk` and the same synchronous, active-high `rst`.

### 5.2 `face_id_top` interface

| Port | Direction | Width | Meaning |
|---|---|---|---|
| `clk` | in | 1 | Single system clock (50 MHz by default in the UCF). |
| `rst` | in | 1 | Synchronous active-high reset (not asynchronous). |
| `start` | in | 1 | One-clock pulse in IDLE begins a classification; ignored while busy. |
| `pixel_i` | in | 8 | One query pixel, presented with `pixel_valid`, in raster order 0…255. |
| `pixel_valid` | in | 1 | Qualifies `pixel_i`; exactly 256 pulses expected per query. |
| `done` | out | 1 | One-clock pulse when the result is ready. |
| `person_id` | out | 6 | Winning identity 1…40 (0 while idle/reset). |
| `best_distance` | out | 16 | SAD of the winning template. |

Handshake: pulse `start` → stream 256 pixels → wait for `done` → read `person_id` and `best_distance`. **Read them during the `done` pulse**: `face_id_fsm` keeps `min_clear_o` asserted in IDLE, so one clock after returning to IDLE the min tracker is cleared (`person_id = 0`, `best_distance = 65,535`). The spec's "outputs hold until next start/reset" wording is not what the RTL does; the optional UART wrapper latches `result_id` itself so the LEDs/display hold the last answer.

### 5.3 The building blocks

**`template_rom.vhd`** — synchronous-read ROM. The generated 2-D constant `TEMPLATES(t)(p)` is flattened *once at elaboration* into a 1-D constant array `ROM(0 … 51199)`; a single flat address indexing a constant array is the form XST most reliably infers as block RAM. Address = `template_index × 256 + pixel_index`; the address is captured on a rising edge and `dout_o` is registered, giving a one-cycle read latency. Addresses ≥ 51,200 return `0x00`. The file also documents how to replace this with a CORE Generator `.coe` BRAM if synthesis ever fails to infer a ROM.

**`abs_diff.vhd`** — purely combinational `y = |a − b|` using `ieee.numeric_std` integer arithmetic, exact for every input pair. No clock, no state, no latches.

**`sad_accumulator.vhd`** — synchronous 16-bit accumulator. `clear` (priority) zeroes it, `enable` adds `|a−b|`. Width math in §4.3.

**`min_tracker.vhd`** — keeps `(min_dist, person_id)`. `clear`/`rst` set min = 65,535 and ID = 0. On `valid = '1'`, it replaces the incumbent only when `dist_i < min_reg` (strict); equal distances are ignored, which implements the lowest-ID-wins tie-break because templates are scanned from person 1 upward.

**`face_id_fsm.vhd`** — the controller. It holds the state, the load counter, the pixel index, the template index and `cmp_valid`, and generates all combinational control/address signals. `busy_o` is 0 only in IDLE; `state_debug_o` encodes the state as 000 IDLE / 001 LOAD_QUERY / 010 COMPARE / 011 CMP_LAST / 100 UPDATE_MIN / 101 DONE for waveform debugging (left unconnected at the top level, but you can probe it on the FSM in a simulator).

### 5.4 The six states and what each one does

| State | Duration (default) | Actions on the rising edge / outputs |
|---|---|---|
| `IDLE` | 1+ clocks | Waits for `start`. `min_clear = 1` (min tracker reset). On `start` → `LOAD_QUERY`. |
| `LOAD_QUERY` | 256 clocks | `load_we = pixel_valid`; on each valid pixel, `pixel_count` is used as the write address of the query RAM. On the 256th pixel (`load_count = 255`) → `COMPARE`, and `pixel_idx`/`template_idx` are zeroed, `cmp_valid = 0`. |
| `COMPARE` | 256 clocks per template | Presents `rom_addr = template_idx & pixel_idx` and `pixel_addr = pixel_idx`; `cmp_valid = 1` after the first edge, so the accumulator adds the *previously captured* pixel difference each edge; `pixel_idx` increments 0→255. On `pixel_idx = 255` → `CMP_LAST`. |
| `CMP_LAST` | 1 clock per template | Keeps the address at pixel 255 and asserts `acc_enable = 1` to accumulate the final (255th) pixel difference — the pipeline drain. → `UPDATE_MIN`. |
| `UPDATE_MIN` | 1 clock per template | `min_valid = 1` so `min_tracker` latches `(sad_sum, PERSON_ID_OF_TEMPLATE(template_idx))`; resets `pixel_idx = 0`, increments `template_idx`. After template 199 → `DONE`, else → `COMPARE` for the next template. |
| `DONE` | 1 clock | `done = 1`; results are valid. → `IDLE`. |

Control-signal truth table (from `face_id_fsm.vhd`):

| Signal | Asserted when |
|---|---|
| `load_we_o` | state = LOAD_QUERY and `pixel_valid = '1'` |
| `acc_clear_o` | state = LOAD_QUERY or UPDATE_MIN |
| `acc_enable_o` | (state = COMPARE and `cmp_valid = '1'`) or state = CMP_LAST |
| `min_clear_o` | state = IDLE |
| `min_valid_o` | state = UPDATE_MIN |
| `done_o` | state = DONE |
| `rom_addr_o` | `template_idx & pixel_idx` during COMPARE/CMP_LAST, else 0 |

### 5.5 Cycle-by-cycle walkthrough of one classification (the core "main function")

This is the part to explain slowly to your teacher:

1. **Reset / idle.** `rst = '1'` puts the FSM in IDLE and clears the counters, `cmp_valid`, the accumulator and the min tracker. `person_id = 0`.
2. **Start.** While in IDLE, a one-clock `start = '1'` moves the FSM to LOAD_QUERY.
3. **Load the query (256 clocks).** On each clock where `pixel_valid = '1'`, `query_mem[pixel_count] <= pixel_i`. After the 256th pixel, the FSM moves to COMPARE and sets `pixel_idx = 0`, `template_idx = 0`, `cmp_valid = 0`.
4. **Compare template 0 (256 clocks).** Each clock presents the address `template_idx & pixel_idx` to both the query RAM and the ROM. Because both memories are synchronous, the data for pixel *p* appears on their outputs *after* the edge that captured address *p*. Therefore the accumulator adds the difference for pixel *p* on the **next** edge. That is why `cmp_valid` is 0 on the first COMPARE edge: there is no valid difference to add yet. Over the 256 COMPARE clocks, pixels 0…254 are accumulated.
5. **CMP_LAST (1 clock).** At this edge the memories capture address 255 again (the control outputs still hold `template_idx & 255` in CMP_LAST), and `acc_enable = 1` adds the 255th pixel's difference. This is the one-cycle pipeline drain; without it the last pixel would be lost. Now `sad_sum` holds the complete SAD for template 0.
6. **UPDATE_MIN (1 clock).** `min_valid = 1` makes `min_tracker` compare `sad_sum` with the current minimum. The person ID comes from `PERSON_ID_OF_TEMPLATE(0)` — a lookup in the generated package, so there is **no divider by K in hardware**. `pixel_idx` is reset and `template_idx` becomes 1.
7. **Repeat steps 4–6 for templates 1…199** (258 clocks each). Because the scan is ascending in person order and `min_tracker` uses a strict `<`, ties automatically go to the lowest person ID.
8. **DONE (1 clock).** After template 199's UPDATE_MIN, `done` pulses for one clock. `person_id` (1…40) and `best_distance` (the winning SAD) are valid then and hold until the next run. The FSM returns to IDLE and re-arms `min_clear`.

**Exact cycle budget:** `256 (load) + 200 × 256 (compare) + 200 × 1 (drain) + 200 × 1 (update) + 1 (done) = 51,857 active clocks ≈ 1.037 ms at 50 MHz`, plus the following IDLE cycle — hence "≈51.9k cycles / 1.04 ms" in the documentation. Pure compare work is 51,200 clocks (1.024 ms), query loading 5.12 µs and control overhead ≈401 clocks (≈8 µs).

### 5.6 Why the design is synthesizable in ISE 14.7

- VHDL-93 only: explicit sensitivity lists, no `process(all)`, no `std.env`, no VHDL-2008 constructs.
- Only `ieee.std_logic_1164` and `ieee.numeric_std` in RTL; no `std_logic_arith` / `std_logic_unsigned`.
- `std.textio` appears **only in testbenches**, never in synthesizable code.
- One clock, synchronous reset in every sequential process, no latches, no tri-states, no vendor attributes or IP primitives.
- No dynamically indexed 2-D package constant: the ROM flattens it once into a 1-D array.
- Elaboration-time assertions catch bad generics (accumulator too narrow, `PIXELS_PER_CLK_G ≠ 1`, impossible baud clocks).

---

## 6. The optional UART demo (how the PC talks to the FPGA)

`uart_face_id_top.vhd` wraps the core so a PC can send an image over a serial cable and get the answer back, while the board shows it on LEDs and two 7-segment displays.

**Protocol (8N1, LSB first, 115200 baud, 50 MHz clock by default):**

```
PC  → FPGA :  A5 5A  <256 pixel bytes, raster order y*16+x>
FPGA → PC :  'tens' 'ones' LF        (e.g. "07\n" for person 7)
```

The first header byte is ignored; the second (`5A`) pulses `start`; the following 256 bytes are streamed in as `pixel_i` with one `pixel_valid` each. The wrapper's FSM is `WAIT_HDR1 → WAIT_HDR2 → LOAD_IMAGE → CLASSIFY → REPLY → WAIT_HDR1`. A bad second header byte resynchronises to WAIT_HDR1.

**Serial blocks:**

- `uart_rx.vhd`: two-flop synchroniser for the asynchronous input; a falling edge starts a frame; the start bit is checked at its centre (8 oversampling ticks) to reject glitches; each data bit is sampled at its centre every 16 ticks; the frame is accepted only if the stop bit is '1'. At 50 MHz / 115200 baud: `CLKS_PER_BIT_C = 434`, `TICK_DIV_C = 434/16 = 27` clocks per tick (16 ticks per bit), giving 0.47 % baud error. `data_o`/`valid_o` are registered; `valid_o` is a one-clock strobe. Elaboration assertions require ≥32 clocks per bit and ≥1 clock per tick.
- `uart_tx.vhd`: 8N1, LSB first, one start bit, eight data bits, one stop bit; each bit lasts 434 clocks, so one byte takes 4,340 clocks ≈ 86.8 µs. `done_o` is a one-clock end-of-frame pulse the wrapper uses to send the next reply byte.
- `person_display.vhd` + `seg7.vhd`: the 6-bit ID goes straight to six LEDs; integer `/10` and `rem 10` produce two digits, fed to a combinational active-high (common-cathode) 7-segment decoder. For a common-anode board, invert the seven outputs.

**PC side (`scripts/send_image.py`):**

```powershell
pip install pyserial
python scripts\send_image.py --list
python scripts\send_image.py --port COM7 --image data\test_images\s01_img06.txt
python scripts\send_image.py --image data\test_images\s23_img10.txt --dump frame.bin
```

`--dump` is a hardware-free dry run: it writes the exact 258-byte frame and prints the expected label from `data/expected_labels.csv` (it does **not** open a serial port, so pyserial is not needed). Other options: `--baud` (default 115200), `--size` (default 16, for non-text inputs), `--timeout` (default 5 s). The serial path validates that the reply is exactly two ASCII digits plus LF and computes `person = (d1−48)×10 + (d2−48)`. The script also accepts a JPEG/PNG and converts it exactly like `prepare_data.py` (Pillow ≥13 uses `get_flattened_data()` instead of `getdata()`). A transfer is ~22 ms at 115200 baud plus ~1 ms for classification and ~0.26 ms for the reply; the ID stays on the display until the next run.

---

## 7. Testbenches and how simulation works

### 7.1 The 11 testbenches

| Testbench | What it checks |
|---|---|
| `tb_abs_diff.vhd` | All 65,536 input pairs of `|a-b|`, 0 mismatches. |
| `tb_sad_accumulator.vhd` | clear/enable/priority, accumulated sums, no overflow. |
| `tb_min_tracker.vhd` | minimum tracking, clear/reset, strict `<` tie behaviour. |
| `tb_template_rom.vhd` | Synchronous read latency and known template bytes. |
| `tb_face_id_top_tb.vhd` | One held-out image end-to-end with expected label asserted. |
| `face_id_regression_tb.vhd` | All 200 held-out images; exact 192/200; tie-break; stored-image distance 0. |
| `tb_uart_rx.vhd` | Framing, LSB order, valid strobe, rejected bad stop bit. |
| `tb_uart_tx.vhd` | Start/data/stop bit order and timing. |
| `tb_seg7.vhd` | All 16 hex patterns → segment bits. |
| `tb_person_display.vhd` | ID → LEDs and two BCD digits. |
| `tb_uart_face_id_top.vhd` | Full header → 256 pixels → classification → ASCII reply. |

Six core tests + five serial tests = 11. Coverage counts worth quoting:

| Testbench | Vectors / checks |
|---|---|
| `tb_abs_diff` | all 65,536 input pairs |
| `tb_sad_accumulator` | ramp sum 1,920 and worst-case 65,280 over 2 × 256 clocks, plus control checks |
| `tb_min_tracker` | 9 driven vectors + reset/clear/tie cases |
| `tb_template_rom` | all 51,200 addresses against `data/templates.mem` |
| `tb_face_id_top_tb` | 200 template→person mappings + one image (independently recomputed golden SAD 5,681 for `s01_img06.txt`) |
| `face_id_regression_tb` | 200 held-out images + tie-break + distance-0 |
| `tb_uart_rx` | 6 good frames + 1 deliberately corrupted stop bit |
| `tb_uart_tx` | 4 frames decoded bit-by-bit (LSB first) |
| `tb_seg7` | all 16 nibbles |
| `tb_person_display` | IDs 0, 1, 9, 10, 25, 40, 63 |
| `tb_uart_face_id_top` | one image → 3 ASCII reply bytes + LEDs + digits (~23.7 ms sim time) |

All stimuli/expectations are computed independently in the TBs (either from integer models or by reading the generated files), so they are real self-checks, not echoes of the DUT. `face_id_regression_tb.vhd` reads `data/test_images/*.txt` and `data/expected_labels.csv` with VHDL-93 `textio`. Its `resolved_path` function tries the current directory, then `../`, then `../../`, so textio paths work both from the repository root (GHDL) and from the `ise/` directory (ISE/ISim). It runs the DUT at 250 MHz (`CLK_HALF = 2 ns`) to keep simulation time short, with `DELTA = 1 ns` between transactions. A harmless `NUMERIC_STD.TO_INTEGER: metavalue detected, returning 0` warning at time 0 appears in the three textio-heavy logs; it is not a failure.

### 7.2 The `SIM OK` trick (important!)

VHDL-93 has no `std.env.stop` / `finish`, so the testbenches deliberately terminate with:

```vhdl
assert false report "SIM OK" severity failure;
```

Therefore the simulator prints something like:

```
tb_abs_diff.vhd:70:5:(assertion failure): SIM OK
ghdl:error: assertion failed
ghdl:error: simulation failed
```

**That is the success signal.** The driver scripts use `findstr /C:"SIM OK"` to detect it and `findstr /C:"FAIL:"` to detect a real self-check failure. If you run a testbench by hand and see this "error", look at the report text before worrying.

A real regression log contains, for example:

```
face_id_regression_tb: tie-break PASS (lowest person ID wins)
face_id_regression_tb: stored training image PASS (person 1, distance 0)
face_id_regression_tb: accuracy = 192/200 = 96%
face_id_regression_tb: PASS: matched the Python golden model exactly
face_id_regression_tb: (assertion failure): SIM OK
```

### 7.3 GHDL driver, command by command (`scripts/run_sim_ghdl.bat`)

1. `ROOT=%~dp0..` and `cd /d "%ROOT%"` — make paths relative to the repository root.
2. Delete and recreate `scripts/ghdl_work/` (the work library and logs).
3. `STD=--std=93c` (VHDL-93 with GHDL's comment extension).
4. `ghdl -a %STD% --workdir=...` on the 12 RTL files in dependency order, starting with `templates_pkg.vhd`; then analyze all 11 testbenches.
5. For each testbench: `ghdl -e` (elaborate), `ghdl -r` (run) with output redirected to `scripts/ghdl_work/<tb>.log`, then check `SIM OK` is present and `FAIL:` is absent.
6. Print the summary. Exit 0 on success, 1 on any failure.

Run it from any directory with `scripts\run_sim_ghdl.bat` (it changes directory itself), but a VS Code integrated terminal at the repository root is the usual place.

**ISim driver (`scripts/run_sim_isim.bat`)** does the same with `fuse -ieee v93 -oe <exe> -work work <RTL> tb\<tb>.vhd` and `isim -nologo -c <exe>`, logging to `scripts/isim_work/*.log`. **Caveat on the recorded machine:** ISE 14.7 at `J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\` has `xst.exe`, `xtclsh.exe` and `fuse.exe` but **no `isim.exe`**, so the ISim driver was never validated there. Use the GHDL driver unless you install the ISim component.

---

## 8. How to run the project inside VS Code

### 8.1 Install the tools (one time)

1. **Python 3** (3.12 on this machine). Check: `python --version`.
2. **Python packages:** `pip install pillow numpy` (needed by `prepare_data.py`) and `pip install pyserial` (only needed for the real UART demo). On this machine Pillow 13.0.0 and numpy 2.5.4 are installed; `pyserial` is **not** yet installed.
3. **GHDL** (6.0.0 on this machine) on `PATH`. Check: `ghdl --version`. This is enough to simulate and verify everything without ISE.
4. **Xilinx ISE 14.7** only if you need synthesis or the ISE GUI: installed at `J:\ISE\iseinstall\14.7\ISE_DS\ISE` on this machine.
5. Recommended VS Code extensions: **Python** (Microsoft) and a VHDL language server / syntax extension (e.g. "VHDL" by aleep). Neither is required — the flow is command-line based.

### 8.2 Open the project

In VS Code: `File → Open Folder…` → select `vhdl-face-verification`. Open a **PowerShell** integrated terminal (keyboard shortcut: Ctrl with the backtick key) — the scripts are Windows batch files and the commands in this manual are PowerShell syntax. All commands below assume the terminal is at the repository root.

### 8.3 Recipe A — verify the shipped project (fastest, no ISE)

```powershell
scripts\run_sim_ghdl.bat
```

You should see `=== SIMULATION SUMMARY ===`, `All 11 testbenches reached SIM OK`, and `Regression: 192/200 = 96%`. Logs: `scripts\ghdl_work\*.log`. If a test fails, the driver prints `FAIL: <tb> did not reach SIM OK` and dumps that TB's log.

### 8.4 Recipe B — regenerate the data and the golden model

```powershell
python scripts\prepare_data.py
```

Then confirm the RTL package was synced (the output prints `synced RTL package: rtl/templates_pkg.vhd`) and rerun Recipe A. The regression must still report 192/200.

### 8.5 Recipe C — run one testbench manually (debugging)

```powershell
$env:WORK = "scripts\ghdl_work"
# If the work library does not exist yet, create it:
if (-not (Test-Path $env:WORK)) { New-Item -ItemType Directory $env:WORK }
ghdl -a --std=93c --workdir=$env:WORK rtl\templates_pkg.vhd rtl\template_rom.vhd rtl\abs_diff.vhd rtl\sad_accumulator.vhd rtl\min_tracker.vhd rtl\face_id_fsm.vhd rtl\face_id_top.vhd
ghdl -a --std=93c --workdir=$env:WORK tb\tb_abs_diff.vhd
ghdl -e --std=93c --workdir=$env:WORK tb_abs_diff
ghdl -r --std=93c --workdir=$env:WORK tb_abs_diff
```

Expect `PASS: abs_diff exhaustive 65536 input pairs, 0 mismatches` followed by the `SIM OK` assertion failure — which means success.

### 8.6 Recipe D — the serial demo without hardware

```powershell
python scripts\send_image.py --image data\test_images\s23_img10.txt --dump frame.bin
```

This prints the expected ID and writes a 258-byte `frame.bin` (header `A5 5A` + 256 pixels). For a real board: `python scripts\send_image.py --list` to find the COM port, then `python scripts\send_image.py --port COM7 --image data\test_images\s01_img06.txt`.

### 8.7 Common VS Code pitfalls

| Symptom | Cause / fix |
|---|---|
| `assertion failed ... SIM OK` | Not a bug — that is how the TBs stop. Success. |
| `ghdl: cannot open ... work-obj93.cf` | Run from the repo root or always pass `--workdir=...`. |
| TB cannot find `data/test_images/...` | Run from the repo root; the TB also tries `../` and `../../` for ISE. |
| `ModuleNotFoundError: serial` | Install pyserial, or use `--dump` for the hardware-free dry run. |
| Accuracy changes from 192/200 | You changed `--K/--size/--mode` or edited a generated file; regenerate consistently. |
| PowerShell treats `>` as redirection | Quote arguments or use the provided `.bat` drivers. |

---

## 9. How to run the project in Xilinx ISE 14.7

### 9.1 Paths on this machine

```
ISE root   : J:\ISE\iseinstall\14.7\ISE_DS\ISE
xtclsh.exe : J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe
xst.exe    : J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xst.exe
fuse.exe   : J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\fuse.exe
isim.exe   : NOT PRESENT (see §7.3)
```

Adjust the path if your ISE is installed elsewhere.

### 9.2 Generate (or regenerate) the ISE projects

From a PowerShell terminal at the repository root:

```powershell
# Core project: ise/face_id.xise, top face_id_top, ise/face_id.ucf
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl

# Optional serial demo: ise/face_id_demo.xise, top uart_face_id_top
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl . xc6slx9 tqg144 -2 demo
```

Usage: `xtclsh scripts/create_ise_project.tcl [root] [device] [package] [speed] [core|demo]`. Defaults: root = parent of `scripts/`, device = `xc6slx9`, package = `tqg144`, speed = `-2`, variant = `core`. The script deletes and recreates the project, so it is safe to re-run after adding/removing source files. It sets family Spartan6, preferred language VHDL, XST synthesis, ISim simulator; adds the 7 core RTL files (plus 5 demo files for `demo`) to the **Implementation** view, the UCF, and all 11 testbenches to the **Simulation** view only; then sets the top and saves.

### 9.3 Using Project Navigator (GUI)

1. Open `ise\face_id.xise` (or `ise\face_id_demo.xise`) in **ISE Project Navigator**.
2. In the **Sources** pane, confirm the top module is `face_id_top` (core) or `uart_face_id_top` (demo). Testbenches are visible only when the view filter is set to **Simulation**.
3. Select the top module and run **Synthesize – XST**. With the shipped sources this gives 0 errors and 0 warnings for the core.
4. To implement on a real board, first edit the UCF (§9.4), then run **Translate / Map / Place & Route** and generate the bitstream. XST ignores the UCF; the physical tools enforce it.
5. For simulation in the GUI, switch to the Simulation view, select a testbench, and run **Simulate Behavioral Model** with ISim. Remember the `SIM OK` assertion trick from §7.2.

### 9.4 Constraints (`ise/*.ucf`)

```
TIMESPEC "TS_clk" = PERIOD "clk" 20 ns HIGH 50%;   -- 50 MHz
NET "clk"  LOC = "Pxx" | IOSTANDARD = LVCMOS33;    -- placeholder pin
...
```

- The clock period is the **only** real constraint; all `LOC = "Pxx"` values are placeholders. **NGDBuild/MAP/PAR will fail until you replace them with your board's real pins.**
- To change frequency, edit *both* the UCF period (`period_ns = 1000 / frequency_MHz`) **and** the `CLK_HZ_G` generic in `rtl/uart_face_id_top.vhd` (the serial demo uses it for baud generation; `BAUD_G` defaults to 115200).
- The core UCF leaves the pixel stream unconstrained on purpose (it comes from a PC test harness in the lab); add `NET pixel_i<0..7>` and `NET pixel_valid` statements if you wire it to real pins.
- Segment outputs are active-high (common cathode); invert for common-anode displays.

### 9.5 Command-line XST recipe (recorded, exact)

The project is generated, but you can also synthesize standalone. In a scratch directory:

1. Write `face_id.prj` with one `work <path>` line per RTL file in dependency order (`templates_pkg.vhd` first, then `template_rom.vhd`, `abs_diff.vhd`, `sad_accumulator.vhd`, `min_tracker.vhd`, `face_id_fsm.vhd`, `face_id_top.vhd`). XST 14.7 accepts `[library] file_name`; the `vhdl work "..."` form is rejected (`Xst:2750`).
2. Write `face_id.xst`:

```
run
-ifn face_id.prj
-ifmt vhdl
-ofn face_id.ngc
-ofmt NGC
-p xc6slx9tqg144-2
-top face_id_top
-opt_mode Speed
-opt_level 1
-iuc NO
-keep_hierarchy NO
-rtlview Yes
-ram_extract Yes
-rom_extract Yes
-rom_style Block
-hdl_compilation_order user
```

3. Run:

```powershell
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xst.exe' -ifn face_id.xst -ofn face_id.srp
```

For the demo variant use all 12 RTL files and `-top uart_face_id_top`.

### 9.6 Recorded synthesis results (XC6SLX9-2TQG144, 50 MHz target)

| Run | Errors | Warnings | Registers | LUTs | BRAMs | Min period |
|---|---:|---:|---:|---:|---:|---|
| Core `face_id_top` | 0 | 0 | 62 | 140 | 26 (81 %) | 9.124 ns → 109.598 MHz |
| Demo `uart_face_id_top` | 0 | 2 | 139 | 254 | 26 (81 %) | 9.124 ns → 109.598 MHz |

Three memories were inferred: a 51200×8 read-only ROM (templates), a 256×8 dual-port RAM (query image) and a 256×6 read-only ROM (`PERSON_ID_OF_TEMPLATE`). All mapped to block RAM (25 × RAMB16BWER + 2 × RAMB8BWER), none to distributed RAM — contrary to the early estimate that the query buffer would use ~32 LUTs. The design is BRAM-bound: 26 of 32 BRAMs used. Mean mode (40 templates) would free about 10 BRAMs at the cost of accuracy. The two demo warnings are benign: reply bytes are ASCII, so two TX shift-register bits are constant zero and get trimmed.

### 9.7 ISim command line

If `isim.exe` is available on your machine:

```powershell
scripts\run_sim_isim.bat
```

It uses `fuse -ieee v93` to elaborate each TB and `isim -nologo -c` to run it, writing logs to `scripts/isim_work/*.log`, and applies the same `SIM OK` / `FAIL:` checks as the GHDL driver. If `isim.exe` is missing (as on the recorded machine), use `scripts\run_sim_ghdl.bat` instead — the VHDL is the same and fully VHDL-93 compatible.

---

## 10. Developer notes: everything to know and be ready to explain

### 10.1 Design decisions and their reasons

| Decision | Why it is defensible |
|---|---|
| SAD nearest neighbour | Integer-only, bit-exact, no multiplier/divider/floating point; Python model can be compared exactly; fits a small Spartan-6. |
| 16×16 grayscale | Best measured accuracy on this dataset; 256×255 = 65,280 fits a 16-bit accumulator exactly. |
| 5 exemplars per person | 96 % vs 85.5 % for a mean template; nearest-exemplar keeps true nearest-neighbour semantics. |
| Held-out test split | Accuracy measures generalisation to unseen photos, not memorisation. |
| One serial SAD lane | Simple, deterministic, ~1 ms per image is fast enough; a 4-lane variant is reserved as a generic but not implemented. |
| Generated constant package + flat ROM | A single flat address on a 1-D constant array is the form XST reliably infers as block RAM; a `.coe` BRAM is the documented fallback. |
| `PERSON_ID_OF_TEMPLATE` lookup | Avoids a divide-by-K (5 is not a power of two) in hardware. |
| `CMP_LAST` state | One-cycle drain of the registered RAM/ROM pipeline so the 256th pixel is not lost. |
| Synchronous reset everywhere, VHDL-93 only | Required by ISE 14.7 / XST; no latches, no tri-states, no VHDL-2008 constructs, textio only in TBs. |
| Strict `<` in `min_tracker` | Implements "lowest person ID wins ties" without extra logic. |
| `SIM OK` failing assert | VHDL-93 has no `finish`/`stop`; a deliberate failing assertion is the portable way to end a simulation with a visible message. |

### 10.2 Known limitations / honest caveats

- The UCF pin locations are placeholders — no real board is wired out of the box.
- There is no accept/reject policy; `best_distance` is informational only.
- The UART demo needs pyserial and a real USB-UART adapter for hardware use; `--dump` works without any hardware.
- `PIXELS_PER_CLK_G = 4` is deliberately not implemented (elaboration assertion fails).
- `rtl/templates_pkg.vhd` and `data/templates_pkg.vhd` are generated; hand edits are lost on regeneration.
- Changing `--size`, `--K` or `--mode` requires regenerating data **and** updating testbench expectations and the PC script's 256-byte assumption.
- The recorded ISE installation lacks `isim.exe`, so the ISim driver is untested there; GHDL is the verified simulator.
- The design is storage-bound (26/32 BRAMs). Mean mode trades ~10 BRAMs for ~10.5 points of accuracy.

### 10.3 Likely questions from your teacher (with answers)

1. **What is the difference between verification and identification here?** Identification answers "which of 40 people is this?" by always returning the nearest person; verification would answer "is this person X?" with an accept/reject threshold. This design is identification, so `best_distance` is informational.
2. **How do you compute the distance?** `SAD = Σ|Q[p] − T[p]|` over 256 pixels; the smallest total wins.
3. **How are ties broken?** Lowest person ID. Templates are scanned in ascending order and `min_tracker` updates only on a strict `<`.
4. **Why can't the 16-bit accumulator overflow?** Max possible sum is 256 × 255 = 65,280 < 65,536. An elaboration assertion enforces this.
5. **Why not store just one mean image per person?** It scores 85.5 % vs 96 % for 5 exemplars; the extra ROM (~10 BRAMs) is affordable on the LX9.
6. **Why 16×16?** Best measured accuracy, exact 16-bit arithmetic, short serial loop, small ROM.
7. **How is the image stored in the FPGA?** As a generated VHDL constant array, inferred by XST as a 51,200×8 synchronous block ROM; `templates.mem` is the same data in hex for tools/CORE Generator.
8. **How does the FSM work?** IDLE → LOAD_QUERY (256 pixels) → COMPARE (256 clocks/template) → CMP_LAST (pipeline drain) → UPDATE_MIN (latch min + person) → back to COMPARE for the next template → DONE.
9. **Why is there a CMP_LAST state?** Query RAM and ROM both have registered outputs, so the difference for pixel *p* is only valid on the following edge; the last pixel needs its own drain cycle.
10. **Where does the person ID come from?** `PERSON_ID_OF_TEMPLATE(t)` from the generated package — a lookup, not a divider.
11. **Is `best_distance` a threshold?** No. There is no threshold; it is a confidence value.
12. **How do you know the RTL is correct?** Eleven self-checking testbenches; the 200-image regression must reproduce the Python golden model's 192/200 exactly, plus explicit tie-break and distance-0 checks. Exactness is expected because both use integer SAD.
13. **Why does a testbench end with a failing assertion?** VHDL-93 has no `stop`/`finish`; the failure message "SIM OK" is the portable end-of-simulation marker the drivers grep for.
14. **Can you run it without ISE?** Yes — GHDL runs all 11 testbenches; ISE is only needed for synthesis/GUI/ISim.
15. **What does synthesis use and how fast is it?** 62 registers, 140 LUTs, 26 BRAMs at 109.6 MHz worst-case (target 50 MHz); classification ≈1.04 ms at 50 MHz.
16. **When exactly are the outputs valid?** During the one-clock `done` pulse. One clock after the FSM returns to IDLE, `min_clear` clears `person_id` to 0 and `best_distance` to 65,535. The spec's "hold until next start" sentence does not match the RTL; the UART wrapper latches the ID itself if you need it displayed.
17. **Could the same core also do verification (accept/reject)?** Yes. Compare `best_distance` against a threshold and emit a `match` flag; the distance is already computed. The threshold would have to be calibrated on a validation set, because it is dataset- and lighting-dependent.
18. **What would you change for a bigger device or a camera?** More pixels per clock (the reserved `PIXELS_PER_CLK_G = 4` variant), a parallel SAD lane array, or a CORE Generator `.coe` ROM to free BRAMs.

### 10.4 Command cheat sheet (PowerShell, repo root)

```powershell
pip install pillow numpy pyserial
python scripts\prepare_data.py                      # regenerate all data + golden model
python scripts\prepare_data.py --mode mean --K 5    # alternative template mode
scripts\run_sim_ghdl.bat                            # all 11 testbenches (GHDL)
scripts\run_sim_isim.bat                            # all 11 testbenches (ISE ISim)
python scripts\send_image.py --list                 # list COM ports
python scripts\send_image.py --port COM7 --image data\test_images\s01_img06.txt
python scripts\send_image.py --image data\test_images\s23_img10.txt --dump frame.bin
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts\create_ise_project.tcl . xc6slx9 tqg144 -2 demo
```

### 10.5 Glossary

| Term | Meaning |
|---|---|
| **SAD** | Sum of Absolute Differences, `Σ|a−b|`; the matching metric. |
| **Nearest neighbour** | Classify by the closest stored example; here the minimum SAD. |
| **Exemplar** | A stored training image (here 5 per person). |
| **Held-out** | A test image not stored for its own person; used for honest accuracy. |
| **Raster order** | Pixels stored row by row, index `y*width + x`. |
| **BRAM** | Xilinx block RAM; this design uses 26 of the LX9's 32. |
| **UCF** | User Constraints File: clock period and (here placeholder) pin locations. |
| **XST** | Xilinx Synthesis Technology, the ISE synthesizer. |
| **ISim** | ISE's VHDL simulator (command line: `fuse` + `isim`). |
| **GHDL** | Open-source VHDL simulator used for the verified regression. |
| **textio** | VHDL file I/O library; allowed only in testbenches here. |
| **Elaboration** | VHDL build phase; the design's concurrent `assert` checks run then. |
| **Oversampling** | Sampling a serial bit 16× per bit period to find its centre and reject glitches. |

---

*End of manual. Documentation set: `docs/MANUAL.md` (source), `docs/MANUAL.html` (browser version), `docs/MANUAL.pdf` (print version), plus the Persian edition `docs/MANUAL.fa.md` / `docs/MANUAL.fa.pdf`. The authoritative short summary remains `README.md`; deeper design notes are in `docs/00_audit.md`, `docs/01_spec.md` and `scripts/xst_check.md`.*
