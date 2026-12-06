# Waveform guide (GTKWave)

This guide explains what to look at in the Phase 7 integration waveform.

```powershell
gtkwave .\sim\waves\tb.vcd
```

The file is produced by `.\sim\run_sim.ps1` when it runs `tb_face_recog`.
The VCD is large (~400 MB) because `lbp_hist` / `hist_reg` are 4096-bit buses
and the whole 10-image run is captured. In GTKWave, add signals in small
groups and zoom to one image at a time.

## Top-level signals (`tb_face_recog`)

| Signal | Meaning |
|---|---|
| `clk`, `rst_n` | 100 MHz clock (10 ns period), reset low for the first two rising edges. |
| `r_start`, `r_index`, `r_valid`, `r_pixel`, `r_done`, `r_busy` | Reusable `image_reader` interface. `r_busy` is high for the whole image; `r_valid` is high for 4096 cycles; `r_done` is a one-cycle pulse on the last pixel. |
| `start`, `img_index_valid`, `img_index_i` | DUT handshake. Pulsed together with `r_start`. |
| `pixel_i`, `pixel_valid` | DUT pixel input, wired directly to `r_pixel` / `r_valid`. |
| `busy` | High from one cycle after `start` until the result is published. |
| `match_flag` | Verification result: `1` when `distance_o < 150`. |
| `face_id` | Identification result: `best_id`, the globally closest reference. |
| `distance_o` | L1 distance to the closest **your_face** reference (IDs 0–2). |

## DUT internals (`tb_face_recog.dut`)

| Signal | What to expect |
|---|---|
| `state_debug[2:0]` | Encoded FSM state (see table below). This is the quickest way to find phase boundaries. |
| `pixel_count` | Counts 0 → 4095 during `LOAD_IMG`, then holds at 4096. |
| `buf_we`, `buf_addr`, `buf_dout` | Source RAM write strobe/address and registered read data. `buf_dout` carries the raw pixel back to `preprocess`. |
| `pp_start`, `pp_done`, `pp_addr` | Preprocess start pulse, completion pulse and source read address. |
| `pp_rd_addr`, `pp_dout` | Readback address/data of the preprocessed buffer. During `EXTRACT` the address walks 0 → 4095 and `pp_dout` is the binarized (0x00/0xFF) image, one byte per clock. |
| `lbp_start`, `lbp_done` | `lbp_start` is asserted in the last `PREPROCESS` cycle (when `pp_done` is high) — starting one cycle later would drop pixel 0. `lbp_done` pulses after the last 3×3 window. |
| `lbp_hist` / `hist_reg` | 256 × 16-bit LBP histogram. `lbp_hist` is valid during the `lbp_done` cycle; `hist_reg` is the latched copy used by `COMPARE`. |
| `dist_start`, `dist_done` | Comparator handshake. `dist_start` pulses in the first `COMPARE` cycle; `dist_done` pulses after 256 bins. |
| `dist_min`, `dist_best` | Verification distance (nearest your_face ref) and identification result (nearest of all 10). |
| `distance_unit.acc[0]`..`acc[9]` | Ten running L1 lane sums during `COMPARE`. Lane *i* ends at the distance to reference *i*. For an input gallery image, `acc[<input index>]` ends at 0. |
| `distance_unit.bin_idx` | 0 → 255 during `COMPARE`. |

## FSM states (`state_debug`)

| Value | State | Duration (approx.) | What is happening |
|---|---|---|---|
| 0 | `IDLE` | 1–2 cycles | Waiting for `start`. `busy = 0`; output registers hold the previous result. |
| 1 | `LOAD_IMG` | 4096 pixel cycles + 1 | One raw byte per `pixel_valid` into `img_buffer` at addresses 0–4095. `pixel_count` increments. |
| 2 | `PREPROCESS` | ~8194 cycles | `pp_start` pulses once; the block alternates FETCH/WRITE for every pixel. `pp_done` ends the phase and also triggers `lbp_start`. |
| 3 | `EXTRACT` | ~46 300 cycles | First 4096 cycles stream the binarized image into `feature_lbp` (LOAD); the remaining ~42 250 cycles scan 62×62 = 3844 interior 3×3 windows (11 read steps each). `lbp_done` ends the phase. |
| 4 | `COMPARE` | ~257 cycles | Ten parallel lanes accumulate `|live_bin − ref_bin|` for 256 bins. `dist_min` / `dist_best` are valid when `dist_done` is high. |
| 5 | `DECIDE` | 1 cycle | `match_flag` is computed as `dist_min < THRESHOLD` (150). `face_id` and `distance_o` are latched here from the previous state. |
| 6 | `DONE` | 1 cycle | `busy` falls; the result is stable for the whole cycle. The checker samples here. |

## Expected results for one full pass

For `img00`–`img02` (`your_face`): `distance_o = 0`, `face_id = 0/1/2`,
`match_flag = 1`. For `img03`–`img09` (`other`): `face_id = 3..9`,
`distance_o` is the distance to the nearest your_face reference (260, 1420,
1362, 3362, 2026, 1590, 284) and `match_flag = 0`.

The same data, plus labels, is written to `sim/results.csv`.

## Tips

- Zoom to the `busy` falling edge to see a completed result; `match_flag`,
  `face_id` and `distance_o` are stable there.
- Group `dut.state_debug`, `busy`, `r_valid`, `lbp_done`, `dist_done` on one
  row to see the phase structure at a glance.
- `lbp_hist` / `hist_reg` are too wide to read as a single bus. In GTKWave,
  right-click → *Bus Numeric Format* or split out individual bins, e.g.
  `hist_reg[31:16]` for bin 1.
- The unit-test waveforms are much smaller and easier to browse first:
  `sim/waves/tb_feature.vcd` (hand-computed SAD/LBP) and
  `sim/waves/tb_preprocess.vcd` (4096 ramp bytes).
