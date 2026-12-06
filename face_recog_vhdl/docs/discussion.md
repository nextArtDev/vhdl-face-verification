# Discussion

An honest reading of what the Phase 7 results do and do not show. Measured
numbers come from `sim/results.csv`; design constants and the decision-log
figures are cited to `PROJECT_CONTEXT.md` and the source files.

## Scope of the experiment

The gallery is ten deterministic **synthetic** 64 x 64 8-bit images made by
`tools/make_images.py`: three variations of a drawn face (`your_face`) and seven
clearly different synthetic patterns (`other`). The testbench drives each image
through the real RTL pipeline, compares against ten stored references, and
checks `face_id` and `match_flag` against `images/labels.txt`. The outcome in
`results.csv` is a **closed-set, self-reference** result: every input is also a
stored template. That is a useful end-to-end check of the hardware, not a
general face-recognition benchmark.

## Lighting and pose sensitivity

- The positive-class generator varies only a small horizontal shift (-2, 0,
  +2 px), a one-pixel vertical offset and a gradual brightness change between
  captures. Nothing in the measured set tests a real change of pose,
  expression, occlusion, scale or viewpoint.
- `preprocess.vhd` is instantiated with `GAIN = 128`, i.e. identity
  normalisation, and `THRESH = 128`, i.e. hard binarisation to `0x00` / `0xFF`.
  Almost all grey-level information is discarded before features are computed.
  A lighting change therefore matters mainly through whether a pixel crosses
  128; the current synthetic brightness steps do not stress that boundary.
- LBP with `neighbour >= centre` (equality counts as 1) is theoretically
  invariant to monotonic grey-level transforms, but that property is largely
  lost once the image is binarised. Borders are skipped (no mirroring), so
  edge pixels affected by shifts are simply excluded rather than compensated.
- Conclusion: the 100% accuracy in `results.csv` applies **only** to this
  synthetic, visually well-separated gallery. No robustness claim for real
  faces, real lighting or real pose variation is justified by these data.

## Quantization error from 8-bit / fixed math

- `make_images.py` draws at higher resolution, downsamples with LANCZOS and
  then clamps each pixel to an 8-bit integer. Aliasing and quantisation are
  already present in the `imgNN.hex` inputs; the RTL never sees the original
  continuous image.
- `preprocess.vhd` computes `pixel * GAIN / 128` with integer arithmetic and
  truncation toward zero, clamps to 0..255, then binarises. With `GAIN = 128`
  the division is exact, so no normalisation error is introduced in the
  shipped configuration; with a different gain, truncation would bias values
  downward and the clamp could saturate brightening.
- Histogram bins are 16 bits wide. A 64 x 64 image with borders skipped
  contributes 62 x 62 = 3844 samples, so bins cannot overflow (structural
  fact from `pkg_face.vhd` and `feature_lbp.vhd`).
- Distances use integer accumulators internally and are saturated to 16 bits on
  the outputs (`distance_unit.vhd`). The source comment notes a theoretical
  worst case of 256 x 65535, which would saturate; for very dissimilar
  histograms the reported distance could therefore clip. The measured
  distances in `results.csv` range from 0 to 3362, far below saturation, so
  this limit is not exercised by the current gallery.
- No `real`/float types, no `ieee.fixed_pkg` and no VHDL-2008 fixed-point
  packages are used anywhere in `src/`, as required by the frozen spec.

## Threshold choice

The selected threshold is `THRESHOLD_G = 150`, a generic of `face_recog_top`
(default recorded in decision log entry 9 of `PROJECT_CONTEXT.md`). It was
chosen to lie between the largest separation between two `your_face` captures
recorded there (98) and the smallest verification distance of an `other` image
in `results.csv` (260, img03). That gives 100% accuracy with no false accepts
or false rejects on this gallery.

The sweep in `docs/results.md` shows the choice is **not unique**: every
threshold from 50 to 250 gives the same perfect result, and 0 gives three false
rejects while 300 and above begin false-accepting img03 (260) and img09 (284).
So 150 is a midpoint of the observed clean band, not a tuned optimum. The band
is a property of these ten synthetic images; a new gallery, a real camera or a
different preprocessing gain will move it, and the threshold must be re-swept
against fresh labels rather than copied over.

A second caveat is that `PROJECT_CONTEXT.md` decision 10 restricts the
verification distance to references 0–2. Without that restriction the global
minimum would be 0 for every input (each image matches its own stored
reference) and no threshold could separate the classes at all. The reported
perfect score depends on this definition as much as on the numeric threshold.

## Scalability from 10 to 100 images

Moving from the frozen `NUM_IMAGES = 10` to 100 is not a one-line change:

- `NUM_IMAGES` is a compile-time constant in `src/pkg_face.vhd`. The ten
  accumulator lanes in `distance_unit.vhd` come from a static `generate` loop,
  so the comparison datapath grows roughly linearly with gallery size — 100
  lanes instead of ten. The compare loop still takes one pass over the 256
  bins, so cycle count stays roughly constant while area grows.
- `ID_W` is 4 bits, which can encode only 16 distinct IDs. 100 identities need
  a wider `face_id` port, wider `best_id_o` and a wider testbench checker.
- `template_rom.vhd` is generated as a VHDL constant array of ten 256-bin
  histograms; 100 images make that source file and the synthesis-time ROM
  about ten times larger. It would be a better candidate for a real ROM init
  file at that point (`docs/ise_migration.md`).
- The testbench's file naming assumes exactly two decimal digits:
  `pkg_tb_image.vhd` asserts `dec_digit(n) < 10` and `read_labels` parses
  `imgNN`. Three-digit names, a 100-label file and the `face_id = image index`
  self-check all need rework.
- The verification rule assumes `POSITIVE_COUNT_G = 3` positive references.
  With 100 images the class sizes and the valid threshold interval change, so
  the sweep must be repeated; the current 150 would not automatically transfer.
- The closed-set property also changes: the perfect identification distance of
  0 relies on every test image being stored in the gallery. With unseen faces,
  distances become non-zero and the identification and verification behaviour
  must be re-characterised.

## Why CNN and PCA were rejected

- **CNN.** The frozen language target is a VHDL-93 subset with no
  `ieee.fixed_pkg`, no `real`/float and no tool-specific calls in synthesizable
  code. A convolution network needs large MAC arrays, weight storage and
  nonlinear activations; there is no training pipeline, no weight memory and no
  synthesis flow in scope. It would also be unjustified for a ten-image
  synthetic toy set.
- **PCA.** Eigen-decomposition and projection naturally use floating or
  fixed-point linear algebra. Under the same restrictions it would need offline
  coefficient generation and still require non-trivial arithmetic datapaths,
  with no measured accuracy benefit on this trivially separable gallery.
- The decision log instead selects **SAD** (entries 1 and 5: deterministic,
  integer adds/compares) as the baseline and **LBP histograms** (entries 2, 6
  and 8) as the feature actually wired into the top level. Both are small,
  deterministic and directly verifiable in GHDL, which matches the
  simulation-only, ISE-forward-compatible goal.

## Why parallelism and pipelining justify doing this in VHDL

- The comparator instantiates ten independent L1 lanes via a static
  `generate` loop. All ten histogram distances are accumulated on the same 256
  bins in parallel, so comparison latency does not scale with gallery size —
  the cost is paid in hardware instead of cycles. That is the central reason a
  hardware description is interesting here even though the current gallery is
  small.
- Inside the blocks, registered-memory latency is handled by explicit staging:
  `preprocess` uses `FETCH`/`WRITE`, `feature_lbp` uses an 11-step neighbour
  read before each histogram increment, and the top level registers its
  outputs in `DECIDE`/`DONE`. These are deterministic, cycle-accurate behaviours
  that a testbench can assert against.
- The VHDL-93 subset, explicit sensitivity lists and absence of
  simulator-specific constructs mean the same RTL is intended to compile
  unchanged in Xilinx ISE 14.7 later; that portability is a design goal in
  itself.
- Honest caveat: for ten synthetic images a short Python script is faster to
  write and easier to change. VHDL earns its place only when the target is real
  hardware where parallel comparisons, predictable latency and later
  synthesis matter. This stage establishes the correct, verifiable RTL before
  that step is taken.
