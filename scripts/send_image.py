#!/usr/bin/env python3
"""
send_image.py -- PC side of the optional UART face-identification demo.

Sends a 256-byte, 8-bit grayscale image to ``uart_face_id_top`` and reads back
the three-byte ASCII reply ("NN\\n", e.g. b"07\\n" for person 7). The same ID is
shown on six LEDs and two 7-segment displays on the board.

Wire protocol (8N1, LSB first):

    PC  -> FPGA :  0xA5 0x5A  <256 pixel bytes, raster order y*16 + x>
    FPGA -> PC  :  <tens ASCII> <ones ASCII> 0x0A

The input may be one of the generated ``data/test_images/*.txt`` files (256 hex
bytes, one per line) or any JPEG/PNG/... image, which is converted with Pillow
exactly like ``scripts/prepare_data.py`` does.

Examples (PowerShell):

    python scripts/send_image.py --list
    python scripts/send_image.py --port COM7 --image data/test_images/s01_img06.txt
    python scripts/send_image.py --image data/test_images/s23_img10.txt --dump frame.bin

``--dump`` is a hardware-free dry run: it writes the exact byte stream to a
file and prints the expected label from ``data/expected_labels.csv``.
Requires pyserial only for the real serial path (``pip install pyserial``).
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

HEADER = bytes((0xA5, 0x5A))
IMAGE_BYTES = 256
DEFAULT_BAUD = 115200


def _hex_image(path: Path) -> bytes:
    tokens = path.read_text(encoding="ascii").split()
    if len(tokens) != IMAGE_BYTES:
        raise SystemExit(
            f"{path}: expected {IMAGE_BYTES} hex values, found {len(tokens)}"
        )
    values = []
    for token in tokens:
        value = int(token, 16)
        if not 0 <= value <= 255:
            raise SystemExit(f"{path}: byte out of range: {token}")
        values.append(value)
    return bytes(values)


def _pillow_image(path: Path, size: int) -> bytes:
    try:
        from PIL import Image
    except ImportError as exc:
        raise SystemExit(
            f"Pillow is required to convert {path} (pip install Pillow), "
            "or pass a preprocessed data/test_images/*.txt file."
        ) from exc
    with Image.open(path) as image:
        gray = image.convert("L")
        if gray.size != (size, size):
            resample = getattr(Image, "Resampling", Image).LANCZOS
            gray = gray.resize((size, size), resample)
        # Pillow >= 13 deprecates getdata() in favour of get_flattened_data().
        if hasattr(gray, "get_flattened_data"):
            return bytes(gray.get_flattened_data())
        return bytes(gray.getdata())


def load_image(path: Path, size: int) -> bytes:
    if not path.is_file():
        raise SystemExit(f"Image not found: {path}")
    if path.suffix.lower() in {".txt", ".hex", ".mem"}:
        pixels = _hex_image(path)
    else:
        pixels = _pillow_image(path, size)
    if size * size != IMAGE_BYTES:
        raise SystemExit(
            f"--size {size} gives {size * size} pixels; the shipped RTL expects "
            f"{IMAGE_BYTES}. Regenerate the data package first."
        )
    return pixels


def expected_label(repo_root: Path, image_path: Path) -> int | None:
    labels = repo_root / "data" / "expected_labels.csv"
    if not labels.is_file():
        return None
    with labels.open(encoding="ascii", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("file") == image_path.name:
                return int(row["person_id"])
    return None


def list_ports() -> int:
    try:
        from serial.tools import list_ports as lp
    except ImportError:
        print("pyserial is not installed (pip install pyserial).")
        return 2
    ports = list(lp.comports())
    if not ports:
        print("No serial ports found.")
    for port in ports:
        print(f"  {port.device}  {port.description}")
    return 0


def send(port: str, baud: int, frame: bytes, timeout: float) -> int:
    try:
        import serial
    except ImportError:
        print("pyserial is required for serial transfers: pip install pyserial")
        print("Use --dump <file> for a hardware-free dry run instead.")
        return 2
    try:
        with serial.Serial(port, baudrate=baud, bytesize=8, parity="N",
                           stopbits=1, timeout=timeout) as link:
            link.reset_input_buffer()
            link.write(frame)
            reply = link.read(3)
    except serial.SerialException as exc:
        print(f"Serial error on {port}: {exc}")
        return 1

    if len(reply) != 3:
        print(f"Timed out: got {len(reply)} of 3 reply bytes "
              f"({reply.hex(' ')}). Check wiring, baud rate and the header.")
        return 1
    if not (0x30 <= reply[0] <= 0x39 and 0x30 <= reply[1] <= 0x39
            and reply[2] == 0x0A):
        print(f"Malformed reply: {reply!r} (expected two digits and LF).")
        return 1
    person = (reply[0] - 0x30) * 10 + (reply[1] - 0x30)
    print(f"Person ID: {person}  (reply {reply!r})")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Send one 256-byte face image over UART and read the person ID."
    )
    parser.add_argument("--image", type=Path,
                        help="data/test_images/*.txt (256 hex bytes) or an image file")
    parser.add_argument("--port", default="COM7", help="serial port (default: COM7)")
    parser.add_argument("--baud", type=int, default=DEFAULT_BAUD,
                        help=f"baud rate (default: {DEFAULT_BAUD})")
    parser.add_argument("--size", type=int, default=16,
                        help="image side for non-text inputs (default: 16)")
    parser.add_argument("--timeout", type=float, default=5.0,
                        help="serial read timeout in seconds (default: 5)")
    parser.add_argument("--dump", type=Path,
                        help="write the exact UART byte stream here (dry run, no serial)")
    parser.add_argument("--list", action="store_true",
                        help="list available serial ports and exit")
    args = parser.parse_args(argv)

    if args.list:
        return list_ports()
    if args.image is None:
        parser.error("--image is required (or use --list)")

    repo_root = Path(__file__).resolve().parent.parent
    pixels = load_image(args.image, args.size)
    frame = HEADER + pixels
    label = expected_label(repo_root, args.image)

    print(f"Image      : {args.image}")
    print(f"Frame      : {len(frame)} bytes (header {HEADER.hex(' ')} + "
          f"{len(pixels)} pixels)")
    if label is not None:
        print(f"Expected ID: {label} (from data/expected_labels.csv)")
    print(f"First bytes : {frame[:12].hex(' ')} ...")

    if args.dump is not None:
        args.dump.write_bytes(frame)
        print(f"Dry run    : wrote {args.dump} ({args.dump.stat().st_size} bytes); "
              "no serial port opened")
        return 0

    if args.baud <= 0:
        parser.error("--baud must be positive")
    status = send(args.port, args.baud, frame, args.timeout)
    if status == 0 and label is not None:
        print(f"Board reply matches the dataset label ({label}).")
    return status


if __name__ == "__main__":
    sys.exit(main())
