# Results (Phase 7)

Every measured number in this file is taken from `sim/results.csv`, produced by
`tb/tb_face_recog.vhd` when `sim/run_sim.ps1` runs. The threshold sweep is
recomputed by the same testbench from those measured, threshold-independent
distances plus the labels in `images/labels.txt`. No synthesis or timing
measurements exist, and none are reported here.

`best_id` is the globally nearest reference (identification). `distance` is the
L1 distance to the nearest `your_face` reference, IDs 0–2 (verification).
`match` is `1` when that distance is below `THRESHOLD_G = 150`.

## Per-image results

| image | label | best_id | distance | match |
|---|---|---:|---:|:---:|
| img00 | your_face | 0 | 0 | 1 |
| img01 | your_face | 1 | 0 | 1 |
| img02 | your_face | 2 | 0 | 1 |
| img03 | other | 3 | 260 | 0 |
| img04 | other | 4 | 1420 | 0 |
| img05 | other | 5 | 1362 | 0 |
| img06 | other | 6 | 3362 | 0 |
| img07 | other | 7 | 2026 | 0 |
| img08 | other | 8 | 1590 | 0 |
| img09 | other | 9 | 284 | 0 |

Every image identifies itself (`best_id` equals its own index, distance 0),
because every gallery image is also a stored reference. The verification
distance is what separates the classes: it is 0 for the three `your_face`
images and ranges from 260 to 3362 for the seven `other` images.

## Confusion matrix at the selected threshold (150)

Derived from the `label` and `match` columns of `results.csv`.

| | predicted `your_face` (`match=1`) | predicted `other` (`match=0`) |
|---|---:|---:|
| actual `your_face` | TP = 3 | FN = 0 |
| actual `other` | FP = 0 | TN = 7 |

Accuracy = (TP + TN) / 10 = **100%**; false accept = FP = **0**; false reject =
FN = **0**. This matches the assertion in `tb_face_recog.vhd` that the chosen
threshold gives 10/10 correct, 0 false accepts and 0 false rejects.

## Threshold sweep

The sweep candidates are the constants in `tb_face_recog.vhd`; the accuracy,
false-accept and false-reject columns are recomputed from the measured
distances in `results.csv` (`predicted your_face` when `distance < threshold`).

| threshold | accuracy | false_accept | false_reject | |
|---:|---:|---:|---:|---|
| 0 | 70% | 0 | 3 | |
| 50 | 100% | 0 | 0 | |
| 100 | 100% | 0 | 0 | |
| 150 | 100% | 0 | 0 | <-- selected |
| 200 | 100% | 0 | 0 | |
| 250 | 100% | 0 | 0 | |
| 300 | 80% | 2 | 0 | |
| 500 | 80% | 2 | 0 | |
| 1000 | 80% | 2 | 0 | |
| 1500 | 60% | 4 | 0 | |
| 2000 | 50% | 5 | 0 | |
| 3000 | 40% | 6 | 0 | |
| 4000 | 30% | 7 | 0 | |

At threshold 0 no image can be accepted, so all three `your_face` images become
false rejects. From 50 through 250 all ten images are classified correctly.
From 300 upward the two `other` images with the smallest verification distances
(img03 at 260 and img09 at 284) are falsely accepted; higher thresholds add
more of the `other` images. The selected value 150 sits inside the clean 50–250
band; see `docs/discussion.md` for how it was chosen and what limits that
choice.

## Qualitative resource discussion

> **No synthesis has been run.** `PROJECT_CONTEXT.md` explicitly makes this a
> simulation-only stage, so there are **no measured LUT counts, BRAM counts,
> slice utilisation or Fmax figures** to report. The points below are structural
> observations about the RTL, not resource measurements.

- **On-chip memory.** `src/img_buffer.vhd` is a 4096 x 8 synchronous
  single-port RAM inferred from a signal array. It is instantiated twice: once
  as the source buffer in `face_recog_top.vhd` and once as the destination
  buffer in `preprocess.vhd` (both visible in `docs/architecture.md`). On an
  FPGA these are candidates for block RAM or distributed RAM, but which is
  actually inferred is unverified.
- **Feature storage.** The live 256 x 16-bit LBP histogram in
  `feature_lbp.vhd` and the ten 256-bin constant histograms in the generated
  `template_rom.vhd` are register/ROM candidates. Converting the generated
  constants to true ROM initialisation is part of the later ISE migration
  (`docs/ise_migration.md`).
- **Parallelism versus latency.** `distance_unit.vhd` uses ten static
  `generate` lanes, each a synchronous L1 accumulator. The source comment
  records the trade-off: a single reused accumulator would need ten times as
  many cycles (256 x 10) per image, while the generate form needs one pass over
  256 bins. This buys latency at the cost of ten add/accumulate datapaths.
- **Pipelining / staging.** The registered RAM read latency is handled
  explicitly rather than with combinational reads: `preprocess` alternates
  `FETCH`/`WRITE`, and `feature_lbp` uses an 11-step neighbour-read sequence
  before each histogram update. Top-level outputs are registered in `DECIDE` /
  `DONE`. The current top-level FSM still processes **one image at a time**, so
  this is staging and latency hiding inside a block, not a multi-image
  pipeline; no throughput figure is claimed.

For the measured behaviour of these blocks in the waveform, see
`docs/waveform_guide.md`.
