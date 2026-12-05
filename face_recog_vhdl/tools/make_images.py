#!/usr/bin/env python3
"""
make_images.py -- build the 10-image gallery for the face_recog_vhdl project.

The project works with 64x64 8-bit grayscale images stored as plain hex text
(one byte per line, raster order). This script either:

  * deterministically GENERATES 10 synthetic images (default), or
  * converts 10 real photos supplied by the student (--real FOLDER).

No VHDL is touched here. Output goes to ../images relative to this script.

Usage:
    python tools/make_images.py
    python tools/make_images.py --real <folder_with_10_photos>
"""

from __future__ import annotations

import argparse
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps

# ---------------------------------------------------------------------------
# Frozen constants (see PROJECT_CONTEXT.md)
# ---------------------------------------------------------------------------
IMG_W = 64
IMG_H = 64
PIXEL_W = 8
NUM_IMAGES = 10

# Synthetic images are drawn large, then downsampled for smoother edges.
SCALE = 4
HI_W = IMG_W * SCALE
HI_H = IMG_H * SCALE

# Label convention: images 00..02 are the positive ("your face") class.
POSITIVE_COUNT = 3

try:  # Pillow >= 9
    LANCZOS = Image.Resampling.LANCZOS
except AttributeError:  # older Pillow
    LANCZOS = Image.LANCZOS

IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".bmp", ".gif", ".tif", ".tiff", ".webp"}


# ---------------------------------------------------------------------------
# Small drawing helpers
# ---------------------------------------------------------------------------
def _canvas(fill: int = 24) -> Image.Image:
    """Blank high-resolution grayscale canvas."""
    return Image.new("L", (HI_W, HI_H), fill)


def _clamp(v: int) -> int:
    return max(0, min(255, int(v)))


# ---------------------------------------------------------------------------
# Positive class: a simple face, with small shifts / brightness changes
# ---------------------------------------------------------------------------
def _make_face(index: int) -> Image.Image:
    """img00..img02: ellipse face, two eyes, mouth; slight variation each time."""
    im = _canvas(28)
    d = ImageDraw.Draw(im)

    # Small shifts between the three samples (pixels in final image space).
    dx = (index - 1) * 2 * SCALE          # -2, 0, +2 px
    dy = (index % 2) * 1 * SCALE          #  0, 1,  0 px
    bright = index * 12                   # brightness change

    cx, cy = 32 * SCALE + dx, 34 * SCALE + dy
    rx, ry = 18 * SCALE, 22 * SCALE

    # Face ellipse.
    d.ellipse(
        [cx - rx, cy - ry, cx + rx, cy + ry],
        fill=_clamp(150 + bright),
        outline=_clamp(105 + bright),
        width=SCALE,
    )

    # Eyes (dark) with a tiny glint.
    eye_y = cy - 6 * SCALE
    for ex in (cx - 7 * SCALE, cx + 7 * SCALE):
        d.ellipse(
            [ex - 3 * SCALE, eye_y - 2 * SCALE, ex + 3 * SCALE, eye_y + 2 * SCALE],
            fill=_clamp(35 + bright // 3),
        )
        d.ellipse(
            [ex - SCALE, eye_y - SCALE, ex + SCALE, eye_y + SCALE],
            fill=12,
        )

    # Eyebrows.
    for ex in (cx - 7 * SCALE, cx + 7 * SCALE):
        d.line(
            [ex - 4 * SCALE, eye_y - 5 * SCALE, ex + 4 * SCALE, eye_y - 5 * SCALE],
            fill=_clamp(60 + bright // 2),
            width=SCALE,
        )

    # Mouth (arc) and a short nose line.
    d.arc(
        [cx - 6 * SCALE, cy + 2 * SCALE, cx + 6 * SCALE, cy + 12 * SCALE],
        start=10,
        end=170,
        fill=_clamp(70 + bright // 2),
        width=SCALE,
    )
    d.line([cx, cy - 2 * SCALE, cx, cy + 4 * SCALE], fill=_clamp(95 + bright), width=SCALE)

    return im


# ---------------------------------------------------------------------------
# Other class: clearly different patterns (7 variants, img03..img09)
# ---------------------------------------------------------------------------
def _other_tall_ellipse(index: int) -> Image.Image:
    im = _canvas(20)
    d = ImageDraw.Draw(im)
    cx, cy = 32 * SCALE, 32 * SCALE
    d.ellipse([cx - 11 * SCALE, cy - 25 * SCALE, cx + 11 * SCALE, cy + 25 * SCALE], fill=165)
    d.rectangle([0, cy - 2 * SCALE, HI_W, cy + 2 * SCALE], fill=45)
    return im


def _other_vertical_stripes(index: int) -> Image.Image:
    im = _canvas(0)
    d = ImageDraw.Draw(im)
    stripe = 5 * SCALE
    for x in range(0, HI_W, stripe * 2):
        d.rectangle([x, 0, x + stripe - 1, HI_H], fill=225)
    return im


def _other_checkerboard(index: int) -> Image.Image:
    im = _canvas(0)
    px = im.load()
    cell = 8 * SCALE
    for y in range(HI_H):
        for x in range(HI_W):
            bx, by = x // cell, y // cell
            px[x, y] = 220 if (bx + by) % 2 == 0 else 35
    return im


def _other_noise(index: int) -> Image.Image:
    rng = random.Random(20240607 + 17 * index)
    im = _canvas(0)
    px = im.load()
    for y in range(HI_H):
        for x in range(HI_W):
            px[x, y] = rng.randrange(0, 256)
    return im


def _other_rings(index: int) -> Image.Image:
    im = _canvas(30)
    d = ImageDraw.Draw(im)
    cx, cy = 32 * SCALE, 32 * SCALE
    for r in range(30 * SCALE, 0, -3 * SCALE):
        shade = 60 if (r // (3 * SCALE)) % 2 else 205
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=shade)
    return im


def _other_diagonal_stripes(index: int) -> Image.Image:
    im = _canvas(0)
    px = im.load()
    period = 9 * SCALE
    for y in range(HI_H):
        for x in range(HI_W):
            px[x, y] = 235 if ((x + y) // period) % 2 == 0 else 25
    return im


def _other_spotted_block(index: int) -> Image.Image:
    im = _canvas(40)
    d = ImageDraw.Draw(im)
    d.rectangle([10 * SCALE, 10 * SCALE, 54 * SCALE, 54 * SCALE], fill=180)
    for (sx, sy) in ((18, 18), (46, 18), (18, 46), (46, 46), (32, 32)):
        d.ellipse(
            [(sx - 4) * SCALE, (sy - 4) * SCALE, (sx + 4) * SCALE, (sy + 4) * SCALE],
            fill=20,
        )
    return im


OTHERS = [
    _other_tall_ellipse,
    _other_vertical_stripes,
    _other_checkerboard,
    _other_noise,
    _other_rings,
    _other_diagonal_stripes,
    _other_spotted_block,
]


# ---------------------------------------------------------------------------
# Common conversion pipeline
# ---------------------------------------------------------------------------
def finalize(image: Image.Image) -> Image.Image:
    """Grayscale -> resize to 64x64 -> explicit 8-bit quantization."""
    if image.mode != "L":
        image = ImageOps.grayscale(image)
    image = ImageOps.exif_transpose(image) if image.getexif() else image
    image = image.resize((IMG_W, IMG_H), LANCZOS)
    return image.point(lambda v: _clamp(v))


def generate_synthetic() -> list[Image.Image]:
    images: list[Image.Image] = []
    for i in range(NUM_IMAGES):
        raw = _make_face(i) if i < POSITIVE_COUNT else OTHERS[i - POSITIVE_COUNT](i)
        images.append(finalize(raw))
    return images


def load_real(folder: Path) -> list[Image.Image]:
    photos = sorted(
        p for p in folder.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_SUFFIXES
    )
    if len(photos) != NUM_IMAGES:
        raise SystemExit(
            f"--real folder must contain exactly {NUM_IMAGES} images, "
            f"found {len(photos)} in {folder}"
        )
    images = []
    for p in photos:
        with Image.open(p) as im:
            images.append(finalize(im.copy()))
    return images


def read_real_labels(folder: Path) -> dict[str, str] | None:
    """Optional labels.txt in the real-photo folder: 'img00 your_face' etc."""
    path = folder / "labels.txt"
    if not path.exists():
        return None
    labels: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        parts = line.split()
        if len(parts) >= 2:
            labels[parts[0]] = parts[1]
    return labels


# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
def image_to_hex_lines(image: Image.Image) -> list[str]:
    px = image.load()
    return [
        f"{px[x, y]:02X}"
        for y in range(IMG_H)
        for x in range(IMG_W)
    ]


def write_outputs(images: list[Image.Image], out_dir: Path, labels: list[str], source: str) -> list[list[str]]:
    out_dir.mkdir(parents=True, exist_ok=True)

    all_hex: list[list[str]] = []
    for i, image in enumerate(images):
        name = f"img{i:02d}"
        lines = image_to_hex_lines(image)
        if len(lines) != IMG_W * IMG_H:
            raise RuntimeError(f"{name}: expected {IMG_W * IMG_H} pixels, got {len(lines)}")
        (out_dir / f"{name}.hex").write_text("\n".join(lines) + "\n", encoding="ascii")
        all_hex.append(lines)

    (out_dir / "labels.txt").write_text(
        "".join(f"img{i:02d} {labels[i]}\n" for i in range(len(images))),
        encoding="ascii",
    )

    (out_dir / "README.md").write_text(
        build_images_readme(source),
        encoding="utf-8",
    )
    return all_hex


def build_images_readme(source: str) -> str:
    return f"""# Gallery image data (`images/`)

Generated by `tools/make_images.py` from **{source}**.

## Files

- `img00.hex` … `img09.hex` — one file per gallery image (10 files).
- `labels.txt` — one line per image: `<name> <label>`.
  `your_face` = positive class (img00..img02), `other` = negative class.

## Hex format

Each `.hex` file is **{IMG_W * IMG_H} lines** (one byte per line):

- Exactly **two uppercase hex digits** per line, e.g. `A7`, `00`, `FF`.
- Value range `00`–`FF` (8-bit grayscale: 0 = black, 255 = white).
- **Raster order**: row 0 first, left to right; then row 1, etc.
  Line index = `y * {IMG_W} + x`.
- No header, no comments, one trailing newline at the end of the file.

This maps directly onto the VHDL `pixel_array_t` (index `0` to `4095`).

## Regenerating

```powershell
python tools/make_images.py                 # deterministic synthetic set
python tools/make_images.py --real <folder>  # 10 real photos instead
```
"""


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate or convert the 10 gallery images for face_recog_vhdl."
    )
    parser.add_argument(
        "--real",
        metavar="FOLDER",
        type=Path,
        help="folder containing exactly 10 photos (otherwise synthetic images are generated)",
    )
    args = parser.parse_args(argv)

    script_dir = Path(__file__).resolve().parent
    out_dir = script_dir.parent / "images"

    if args.real is None:
        images = generate_synthetic()
        source = "deterministic synthetic generation"
    else:
        if not args.real.is_dir():
            raise SystemExit(f"Not a folder: {args.real}")
        images = load_real(args.real)
        source = f"real photos from {args.real}"

    supplied = read_real_labels(args.real) if args.real is not None else None
    labels = [
        (supplied or {}).get(f"img{i:02d}", "your_face" if i < POSITIVE_COUNT else "other")
        for i in range(NUM_IMAGES)
    ]

    all_hex = write_outputs(images, out_dir, labels, source)

    print(f"Source: {source}")
    print(f"Wrote {len(all_hex)} hex files to {out_dir}")
    for i in range(NUM_IMAGES):
        print(f"  img{i:02d}.hex  ({len(all_hex[i])} values)  label={labels[i]}")
    print("Wrote labels.txt and README.md")
    print("img00.hex first 16 pixel values (raster order):")
    print("  " + " ".join(all_hex[0][:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
