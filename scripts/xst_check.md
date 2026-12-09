# XST / ISE 14.7 check (Phase 6)

This is a **recorded real run**, not a checklist. XST 14.7 was available at
`J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xst.exe` and was run from the command
line on 2026-12-09 against the shipped `rtl/` sources.

## 1. Project creation

The ISE project is generated, not hand-written:

```powershell
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts/create_ise_project.tcl
```

This creates `ise/face_id.xise` with:

- `rtl/templates_pkg.vhd`, `template_rom.vhd`, `abs_diff.vhd`,
  `sad_accumulator.vhd`, `min_tracker.vhd`, `face_id_fsm.vhd`, `face_id_top.vhd`
  in the **Implementation** view;
- the same `tb/*.vhd` files in the **Simulation** view only;
- `ise/face_id.ucf` in the Implementation view;
- device `xc6slx9tqg144-2` (Spartan-6 LX9, TQG144, speed -2), top
  `Architecture|face_id_top|rtl`, XST synthesis, ISim simulation.
  Override with `xtclsh scripts/create_ise_project.tcl <root> <device> <package> <speed>`.

Open `ise/face_id.xise` in Project Navigator, or re-run the Tcl script to
regenerate it after adding/removing files.

## 2. Standalone XST run (exact commands)

From a scratch directory:

```powershell
Set-Location <scratch>
# face_id.prj: one "work <path>" line per RTL file, in dependency order:
#   work C:/.../rtl/templates_pkg.vhd
#   work C:/.../rtl/template_rom.vhd
#   ... (all seven rtl/*.vhd)
# face_id.xst:
#   run
#   -ifn face_id.prj
#   -ifmt vhdl
#   -ofn face_id.ngc
#   -ofmt NGC
#   -p xc6slx9tqg144-2
#   -top face_id_top
#   -opt_mode Speed
#   -opt_level 1
#   -iuc NO
#   -keep_hierarchy NO
#   -rtlview Yes
#   -ram_extract Yes
#   -rom_extract Yes
#   -rom_style Block
#   -hdl_compilation_order user
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xst.exe' -ifn face_id.xst -ofn face_id.srp
```

XST 14.7 accepts a `.prj` file whose lines are `[library] file_name` (the
`vhdl work "..."` form is rejected with `Xst:2750`). The `run` command must come
first; device options are `-p`, not separate `set` lines.

## 3. Result actually obtained

- **Errors: 0. Warnings: 0.** 6 informational messages.
- Timing: minimum period **9.124 ns → 109.598 MHz** (target 50 MHz satisfied);
  input setup 5.837 ns, output required 6.029 ns.
- Device utilisation, XC6SLX9-2TQG144:

| Resource | Used | Available | % |
|---|---:|---:|---:|
| Slice registers | 62 | 11,440 | 0% |
| Slice LUTs | 140 | 5,720 | 2% |
| LUT/FF pairs | 153 | — | — |
| Block RAM/FIFO | 26 | 32 | 81% |
| Bonded IOBs | 35 | 102 | 34% |
| BUFG/BUFGCTRLs | 1 | 16 | 6% |

Physical primitives: 25 × RAMB16BWER + 2 × RAMB8BWER, 1 clock buffer,
34 IO buffers. Structure summary: 3 inferred RAMs —
`51200x8` single-port Read Only RAM (template ROM),
`256x8` dual-port RAM (query image),
`256x6` single-port Read Only RAM (`PERSON_ID_OF_TEMPLATE`).

## 4. Distributed RAM vs block RAM

**Nothing was inferred as distributed RAM.** All three inferred memories were
mapped to block RAM (`Xst:3226` notes the output registers were absorbed into
the BRAMs). The Phase-1 estimate of "~32 LUTs of distributed RAM for the
query buffer" was wrong for actual XST: a 256×8 RAM was placed in block RAM, so
the design uses 26 of the LX9's 32 BRAMs. If device headroom matters, switch
`template_rom` to a COE-initialised ROM or reduce the template set (mean mode,
40 templates) — that frees roughly 10 BRAMs.

## 5. Constructs XST warns about (and their status)

| Construct | Status |
|---|---|
| `u_fsm/load_count_8` constantly 0 (`Xst:1293`, FF trimmed) | **Fixed**: `load_count` range changed from `0 to IMG_PIXELS` to `0 to IMG_PIXELS-1`. Re-run: 0 warnings. |
| Asynchronous reset (`if rst_n='0'` outside `rising_edge`) | Absent in new RTL — all sequential blocks use synchronous `rst`. |
| Metavalue guards (`/= '0' and /= '1'`, `safe_pixel`, `to_pix`) | Absent in new RTL. |
| Dynamic 2-D package-constant indexing `ROM(i)(bin)` | Avoided: `template_rom` flattens `TEMPLATES` once into a 1-D constant and indexes it with the flat address. |
| Observation/debug ports and dead registers (`state_debug`, unused index register) | Absent in new RTL. |
| VHDL-2008 (`process(all)`, `std.env`, `fixed_pkg`, matching-case, etc.) | Source scan of all 7 `rtl/*.vhd` and 6 `tb/*.vhd`: none found. Strict `ghdl -a --std=93` and `ghdl --synth --std=93` also pass. |
| `std_logic_arith` / `std_logic_unsigned` | None found; only `ieee.std_logic_1164`, `ieee.numeric_std`, `std.textio` (testbenches) and `work.templates_pkg`. |
| Vendor attributes / IP primitives | None in `rtl/` or `tb/`. |
| INFO `Xst:1767` resource sharing, `Xst:3226` RAM→BRAM | Informational only; no action. Resource sharing can be disabled if Fmax ever needs it. |
| UCF placeholder `LOC = "Pxx"` | Not an XST message (XST ignores UCF); **NGDBuild/MAP/PAR will fail** until real package pins are substituted. |

## 6. ISim note

The installed ISE tree has `xst.exe`, `xtclsh.exe` and `fuse.exe`, but no
`isim.exe` was found under `J:\ISE\iseinstall\14.7\ISE_DS\ISE`. The
`scripts/run_sim_isim.bat` driver is therefore untested; install the ISim
component or use `scripts/run_sim_ghdl.bat`, which was run successfully with
all eleven testbenches reaching `SIM OK`.

## 7. Phase 7 addendum — demo variant and final re-run

`scripts/create_ise_project.tcl` gained a fifth argument, `variant`. `core`
(the default) is unchanged; `demo` builds `ise/face_id_demo.xise` with top
`uart_face_id_top`, `ise/uart_face_id.ucf` and all 12 RTL files:

```powershell
& 'J:\ISE\iseinstall\14.7\ISE_DS\ISE\bin\nt\xtclsh.exe' scripts/create_ise_project.tcl . xc6slx9 tqg144 -2 demo
```

Both variants were regenerated and re-synthesised with the standalone XST
command from §2 (only the source list and `-top` differ):

| Run | Errors | Warnings | Registers | LUTs | BRAMs | Min period |
|---|---:|---:|---:|---:|---:|---:|
| Core `face_id_top` (after reset fix) | 0 | 0 | 62 | 140 | 26 | 9.124 ns / 109.598 MHz |
| Demo `uart_face_id_top` | 0 | 2 | 139 | 254 | 26 | 9.124 ns / 109.598 MHz |

The two demo warnings are `Xst:1293` and `Xst:1896` on `u_tx/shift_reg(7,6)`:
every transmitted reply byte is ASCII (`'0'..'9'`, LF), so those two register
bits are constant zero and are trimmed. They are harmless; general-purpose
8-bit UART TX behaviour is still covered by `tb_uart_tx.vhd`.

`face_id_fsm.vhd` was changed from an asynchronous to a truly synchronous
reset to match the project rule and the documentation. XST now reports
`Reset type: synchronous` for that FSM, and the core resource/timing figures
above are unchanged.

Final GHDL pass: all 11 testbenches (6 core + 5 serial) reached `SIM OK`; the
regression still reports 192/200 = 96% and an exact match with the Python golden
model. `ise/uart_face_id.ucf` uses the same `Pxx` pin placeholders as the core
UCF, so NGDBuild/MAP/PAR still require real board pins.
