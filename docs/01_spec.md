# 01 — Specification: from face verification to face identification

**Status:** Phase 1 — specification and algorithm choice only. **No VHDL has been written.**
**Toolchain target:** Xilinx ISE 14.7 (XST + ISim), VHDL-93, single clock, synchronous reset.
**Supersedes:** the 10-image verification goal in `face_recog_vhdl/PROJECT_CONTEXT.md` and the audit findings in `docs/00_audit.md`. The old `face_recog_vhdl/` tree was moved unchanged to `legacy/face_recog_vhdl/` in Phase 4; path references in this document still describe its original layout.

---

## 1. Goal and task definition

Convert the repository from a 10-image *verification* core (accept/reject `your_face` against a threshold) into a 40-person *identification* core:

> Input: one 8-bit grayscale face image from the AT&T/ORL set.
> Output: the person number **1 … 40** whose stored template(s) are closest, plus the distance of that best match.

The query may be **any** of a person's ten images. There is no accept/reject decision: identification always returns the nearest person. The old `match_flag`, `THRESHOLD_G = 150`, `POSITIVE_COUNT_G = 3` and `your_face`/`other` labels are therefore removed from the design.

### Dataset actually present

`face_recog_vhdl/att_faces_jpg/` contains 40 subject folders `s1` … `s40`, each with `1.jpg` … `10.jpg` (400 images, 92×112 8-bit grey levels per the included README). The prompts refer to `att_faces_jpgfile`; `scripts/prepare_data.py` (Phase 2) must print the structure it finds and accept the real folder name. No JPEG decoding is done in hardware — all images are preprocessed offline on the PC.

---

## 2. Preprocessing (offline, Python)

1. Read each JPEG, convert to grayscale (`L`).
2. Resize to a fixed **16 × 16 = 256 pixels**, 8-bit grayscale (default; `LANCZOS` resampling).
3. Store pixels in raster order: index `y*16 + x`, one byte per line in the generated text/`.mem` files.
4. Build templates from the first `K` images of each person (default **K = 5**):
   - **Option A — mean template:** `mean[p] = round_half_up( (Σ_{n=1..K} image_n[p]) / K )`, clamped to 0…255. All rounding happens offline; no divider in hardware.
   - **Option B — K exemplars:** store all `K` training images per person unchanged.
5. Split: images **1…K** are training (stored in ROM); images **K+1…10** are the test set. **No test image is ever stored in its own template set**, so the reported accuracy measures generalisation to unseen captures of a known person.

### Why 16 × 16

Measured on this ORL set with K=5 (see §4): 16×16 gives the best multi-exemplar accuracy (96.00%), ties with 24×24, and beats both 8×8 (91.00%) and 32×32 (94.50%). It also makes the arithmetic exact in 16 bits:

```
max SAD per template = 256 pixels × 255 = 65,280  ≤  65,535 = 2^16 − 1
```

So a 16-bit accumulator cannot overflow — no saturation logic is needed. 256 pixels also keep the serial comparison short and the template ROM small.

---

## 3. Algorithm choice and justification

**Nearest-neighbour matching with SAD.** For a query `Q` and a stored template `T`:

```
SAD(Q,T) = Σ_{p=0}^{255} | Q[p] − T[p] |
```

The template with the smallest SAD wins; its person number is the output. Ties are resolved in favour of the **lowest person ID** (1…40), a documented, testable rule.

Why SAD here:

- Pure integer arithmetic: 8-bit subtract, absolute value, 16-bit add, 16-bit compare. No `real`, no `fixed_pkg`, no multiplier, no divider — a direct fit for VHDL-93 and XST.
- Deterministic and bit-exact, so a Python golden model and the RTL must agree exactly; that makes the regression test meaningful.
- The template set is small (40 or 200 templates × 256 bytes), so a single serial SAD datapath is fast enough without large parallel hardware.
- PCA/eigenfaces or a CNN would require floating/fixed-point linear algebra, MAC arrays and a training pipeline that are out of scope for ISE 14.7 on a small Spartan-6; on this dataset they are not justified.

### Template storage options compared

| | (A) One mean template per person | (B) K stored images per person (K=5) |
|---|---|---|
| Template count | 40 | 40 × 5 = 200 |
| Storage | 40 × 256 B = **10,240 B** (80 Kbit) | 200 × 256 B = **51,200 B** (400 Kbit) |
| Per-person distance | `SAD(Q, mean_p)` | `min_{k=1..K} SAD(Q, image_{p,k})` (nearest exemplar, **not** the sum over exemplars) |
| Compare cycles | 40 × 256 = 10,240 | 200 × 256 = 51,200 |
| Measured accuracy (K=5, held-out) | **85.50 %** (171/200) | **96.00 %** (192/200) |
| BRAM estimate (§7) | 3 × 36 Kbit | 13 × 36 Kbit |

**Choice: option B (K=5 exemplars).** It raises held-out accuracy by 10.5 percentage points (29 additional correct answers out of 200) for 40 Kbit of extra storage — about ten spare BRAMs on a Spartan-6, which is affordable. The nearest-exemplar rule preserves the meaning of nearest-neighbour classification; summing distances over the five images would instead reward "consistent" people and is not used.

**Option A is retained as a documented fallback** for a smaller device: regenerate with K=1 (mean mode) if BRAM budget or latency dominates. Both modes are produced by the same `scripts/prepare_data.py` CLI switch in Phase 2, and both must be covered by the Python golden model.

---

## 4. Evaluation protocol and measured accuracy

Protocol: for each `K`, train on images 1…K of every subject, test on images K+1…10, using the integer models described in §2 and §3 (16×16, 8-bit, round-half-up mean, lowest-ID tie-break). Measurements were taken with a throwaway Python probe during Phase 1 (Pillow 13.0.0, `LANCZOS`); Phase 2's `scripts/prepare_data.py` will reproduce them as the committed golden model.

| K | Held-out test images | Mean template (A) | K exemplars (B) |
|---:|---:|---:|---:|
| 1 | 360 | 74.72 % (269/360) | 74.72 % (269/360) |
| 2 | 320 | 83.75 % (268/320) | 85.31 % (273/320) |
| 3 | 280 | 84.29 % (236/280) | 88.21 % (247/280) |
| 4 | 240 | 83.75 % (201/240) | 92.50 % (222/240) |
| **5 (default)** | **200** | **85.50 % (171/200)** | **96.00 % (192/200)** |

At K=5, the 8 subjects with any error under option B are 5, 10, 17, 28, 32 and 40 (option A misses 17 subjects). Minimum winning SAD is 786 and maximum is 7,072 for option B — well inside the 16-bit accumulator.

**Acceptance criterion for later phases:** the RTL regression must match the Python golden model *exactly* (integer SAD is exact, so any difference is a bug). The Phase-1 accuracy to reproduce is **96.00 % on 200 held-out images with K=5**; mean mode must reproduce **85.50 %**. Do not report the trivially perfect closed-set result (query stored as its own template) as accuracy.

---

## 5. Bit widths and arithmetic

| Quantity | Width | Rationale |
|---|---|---|
| Pixel | 8 bits | Grayscale 0…255, matches ORL 8-bit input after offline conversion. |
| Query address / pixel count | 8 bits | 256 locations (0…255). |
| Query buffer | 256 × 8 bits | One 16×16 image; infer as distributed RAM (LUTRAM). |
| SAD accumulator | **16 bits** | Max 65,280 = 256 × 255 < 65,536. Exact, no saturation and no overflow flag needed. |
| `best_distance` output | 16 bits | Winning SAD, same width as the accumulator. |
| Person index (internal) | 6 bits | 40 persons fit in 6 bits; index 0…39 internally. |
| `person_id` output | 6 bits | Reports 1…40; 0 reserved for reset/IDLE ("no result"). |
| Exemplar index | 3 bits for K=5 | 0…4; generalise to `ceil(log2 K)`. |
| Template address | 9 bits for K=5 | 200 templates (0…199) → `ceil(log2(40·K))`; 6 bits for mean mode (40 templates). |
| Mean template | 8 bits | Offline rounded mean, clamped to 0…255; no on-chip division. |

All arithmetic is unsigned `ieee.numeric_std`. The subtraction is computed on 8-bit values and zero-extended before the 16-bit accumulate; no wraparound can occur. There is no rejection threshold, so `best_distance` is a confidence measure only.

---

## 6. Top-level interface

Minimal interface as requested; a single clock and a synchronous reset (active-high `rst` recommended):

| Port | Dir | Width | Semantics |
|---|---|---|---|
| `clk` | in | 1 | Single system clock (default constraint 50 MHz, easily edited in the UCF). |
| `rst` | in | 1 | **Synchronous** active-high reset. No asynchronous reset pin. |
| `start` | in | 1 | One-cycle pulse in IDLE begins a classification. Ignored while busy. |
| `pixel_i` | in | 8 | Query pixel, presented on each `pixel_valid` cycle in raster order 0…255. |
| `pixel_valid` | in | 1 | Qualifies `pixel_i`. Exactly 256 pulses expected per query. |
| `done` | out | 1 | One-cycle pulse when `person_id` and `best_distance` are valid. |
| `person_id` | out | 6 | Winning identity, 1…40 (0 while idle/reset). |
| `best_distance` | out | 16 | SAD of the winning template. |

Handshake: assert `start` for one clock in IDLE; stream 256 pixels with `pixel_valid` into the query buffer; the core scans all templates and pulses `done` with the result registers stable. Outputs hold their last result until the next `start`/reset (an optional `busy` output may be added later if a driver needs it, but it is not required by this spec).

Control FSM (separate entity `face_id_fsm`): `IDLE → LOAD_QUERY → COMPARE → UPDATE_MIN → DONE → IDLE`. `LOAD_QUERY` stores 256 pixels; `COMPARE` walks template and pixel indices with one SAD datapath; `UPDATE_MIN` applies the lowest-ID tie-break and advances the template index; `DONE` publishes the registers.

---

## 7. Latency estimate

Clock assumption: **50 MHz → 20 ns/cycle** (ISE UCF default; halve the times for 100 MHz). One serial SAD lane, one pixel pair per clock.

| Phase | Cycles (K=5) | Cycles (mean) | Time @50 MHz |
|---|---:|---:|---|
| LOAD_QUERY (256 pixels) | 256 | 256 | 5.12 µs |
| COMPARE (256 × templates) | 51,200 | 10,240 | 1.024 ms / 204.8 µs |
| UPDATE_MIN + control overhead (~2 cycles/template + flush) | ≈ 400–600 | ≈ 80–120 | 8–12 µs / 1.6–2.4 µs |
| DONE | 1 | 1 | 20 ns |
| **Total, approximate** | **≈ 51.9k cycles ≈ 1.04 ms** | **≈ 10.6k cycles ≈ 0.21 ms** | — |

The exact cycle count is determined by the Phase-3 RTL; these are first-order estimates from the loop structure. A future 40-lane parallel variant would reduce COMPARE to 256 cycles (~5.1 µs plus min reduction) at roughly 40× the SAD datapath area; it is **not** the first implementation.

---

## 8. BRAM / LUT estimate (Spartan-6 class)

Estimates only — **no synthesis has been run**. Spartan-6 BRAMs are 36 Kbit blocks organised to give 4096 × 8-bit locations per block when used as simple dual-port RAM. A part such as an XC6SLX9 has 32 BRAMs (1,152 Kbit) and an LX45-class part far more; confirm the exact device before Phase 6.

| Resource | Mean template (40) | K=5 exemplars (200) | Notes |
|---|---:|---:|---|
| Template storage | 10,240 B = 80 Kbit → **3 BRAMs** (12,288 B usable) | 51,200 B = 400 Kbit → **13 BRAMs** (53,248 B usable) | Generate a VHDL-93 constant package (`data/templates_pkg.vhd`) that XST infers as ROM; use a synchronous read with a registered address. Fallback: CORE Generator `.coe` BRAM. |
| Query buffer | 256 × 8 = 2 Kbit → **~32 LUTs** of distributed RAM | same | 64-bit LUTs used as 64×1 RAM: 2048/64 = 32. Using a BRAM here would waste almost a whole block. |
| SAD datapath (1 lane) | ~50–80 LUTs | same | 8-bit subtract, absolute value, 16-bit accumulator, template/query mux. |
| Min tracker + ID registers | ~40–60 LUTs, ~40 FF | same | 16-bit min, 6-bit ID, tie-break compare. |
| FSM, counters, address generation | ~70–120 LUTs, ~20–30 FF | slightly more (9-bit vs 6-bit template address) | Includes one-cycle registered `done`. |
| **Rough total** | **~200–320 LUTs, ~60–80 FF, 3 BRAMs** | **~210–340 LUTs, ~60–80 FF, 13 BRAMs** | Well within a small Spartan-6; the K=5 choice is storage-bound, not logic-bound. |

Avoid inferred tri-states and latches: one clock, synchronous reset, clean synchronous RAM/ROM templates only. If XST refuses to infer BRAM from the constant package, the Phase-6 report must say so explicitly and the `.coe` fallback must be used rather than silently accepting distributed RAM.

---

## 9. Assumptions and open decisions

1. **FPGA device/family** for ISE 14.7 (LX9 vs LX45) is still unanswered in `promps.md`; it decides whether mean mode is needed as the shipped default. All numbers above are for a generic Spartan-6-class device at 50 MHz.
2. **K = 5** is the default; the CLI must allow other K values. Mean mode is kept as a fallback, not as the primary design.
3. **Folder name** `att_faces_jpgfile` in the prompts vs the real `face_recog_vhdl/att_faces_jpg/`; Phase 2 must auto-detect and print the structure.
4. **Reset polarity/name:** synchronous active-high `rst`; all legacy async-reset RTL is treated as reference only.
5. **Tie-break:** lowest person ID wins; both Python and RTL must implement it identically.
6. **No rejection:** identification always returns 1…40; `best_distance` is informational. Any accept/reject policy is a later, separate feature.
7. **Accuracy figures in §4** are golden-model measurements made in Phase 1 with a throwaway probe; they become authoritative only when `scripts/prepare_data.py` reproduces them in Phase 2.

---

## 10. Phase plan implied by this spec

- **Phase 2** — `scripts/prepare_data.py`: ORL → 16×16 hex, train/test split, `templates.mem`, `templates_pkg.vhd`, `expected_labels.csv`, pure-Python SAD golden model printing the §4 numbers.
- **Phase 3** — `rtl/` building blocks (`abs_diff`, `sad_accumulator`, `min_tracker`, `template_rom`) with one self-checking testbench each.
- **Phase 4** — `face_id_fsm` / `face_id_top`, one-image testbench, legacy code moved to `legacy/`.
- **Phase 5/6** — full regression, ISim + GHDL drivers, `.ise` project, `.ucf`, XST resource report.
- **Phase 7** — optional UART demo, cleanup, final README.
