#!/usr/bin/env python3
"""
prepare_data.py -- offline dataset preparation + golden reference model.

Converts the AT&T/ORL face set into the text/VHDL artifacts consumed by the
face-identification RTL, and reports the accuracy of a pure-Python SAD
nearest-neighbour classifier on held-out images.

Pipeline
--------
  1. Discover the ORL folder (any common naming: att_faces_jpg,
     att_faces_jpgfile, s1..s40 or flat s1_1.jpg names) and print the
     structure that was found.
  2. Convert each image to grayscale, resize to SIZE x SIZE (default 16x16),
     8-bit, raster order (index y*SIZE + x).
  3. Split per person: images 1..K -> training (stored templates),
     images K+1..10 -> test (never stored for that person).
  4. Write to data/:
       templates.mem         one hex byte per line, all templates concatenated
       templates_pkg.vhd     VHDL-93 constant array (XST ROM-fallback package)
       test_images/*.txt     one 256-hex-line file per held-out test image
       training_images/*.txt one 256-hex-line file per stored training image
       expected_labels.csv   file -> person_id (1..40)
  5. Run the golden model by reading the written files back from disk, and
     print accuracy for the selected mode plus a cross-check of the other mode.

Modes
-----
  exemplar (default) : store all K training images per person; a person's
                       score is the minimum SAD over those K exemplars.
  mean               : store one rounded integer mean image per person.

Usage
-----
  python scripts/prepare_data.py
  python scripts/prepare_data.py --K 5 --size 16 --mode exemplar
  python scripts/prepare_data.py --mode mean --dataset path/to/att_faces_jpg

With the default output directory the generated VHDL package is also copied to
rtl/templates_pkg.vhd so the RTL always compiles the templates just written;
pass --no-rtl-copy to leave the RTL package untouched.

Phase-1 golden numbers to reproduce (SIZE=16, K=5):
  exemplar mode: 96.00% (192/200)      mean mode: 85.50% (171/200)
"""

from __future__ import annotations

import argparse
import csv
import re
import sys
from pathlib import Path
from typing import Dict, List, Sequence, Tuple

import numpy as np
from PIL import Image

IMAGE_SUFFIXES = {
    ".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff", ".webp", ".pgm"
}
PERSONS_EXPECTED = 40
IMAGES_PER_PERSON_EXPECTED = 10

try:  # Pillow >= 9
    RESAMPLE = Image.Resampling.LANCZOS
except AttributeError:  # older Pillow
    RESAMPLE = Image.LANCZOS

_SUBJECT_RE = re.compile(r"^(?:s|subject|person|p)?\s*0*(\d+)$", re.IGNORECASE)
_FLAT_RE = re.compile(r"^(?:s|subject|person|p)?\s*0*(\d+)[._-]0*(\d+)$", re.IGNORECASE)
_NUMBER_RE = re.compile(r"^0*(\d+)$")


# ---------------------------------------------------------------------------
# Dataset discovery -- print the structure before doing any work
# ---------------------------------------------------------------------------
def default_dataset(script_dir: Path) -> Path:
    root = script_dir.parent
    candidates = [
        root / "att_faces_jpg",
        root / "att_faces_jpgfile",
        root / "legacy" / "face_recog_vhdl" / "att_faces_jpg",
        root / "legacy" / "face_recog_vhdl" / "att_faces_jpgfile",
        Path.cwd() / "att_faces_jpg",
        Path.cwd() / "att_faces_jpgfile",
    ]
    for candidate in candidates:
        if candidate.is_dir():
            return candidate
    return candidates[0]  # reported with a clear error by discover()


def _numbered_images(folder: Path) -> Dict[int, Path]:
    found: Dict[int, Path] = {}
    for path in folder.iterdir():
        if path.is_file() and path.suffix.lower() in IMAGE_SUFFIXES:
            match = _NUMBER_RE.match(path.stem)
            if match:
                found[int(match.group(1))] = path
    return found


def discover(root: Path, depth: int = 0) -> Dict[int, Dict[int, Path]]:
    """Return {person_id: {image_number: Path}} for subject dirs or flat names."""
    if not root.is_dir():
        raise SystemExit(f"Dataset folder not found: {root}\nPass --dataset <folder>.")

    by_subject: Dict[int, Dict[int, Path]] = {}
    for folder in root.iterdir():
        if not folder.is_dir():
            continue
        match = _SUBJECT_RE.match(folder.stem)
        if match:
            images = _numbered_images(folder)
            if images:
                by_subject[int(match.group(1))] = images
    if len(by_subject) >= 2:
        return by_subject

    by_filename: Dict[int, Dict[int, Path]] = {}
    for path in root.iterdir():
        if path.is_file() and path.suffix.lower() in IMAGE_SUFFIXES:
            match = _FLAT_RE.match(path.stem)
            if match:
                by_filename.setdefault(int(match.group(1)), {})[int(match.group(2))] = path
    if len(by_filename) >= 2:
        return by_filename

    # One wrapper directory (e.g. the user pointed at the project folder).
    child_dirs = [d for d in root.iterdir() if d.is_dir() and not d.name.startswith(".")]
    if depth < 2 and len(child_dirs) == 1 and child_dirs[0].name != "s1":
        return discover(child_dirs[0], depth + 1)

    raise SystemExit(
        f"No recognizable ORL structure under {root}. Expected subject folders "
        "s1..s40 with numbered images, or flat names like s1_1.jpg."
    )


def print_structure(root: Path, data: Dict[int, Dict[int, Path]]) -> None:
    persons = sorted(data)
    counts = [len(data[p]) for p in persons]
    sample = persons[0]
    sample_names = [data[sample][n].name for n in sorted(data[sample])]
    print("=== Dataset structure detected ===")
    print(f"  root             : {root}")
    print(f"  subjects         : {len(persons)} (IDs {persons[0]}..{persons[-1]})")
    shown = ", ".join(f"s{p}" for p in persons[:5]) + ", ..., " + f"s{persons[-1]}"
    print(f"  subject folders  : {shown}")
    print(f"  images/subject   : min={min(counts)}, max={max(counts)}, total={sum(counts)}")
    print(f"  example {('s%d' % sample):<10}: {', '.join(sample_names[:4])}, ..., {sample_names[-1]}")
    first = data[sample][sorted(data[sample])[0]]
    with Image.open(first) as image:
        print(
            f"  source image     : {image.format} {image.size[0]}x{image.size[1]} "
            f"mode={image.mode}"
        )
    print()


# ---------------------------------------------------------------------------
# Image loading and template construction
# ---------------------------------------------------------------------------
def load_image(path: Path, size: int) -> np.ndarray:
    with Image.open(path) as image:
        gray = image.convert("L")
        if gray.size != (size, size):
            gray = gray.resize((size, size), RESAMPLE)
        # Flatten to raster order so index = y * size + x throughout.
        return np.array(gray, dtype=np.uint8).reshape(-1)


def load_faces(
    data: Dict[int, Dict[int, Path]], persons: Sequence[int], k: int, size: int
) -> Dict[int, Dict[int, np.ndarray]]:
    faces: Dict[int, Dict[int, np.ndarray]] = {}
    for person in persons:
        faces[person] = {}
        for number in range(1, IMAGES_PER_PERSON_EXPECTED + 1):
            if number not in data[person]:
                raise SystemExit(
                    f"Subject {person} is missing image {number} "
                    f"(needed for the 1..K / K+1..10 split)."
                )
            faces[person][number] = load_image(data[person][number], size)
    return faces


def build_templates(
    faces: Dict[int, Dict[int, np.ndarray]],
    persons: Sequence[int],
    k: int,
    mode: str,
) -> List[Tuple[int, int, np.ndarray]]:
    """Return [(person_id, exemplar_index, pixels)] ordered by person then exemplar."""
    templates: List[Tuple[int, int, np.ndarray]] = []
    for person in persons:
        training = [faces[person][n] for n in range(1, k + 1)]
        if mode == "exemplar":
            for index, image in enumerate(training, start=1):
                templates.append((person, index, image.copy()))
        else:
            totals = np.zeros(training[0].shape, dtype=np.int64)
            for image in training:
                totals += image.astype(np.int64)
            # Integer round-half-up, identical to the Phase-1 golden probe.
            mean = ((totals + k // 2) // k).clip(0, 255).astype(np.uint8)
            templates.append((person, 0, mean))
    return templates


# ---------------------------------------------------------------------------
# Pure-Python golden model (integer SAD, lowest person ID wins ties)
# ---------------------------------------------------------------------------
def sad(a: Sequence[int], b: Sequence[int]) -> int:
    total = 0
    for x, y in zip(a, b):
        diff = x - y
        total += diff if diff >= 0 else -diff
    return total


def evaluate(
    templates: Sequence[Tuple[int, Sequence[int]]],
    tests: Sequence[Tuple[str, int, Sequence[int]]],
) -> Tuple[int, int]:
    correct = 0
    for _name, person, query in tests:
        best_distance = -1
        best_person = -1
        for template_person, pixels in templates:
            distance = sad(query, pixels)
            if best_distance < 0 or distance < best_distance:
                best_distance = distance
                best_person = template_person
        if best_person == person:
            correct += 1
    return correct, len(tests)


# ---------------------------------------------------------------------------
# Output writers
# ---------------------------------------------------------------------------
def write_templates_mem(path: Path, templates: Sequence[Tuple[int, int, np.ndarray]]) -> None:
    with path.open("w", encoding="ascii", newline="\n") as handle:
        for _person, _exemplar, pixels in templates:
            for value in pixels:
                handle.write(f"{int(value):02X}\n")


def write_vhdl_package(
    path: Path,
    templates: Sequence[Tuple[int, int, np.ndarray]],
    persons: Sequence[int],
    k: int,
    mode: str,
    size: int,
) -> None:
    pixels = size * size
    exemplars = k if mode == "exemplar" else 1
    count = len(templates)
    lines: List[str] = [
        "--------------------------------------------------------------------------------",
        "-- templates_pkg.vhd",
        "--",
        "-- GENERATED FILE -- do not edit by hand.",
        "-- Produced by scripts/prepare_data.py from the AT&T/ORL JPEG set.",
        f"-- mode={mode}, K={k}, IMG_SIZE={size}, PERSONS={len(persons)}, TEMPLATES={count}",
        "--",
        "-- VHDL-93 package of constant templates. XST generally infers this as a",
        "-- ROM when reads are synchronous (registered address). If it does not,",
        "-- switch to a CORE Generator .coe initialised BRAM (see docs/01_spec.md).",
        "-- PERSON_ID_OF_TEMPLATE avoids an on-chip division by K when K is not a",
        "-- power of two: template index t belongs to the returned person ID.",
        "--",
        "-- Language target: VHDL-93. Only ieee.std_logic_1164; no textio, no",
        "-- VHDL-2008 constructs, no vendor attributes.",
        "--------------------------------------------------------------------------------",
        "",
        "library ieee;",
        "use ieee.std_logic_1164.all;",
        "",
        "package templates_pkg is",
        "",
        f"  constant IMG_SIZE     : natural := {size};",
        f"  constant IMG_PIXELS   : natural := {pixels};",
        f"  constant PERSONS      : natural := {len(persons)};",
        f"  constant EXEMPLARS    : natural := {exemplars};",
        f"  constant TEMPLATES_N  : natural := {count};",
        "  constant PIXEL_W      : natural := 8;",
        "  constant PERSON_ID_W  : natural := 6;",
        "",
        "  type pixel_vector_t is array (natural range <>)",
        "    of std_logic_vector(PIXEL_W - 1 downto 0);",
        "  type template_array_t is array (natural range <>)",
        "    of pixel_vector_t(0 to IMG_PIXELS - 1);",
        "  type id_vector_t is array (natural range <>)",
        "    of std_logic_vector(PERSON_ID_W - 1 downto 0);",
        "",
        "  constant TEMPLATES : template_array_t(0 to TEMPLATES_N - 1) := (",
    ]

    for index, (person, exemplar, image) in enumerate(templates):
        if mode == "exemplar":
            label = f"person {person:02d}, training image {exemplar}"
        else:
            label = f"person {person:02d}, mean of images 1..{k}"
        lines.append(f"    -- template {index}: {label}")
        lines.append("    (")
        for start in range(0, pixels, 16):
            chunk = image[start:start + 16]
            values = ", ".join(f'x"{int(v):02X}"' for v in chunk)
            comma = "," if start + 16 < pixels else ""
            lines.append(f"      {values}{comma}")
        lines.append("    )" + ("," if index < count - 1 else ""))
    lines.append("  );")
    lines.append("")

    lines.append("  constant PERSON_ID_OF_TEMPLATE : id_vector_t(0 to TEMPLATES_N - 1) := (")
    for start in range(0, count, 12):
        chunk = templates[start:start + 12]
        values = ", ".join(f'"{person:06b}"' for person, _ex, _img in chunk)
        comma = "," if start + 12 < count else ""
        lines.append(f"    {values}{comma}   -- templates {start}..{start + len(chunk) - 1}")
    lines.append("  );")
    lines.append("")
    lines.append("end package templates_pkg;")
    lines.append("")
    lines.append("package body templates_pkg is")
    lines.append("end package body templates_pkg;")
    lines.append("")
    path.write_text("\n".join(lines), encoding="ascii")


def write_test_images(
    directory: Path,
    faces: Dict[int, Dict[int, np.ndarray]],
    persons: Sequence[int],
    k: int,
) -> List[Tuple[str, int, np.ndarray]]:
    directory.mkdir(parents=True, exist_ok=True)
    written: List[Tuple[str, int, np.ndarray]] = []
    for person in persons:
        for number in range(k + 1, IMAGES_PER_PERSON_EXPECTED + 1):
            name = f"s{person:02d}_img{number:02d}.txt"
            pixels = faces[person][number]
            (directory / name).write_text(
                "\n".join(f"{int(value):02X}" for value in pixels) + "\n",
                encoding="ascii",
            )
            written.append((name, person, pixels))
    return written


def write_training_images(
    directory: Path,
    faces: Dict[int, Dict[int, np.ndarray]],
    persons: Sequence[int],
    k: int,
) -> List[Tuple[str, int, np.ndarray]]:
    """Stored images 1..K, used by the regression TB for the distance-0 check."""
    directory.mkdir(parents=True, exist_ok=True)
    written: List[Tuple[str, int, np.ndarray]] = []
    for person in persons:
        for number in range(1, k + 1):
            name = f"s{person:02d}_img{number:02d}.txt"
            pixels = faces[person][number]
            (directory / name).write_text(
                "\n".join(f"{int(value):02X}" for value in pixels) + "\n",
                encoding="ascii",
            )
            written.append((name, person, pixels))
    return written


def write_labels(path: Path, written: Sequence[Tuple[str, int, np.ndarray]]) -> None:
    with path.open("w", encoding="ascii", newline="\n") as handle:
        writer = csv.writer(handle)
        writer.writerow(["file", "person_id"])
        for name, person, _pixels in written:
            writer.writerow([name, person])


# ---------------------------------------------------------------------------
# Golden model reads the generated files back from disk (artifact validation)
# ---------------------------------------------------------------------------
def read_test_images(
    directory: Path, labels_path: Path, expected_pixels: int
) -> List[Tuple[str, int, List[int]]]:
    tests: List[Tuple[str, int, List[int]]] = []
    with labels_path.open("r", encoding="ascii", newline="") as handle:
        for row in csv.DictReader(handle):
            name = row["file"]
            values = [int(line, 16) for line in (directory / name).read_text(encoding="ascii").split()]
            if len(values) != expected_pixels:
                raise SystemExit(f"{name}: expected {expected_pixels} hex values, got {len(values)}")
            tests.append((name, int(row["person_id"]), values))
    return tests


def print_sizes(data_dir: Path, test_dir: Path) -> None:
    mem = data_dir / "templates.mem"
    pkg = data_dir / "templates_pkg.vhd"
    labels = data_dir / "expected_labels.csv"
    files = sorted(test_dir.glob("*.txt"))
    print("=== Output files ===")
    print(f"  {mem.relative_to(data_dir.parent)}: {mem.stat().st_size:,} bytes "
          f"({sum(1 for _ in mem.open(encoding='ascii')):,} hex lines)")
    print(f"  {pkg.relative_to(data_dir.parent)}: {pkg.stat().st_size:,} bytes")
    print(f"  {labels.relative_to(data_dir.parent)}: {labels.stat().st_size:,} bytes")
    print(f"  {test_dir.relative_to(data_dir.parent)}/: {len(files)} files, "
          f"{sum(p.stat().st_size for p in files):,} bytes")
    train_dir = data_dir / "training_images"
    train_files = sorted(train_dir.glob("*.txt"))
    print(f"  {train_dir.relative_to(data_dir.parent)}/: {len(train_files)} files, "
          f"{sum(p.stat().st_size for p in train_files):,} bytes")
    print(f"  one test image: {len(files[0].read_text(encoding='ascii').split()) if files else 0} hex values")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main(argv: Sequence[str] | None = None) -> int:
    script_dir = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(
        description="Prepare ORL data for the VHDL face-ID core and run the golden model."
    )
    parser.add_argument("--dataset", type=Path, default=None,
                        help="ORL folder (auto-detected when omitted)")
    parser.add_argument("--out-dir", type=Path, default=script_dir.parent / "data",
                        help="output directory (default: <repo>/data)")
    parser.add_argument("--size", type=int, default=16,
                        help="square image size in pixels (default: 16)")
    parser.add_argument("--K", type=int, default=5,
                        help="training images per person, 1..9 (default: 5)")
    parser.add_argument("--mode", choices=("exemplar", "mean"), default="exemplar",
                        help="template storage mode (default: exemplar)")
    parser.add_argument("--no-rtl-copy", action="store_true",
                        help="do not copy the generated package to rtl/ "
                             "(default: keep rtl/templates_pkg.vhd in sync)")
    args = parser.parse_args(argv)

    if args.size < 1:
        raise SystemExit("--size must be positive")
    if not 1 <= args.K < IMAGES_PER_PERSON_EXPECTED:
        raise SystemExit("--K must be in 1..9 (there must be at least one test image)")

    dataset = args.dataset if args.dataset is not None else default_dataset(script_dir)
    data = discover(dataset)
    print_structure(dataset, data)

    persons = sorted(data)
    if len(persons) != PERSONS_EXPECTED:
        print(f"  NOTE: expected {PERSONS_EXPECTED} persons, found {len(persons)}; "
              "continuing with the persons found.", file=sys.stderr)
    faces = load_faces(data, persons, args.K, args.size)

    templates = build_templates(faces, persons, args.K, args.mode)
    out_dir: Path = args.out_dir
    test_dir = out_dir / "test_images"
    out_dir.mkdir(parents=True, exist_ok=True)

    write_templates_mem(out_dir / "templates.mem", templates)
    pkg_path = out_dir / "templates_pkg.vhd"
    write_vhdl_package(pkg_path, templates, persons, args.K, args.mode, args.size)
    # The RTL compiles rtl/templates_pkg.vhd, so keep it in sync with data/.
    # Only for the default output directory: a custom --out-dir is an experiment.
    default_out = script_dir.parent / "data"
    if not args.no_rtl_copy and out_dir.resolve() == default_out.resolve():
        rtl_pkg = script_dir.parent / "rtl" / "templates_pkg.vhd"
        rtl_pkg.parent.mkdir(parents=True, exist_ok=True)
        rtl_pkg.write_text(pkg_path.read_text(encoding="ascii"), encoding="ascii")
        print(f"  synced RTL package: {rtl_pkg.relative_to(script_dir.parent)}")
    written = write_test_images(test_dir, faces, persons, args.K)
    write_training_images(out_dir / "training_images", faces, persons, args.K)
    write_labels(out_dir / "expected_labels.csv", written)

    pixels = args.size * args.size
    expected_mem_lines = len(persons) * (args.K if args.mode == "exemplar" else 1) * pixels
    mem_lines = sum(1 for _ in (out_dir / "templates.mem").open(encoding="ascii"))
    if mem_lines != expected_mem_lines:
        raise SystemExit(f"templates.mem has {mem_lines} lines, expected {expected_mem_lines}")

    tests = read_test_images(test_dir, out_dir / "expected_labels.csv", pixels)
    golden = [(person, [int(v) for v in arr]) for person, _exemplar, arr in templates]
    correct, total = evaluate(golden, tests)
    accuracy = 100.0 * correct / total if total else 0.0

    # Cross-check the mode that was not written, using the same held-out images.
    other_mode = "mean" if args.mode == "exemplar" else "exemplar"
    other_templates = build_templates(faces, persons, args.K, other_mode)
    other_golden = [(person, [int(v) for v in arr]) for person, _ex, arr in other_templates]
    other_correct, other_total = evaluate(other_golden, tests)

    print("=== Golden reference model (pure Python integer SAD) ===")
    print(f"  selected mode : {args.mode}, K={args.K}, size={args.size}x{args.size}")
    print(f"  templates     : {len(templates)} ({len(persons)} persons x "
          f"{args.K if args.mode == 'exemplar' else 1})")
    print(f"  test images   : {total} (held out: images {args.K + 1}..10 of each person)")
    print(f"  accuracy      : {accuracy:.2f}% ({correct}/{total})")
    print(f"  cross-check   : {other_mode} mode = "
          f"{100.0 * other_correct / other_total:.2f}% ({other_correct}/{other_total})")
    print()
    print_sizes(out_dir, test_dir)
    return 0


if __name__ == "__main__":
    sys.exit(main())
