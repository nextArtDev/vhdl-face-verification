# Final ISE-compatibility and synthesis audit (Phase 9)

**Status: PASS — no open items.** This audit covers every `.vhd` file in the
project (9 in `src/`, 6 in `tb/`) against the frozen rules in
`PROJECT_CONTEXT.md` section 3, followed by a GHDL synthesis run of the top
entity.

## Verification commands

Analysis prerequisite (run from `face_recog_vhdl/`):

```powershell
ghdl -a --std=93c src/pkg_face.vhd src/template_rom.vhd src/img_buffer.vhd src/preprocess.vhd src/echo_dut.vhd src/feature_lbp.vhd src/feature_template.vhd src/distance_unit.vhd src/face_recog_top.vhd
```

Synthesis check — **exact command used**:

```powershell
ghdl --synth --std=93c face_recog_top
```

## Result

- Exit code **0** — synthesis of `face_recog_top` succeeded.
- **stdout** (2,323,942 bytes, 60,177 lines) is the synthesised VHDL netlist:
  5 entities, 5 architectures, 39 processes, ending in `end rtl;`.
  No errors and no warnings.
- **stderr** contains exactly two informational `note:` messages and no
  errors/warnings:
  - `src/img_buffer.vhd:45:10: note: found RAM "mem", width: 8 bits, depth: 4096`
    — confirms the intended single-port synchronous RAM inference.
  - `src/distance_unit.vhd:185:55: note: partial read from memory "n20568"` for
    `REF_FEATURE_ROM(i)(bin_idx)` — the reference-histogram ROM is read with a
    dynamic bin index inside the static generate lane; GHDL synthesises it
    successfully. Informational only, no action required.

A strict VHDL-93 analysis of **all 15 files** also passes with zero diagnostics:

```powershell
ghdl -a --std=93 <all 15 .vhd files> --workdir=<temp>
```

## Fix applied during the audit

One genuine VHDL-93 violation was found and corrected:

| File | Issue | Fix |
|---|---|---|
| `tb/pkg_tb_image.vhd` | `read_labels` opened and read a file but was declared as a (default pure) `function`; strict `ghdl -a --std=93` reported `error: cannot declare a file in a pure function`. | Declared it `impure function` in both the package declaration and the package body. File I/O remains in `tb/`. |

No RTL file required a change. After the fix, strict analysis exits 0 with no
diagnostics, and `tb_face_recog` still reports `chosen threshold=150,
accuracy=100%, false_accept=0, false_reject=0`,
`checked 10 results, 0 mismatches, 40960 pixels`, and `SIM OK`.

## Compliance checklist

- [x] **No `process(all)`.** All 38 `process` statements across the 15 files
      have explicit sensitivity lists (e.g. `process(clk, rst_n)`,
      `process(state, pixel_count, pixel_valid, start, ...)`). Confirmed by
      source scan.
- [x] **No VHDL-2008-only syntax.** Strict `ghdl -a --std=93` succeeds for
      every `.vhd` file with zero diagnostics; `ghdl --synth --std=93c` succeeds
      for `face_recog_top`.
- [x] **No `real`/float in RTL.** The only occurrences of the words are in
      explanatory comments; no `real`, `float`, `fixed_pkg` or `float_pkg`
      declaration or use exists in any file.
- [x] **IEEE library restricted in synthesizable code.** `src/` uses only
      `ieee.std_logic_1164` and `ieee.numeric_std` (plus `work.pkg_face` and
      `work.template_rom`); `std.textio` appears only in `tb/`.
- [x] **File I/O only in `tb/`.** `src/` contains no `textio`, `file_open`,
      `file_close`, `readline`, `writeline` or file object. The file-using units
      are `tb/pkg_tb_image.vhd`, `tb/image_reader.vhd` and
      `tb/tb_face_recog.vhd`.
- [x] **No `std.env.stop` / `std.env.finish`.** Every testbench ends with
      `assert false report "SIM OK" severity failure;`; mention of
      `std.env.stop` appears only in comments explaining why it is not used.
- [x] **No unsupported generics or external tool calls.** Generics are limited
      to `natural`, `integer`, `boolean` and `string` values; there are no
      `foreign` declarations, vendor attributes, tool-specific calls or
      simulator-only functions in synthesizable code.
- [x] **Top entity synthesises.** `ghdl --synth --std=93c face_recog_top`
      exits 0 (details above).
- [x] **Post-fix simulation regression passes.** `tb_face_recog` still reports
      `SIM OK`, 10 results, 0 mismatches, 40960 pixels and the correct
      threshold sweep.

## Scope note

Xilinx ISE 14.7 itself has not been installed or run: it remains deferred by
`PROJECT_CONTEXT.md`. This audit verifies source-level VHDL-93 compliance and a
successful GHDL synthesis of the top entity, which are the preconditions for
that later step. See `docs/ise_migration.md` for the deferred ISE checklist.
