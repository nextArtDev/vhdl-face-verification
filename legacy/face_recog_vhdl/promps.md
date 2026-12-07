Here is a phased set of prompts. I made some default assumptions, listed at the end, which you can change. Give your agent one phase at a time and check each result before moving on.

---

## Phase 0: Audit the repo and set constraints

```
Read the whole repo (VHDL sources, testbenches, scripts, README, any constraint files).
Do NOT change anything yet. Produce a report in docs/00_audit.md containing:
1. Current architecture: entities, their ports, and how they connect (top-level to leaf).
2. What the current "face verification" algorithm does (inputs, outputs, image size, bit widths).
3. Which files use VHDL-2008 features, non-synthesizable constructs, or vendor-specific IP
   that would not work in Xilinx ISE (XST synthesizer, ISim simulator).
4. Which parts can be reused for identification and which should be removed.
5. A proposed new folder layout: rtl/, tb/, scripts/, data/, docs/, ise/.

Project-wide rules from now on:
- Target toolchain is Xilinx ISE 14.7 (XST + ISim). Write VHDL-93 only. No VHDL-2008.
- Use ieee.std_logic_1164 and ieee.numeric_std only. Never use std_logic_arith/unsigned.
- Synchronous design, a single clock, synchronous reset, no latches, no inferred tri-states.
- File I/O (textio) is allowed ONLY in testbenches, never in synthesizable code.
- Every entity gets a testbench that self-checks with assert statements.
```

## Phase 1: Specification and algorithm choice

```
Create docs/01_spec.md for converting the repo from face verification to face IDENTIFICATION.

Task: given one grayscale face image from the AT&T/ORL set (folder att_faces_jpgfile:
40 people, 10 images each), output the person ID (1..40). The query can be ANY of that
person's 10 images.

Design a hardware-friendly algorithm and justify it. Start with:
- Downscale each image to a small fixed size (default 16x16 = 256 pixels, 8-bit grayscale).
- Nearest-neighbour matching: compute the Sum of Absolute Differences (SAD) between
  the query and each stored template; the lowest SAD wins; output the person number.
- Template storage options to compare: (a) one mean template per person (40 templates),
  (b) K stored images per person (default K=5).
- Evaluation protocol: train on images 1..K of each person, test on the remaining images,
  so accuracy is measured on images the design has not stored. Report accuracy.

Include: bit widths (SAD max value and accumulator width), the interface of the top entity
(clk, rst, start, pixel stream in with valid, done, person_id out (6 bits), best_distance out),
latency estimate, and a BRAM/LUT estimate for a Spartan-6 class FPGA.
Do not write VHDL yet.
```

## Phase 2: Offline dataset preprocessing (Python)

```
Write scripts/prepare_data.py (Python 3, Pillow + numpy).
- Read att_faces_jpgfile (handle whatever folder naming exists; print the structure it finds first).
- Convert each image to grayscale, resize to 16x16 (make size a CLI parameter), 8-bit.
- Split: images 1..K per person -> training set, rest -> test set (K is a CLI parameter).
- Output into data/:
  * templates.mem  (hex, one pixel per line, 40*K*256 lines or 40*256 for mean mode)
  * templates_pkg.vhd  (a VHDL-93 package containing the templates as a constant array,
    as a fallback for ISE, which handles constants-in-package ROM inference well)
  * test_images/  one text file per test image (256 hex values) plus expected_labels.csv
- Also implement the algorithm in pure Python (SAD nearest neighbour) and print accuracy
  on the test set. This is the golden reference model.
Report the accuracy and the file sizes.
```

## Phase 3: Core RTL building blocks

```
In rtl/ write the following as VHDL-93, each with a self-checking testbench in tb/:
1. template_rom.vhd: synchronous-read ROM, address = (person, k, pixel) flattened,
   data = 8 bits. Initialised from templates_pkg (constant array) so ISE/XST infers block RAM.
   Add a comment on how to switch to an ISE CORE Generator .coe.
2. abs_diff.vhd: |a-b| for unsigned 8-bit.
3. sad_accumulator.vhd: accumulates abs_diff over N pixels, with clear/enable, and a
   width large enough that overflow is impossible (document the math).
4. min_tracker.vhd: keeps the minimum distance and the matching person ID; updates on a
   'valid' strobe; resets on 'clear'.
Testbenches must compare to values computed in the testbench independently, and print
PASS/FAIL via assert/report.
```

## Phase 4: Controller and top level

```
Write rtl/face_id_top.vhd and rtl/face_id_fsm.vhd:
- States: IDLE -> LOAD_QUERY (store the incoming 256 pixels in a small RAM/register file)
  -> COMPARE (loop over all templates; for each, loop over pixels, accumulate SAD)
  -> UPDATE_MIN -> DONE.
- Outputs: person_id (6-bit, 1..40), best_distance, done (1-cycle or held until next start).
- Keep one SAD datapath (serial) first for clarity. Add a generic to choose
  1 or 4 pixels per clock later.
- Template index to person ID mapping must be explicit and tested.
Write tb/face_id_top_tb.vhd that uses textio to read ONE test image, runs the design,
and asserts the output equals the expected label. Verify in ISim-compatible style
(no VHDL-2008 constructs). Do not remove the old verification code yet; move it into legacy/.
```

## Phase 5: Full regression testbench

```
Write tb/face_id_regression_tb.vhd:
- Reads data/test_images/*.txt plus expected_labels.csv via textio (simulation only).
- Runs every test image through the top-level, counts correct vs. total, prints
  accuracy at the end, and fails an assert if the accuracy differs from the Python
  golden model's number by any amount (they must match exactly, since both are
  integer SAD).
- Also test: an image that is in the training set (distance should be 0), and a
  tie-break rule (document it: lowest person ID wins).
Provide scripts/run_sim.sh (or .bat) for ISim (fuse/isim command line) AND for GHDL
as a quick check outside the ISE install. Keep GHDL flags at --std=93c.
```

## Phase 6: ISE project packaging

```
Make the repo ISE 14.7 friendly:
- Generate a ise/face_id.xise project (or a scripts/create_ise_project.tcl that builds it
  with xtclsh) containing rtl/ files, simulation-only tb/ files, and the UCF.
- Write ise/face_id.ucf with clock constraint (default 50 MHz, make it easy to edit)
  and placeholder pin locations for: clk, rst, start, done, person_id[5:0].
- Make sure no file uses VHDL-2008, no 'std_logic_arith', no unsupported attributes.
- Run the XST synthesis flow from the command line if the tool is available, otherwise
  write scripts/xst_check.md explaining how to run it, and list every construct that
  XST would warn about.
- Report: BRAM/LUT/FF usage targets and anything inferred as distributed RAM instead
  of block RAM.
```

## Phase 7: Optional hardware demo and cleanup

```
- Add rtl/uart_rx.vhd and a small wrapper so a PC script (scripts/send_image.py) can send
  a 256-byte image over serial and receive the person ID (and show it on LEDs / 7-segment).
- Update README.md: what changed from verification to identification, folder layout,
  how to regenerate data, how to simulate in ISim, how to synthesize in ISE, and
  the measured accuracy.
- Delete dead code left from face verification; keep it in legacy/ only if still useful.
- Do a final pass: run all testbenches and confirm everything passes.
```

---

**Assumptions I made (tell me which to change):**
- 16x16 grayscale templates with SAD nearest neighbour. This is the simplest approach that works on a small FPGA. It can be swapped for PCA/eigenfaces later, but that is much harder in plain VHDL.
- Training uses K=5 images per person and tests on the other 5. If you store all 10 images, the query would match itself exactly, which proves nothing.
- Images are preprocessed on the PC and stored as ROM, and the VHDL does the matching. JPEG decoding in VHDL is not realistic.

One question that affects Phases 3 to 6: **which FPGA board or device family are you targeting under ISE (for example Spartan-6 LX9, LX45, or a Virtex-5/6)?** Block RAM size decides whether you can store 40×5 images or must use mean templates.