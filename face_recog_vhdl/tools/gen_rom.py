#!/usr/bin/env python3
"""
gen_rom.py -- GENERATE src/template_rom.vhd for the face_recog_vhdl project.

Reads images/img00.hex .. img09.hex (4096 uppercase hex bytes each, raster
order) plus the class labels in images/labels.txt, and writes a VHDL-93
package containing a constant array of 10 reference feature vectors.

The feature computed here is bit-for-bit identical to the synthesizable RTL
pipeline that the top level uses (preprocess.vhd -> feature_lbp.vhd):

  1. PREPROCESS : GAIN = 128 (identity), THRESH = 128, BIN_EN = true
                  -> a pixel becomes 0xFF when pixel >= 128, else 0x00.
  2. LBP        : borders are skipped (only centres with 1 <= x,y <= 62),
                  8 neighbours in the order TL,T,TR,R,BR,B,BL,L with
                  weights 128,64,32,16,8,4,2,1.  A bit is '1' when
                  neighbour >= centre (equality counts as 1).
  3. HISTOGRAM  : 256 bins, 16 bits wide  (3844 samples -> max count 3844).

Each generated constant carries a comment saying whether that image is
"your_face" or "other" (taken from images/labels.txt).

Usage:
    python tools/gen_rom.py             # regenerate src/template_rom.vhd
    python tools/gen_rom.py --stats     # also print the L1 distance matrix
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# Frozen constants (see PROJECT_CONTEXT.md / pkg_face.vhd)
# ---------------------------------------------------------------------------
IMG_W = 64
IMG_H = 64
NUM_IMAGES = 10
BINS = 256
IMG_PIXELS = IMG_W * IMG_H

# Preprocess generics used by face_recog_top (GAIN = 128 => identity).
THRESH = 128

# LBP neighbour offsets and weights: TL, T, TR, R, BR, B, BL, L.
NEIGHBOURS = (
    (-1, -1, 128),   # TL
    ( 0, -1,  64),   # T
    (+1, -1,  32),   # TR
    (+1,  0,  16),   # R
    (+1, +1,   8),   # BR
    ( 0, +1,   4),   # B
    (-1, +1,   2),   # BL
    (-1,  0,   1),   # L
)


# ---------------------------------------------------------------------------
# Input helpers
# ---------------------------------------------------------------------------
def load_hex(path: Path) -> list[int]:
    """Read one .hex file: 4096 lines of exactly two hex digits."""
    text = path.read_text(encoding="ascii")
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if len(lines) != IMG_PIXELS:
        raise SystemExit(
            f"{path.name}: expected {IMG_PIXELS} pixels, found {len(lines)}"
        )
    px: list[int] = []
    for n, line in enumerate(lines):
        if len(line) != 2:
            raise SystemExit(f"{path.name} line {n}: not a 2-digit byte: {line!r}")
        try:
            px.append(int(line, 16))
        except ValueError as exc:
            raise SystemExit(f"{path.name} line {n}: invalid hex byte: {line!r}") from exc
    return px


def read_labels(path: Path) -> list[str]:
    """Return the 10 class labels; default matches make_images.py convention."""
    default = ["your_face" if i < 3 else "other" for i in range(NUM_IMAGES)]
    if not path.exists():
        return default
    labels = list(default)
    for line in path.read_text(encoding="ascii").splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].startswith("img"):
            try:
                idx = int(parts[0][3:])
            except ValueError:
                continue
            if 0 <= idx < NUM_IMAGES:
                labels[idx] = parts[1]
    return labels


# ---------------------------------------------------------------------------
# Feature extraction (mirrors preprocess.vhd + feature_lbp.vhd exactly)
# ---------------------------------------------------------------------------
def preprocess(px: list[int]) -> list[int]:
    """Binarize at THRESH; normalization gain 128 is the identity."""
    return [0xFF if value >= THRESH else 0x00 for value in px]


def lbp_histogram(image: list[int]) -> list[int]:
    """256-bin LBP histogram of a 64x64 image, borders skipped."""
    hist = [0] * BINS
    for y in range(1, IMG_H - 1):
        row = y * IMG_W
        for x in range(1, IMG_W - 1):
            centre = image[row + x]
            code = 0
            for dx, dy, weight in NEIGHBOURS:
                if image[(y + dy) * IMG_W + (x + dx)] >= centre:
                    code |= weight
            hist[code] += 1
    assert sum(hist) == (IMG_W - 2) * (IMG_H - 2)
    return hist


# ---------------------------------------------------------------------------
# VHDL generation
# ---------------------------------------------------------------------------
def fmt_bins(hist: list[int], per_line: int = 8) -> list[str]:
    """Format 256 bins as indented hex literals, 8 per line with an index comment."""
    lines: list[str] = []
    for start in range(0, BINS, per_line):
        chunk = hist[start:start + per_line]
        values = ", ".join(f'x"{v:04X}"' for v in chunk)
        comma = "," if start + per_line < BINS else ""
        lines.append(
            f"      {values}{comma}   -- bins {start}..{start + len(chunk) - 1}"
        )
    return lines


def build_vhdl(hists: list[list[int]], labels: list[str], source: str) -> str:
    out: list[str] = []
    out.append("--------------------------------------------------------------------------------")
    out.append("-- template_rom.vhd")
    out.append("--")
    out.append("-- GENERATED FILE -- do not edit by hand.")
    out.append(f"-- Produced by tools/gen_rom.py from {source}.")
    out.append("--")
    out.append("-- Ten reference feature vectors (256-bin LBP histograms, 16-bit bins).")
    out.append("-- Each histogram is computed from the same preprocess -> LBP pipeline")
    out.append("-- that face_recog_top uses, so an input image compared against its own")
    out.append("-- reference yields an L1 distance of zero.")
    out.append("--")
    out.append("-- Language target: VHDL-93 subset (compatible with Xilinx ISE 14.7):")
    out.append("--   only ieee.std_logic_1164 / ieee.numeric_std, no VHDL-2008 constructs,")
    out.append("--   no file I/O, no process(all).")
    out.append("--------------------------------------------------------------------------------")
    out.append("")
    out.append("library ieee;")
    out.append("use ieee.std_logic_1164.all;")
    out.append("")
    out.append("library work;")
    out.append("use work.pkg_face.all;")
    out.append("")
    out.append("package template_rom is")
    out.append("")
    out.append("  -- One 256-bin histogram per gallery image (indices 0 .. NUM_IMAGES-1).")
    out.append("  type ref_feature_rom_t is array (0 to NUM_IMAGES - 1) of lbp_hist_t;")
    out.append("")
    out.append("  constant REF_FEATURE_ROM : ref_feature_rom_t := (")
    for i, hist in enumerate(hists):
        label = labels[i] if i < len(labels) else "other"
        out.append(f"    -- img{i:02d}: {label}")
        out.append("    (")
        out.extend(fmt_bins(hist))
        out.append("    )" + ("," if i < NUM_IMAGES - 1 else ""))
    out.append("  );")
    out.append("")
    out.append("end package template_rom;")
    out.append("")
    out.append("package body template_rom is")
    out.append("end package body template_rom;")
    out.append("")
    return "\n".join(out)


def l1(a: list[int], b: list[int]) -> int:
    return sum(abs(x - y) for x, y in zip(a, b))


def print_stats(hists: list[list[int]], labels: list[str]) -> None:
    print("L1 histogram distance matrix (rows = input image, cols = reference):")
    header = "        " + " ".join(f"ref{i:02d}" for i in range(NUM_IMAGES))
    print(header)
    for i, hi in enumerate(hists):
        cols = " ".join(f"{l1(hi, hj):6d}" for hj in hists)
        print(f"img{i:02d}  {cols}   [{labels[i]}]")
    print()
    print("Nearest reference for each image (distance, best_id, label):")
    for i, hi in enumerate(hists):
        d = [l1(hi, hj) for hj in hists]
        best = min(range(NUM_IMAGES), key=lambda j: d[j])
        print(f"  img{i:02d}: best_id={best}  distance={d[best]}  ref_label={labels[best]}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate src/template_rom.vhd from the gallery hex images."
    )
    parser.add_argument(
        "--stats", action="store_true",
        help="print the L1 histogram distance matrix after generating the ROM",
    )
    args = parser.parse_args(argv)

    script_dir = Path(__file__).resolve().parent
    proj_root = script_dir.parent
    img_dir = proj_root / "images"
    out_file = proj_root / "src" / "template_rom.vhd"

    labels = read_labels(img_dir / "labels.txt")
    hists: list[list[int]] = []
    for i in range(NUM_IMAGES):
        px = load_hex(img_dir / f"img{i:02d}.hex")
        hists.append(lbp_histogram(preprocess(px)))

    vhdl = build_vhdl(hists, labels, "images/img00.hex .. img09.hex")
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(vhdl, encoding="ascii")

    print(f"Wrote {out_file}")
    for i, hist in enumerate(hists):
        top = sorted(range(BINS), key=lambda b: hist[b], reverse=True)[:3]
        print(
            f"  img{i:02d}.hex  label={labels[i]:9s}  "
            f"samples={sum(hist)}  top_bins=" +
            ", ".join(f"{b:02X}:{hist[b]}" for b in top)
        )

    if args.stats:
        print()
        print_stats(hists, labels)
    return 0


if __name__ == "__main__":
    sys.exit(main())
