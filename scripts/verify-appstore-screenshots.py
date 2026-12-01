#!/usr/bin/env python3
"""Check App Store screenshot PNGs are the exact pixel size and have no alpha.

Opaque RGBA captures are rewritten as RGB. Any pixel with alpha below 255
fails the check instead of being flattened onto a background.
"""

import struct
import sys
from pathlib import Path

from PIL import Image

EXPECTED = {
    "iphone69": (1320, 2868),
    "ipad13": (2064, 2752),
}


def png_ihdr(path: Path):
    with path.open("rb") as handle:
        signature = handle.read(8)
        if signature != b"\x89PNG\r\n\x1a\n":
            raise SystemExit(f"{path}: not a PNG")
        chunks = []
        while True:
            header = handle.read(8)
            if len(header) < 8:
                break
            length, ctype = struct.unpack(">I4s", header)
            data = handle.read(length)
            handle.read(4)
            chunks.append(ctype)
            if ctype == b"IHDR":
                width, height, bit_depth, color_type = struct.unpack(">IIBB", data[:10])
                ihdr = (width, height, bit_depth, color_type)
        return ihdr, chunks


def assert_fully_opaque(image: Image.Image, path: Path) -> None:
    if "A" not in image.getbands():
        return
    low, high = image.getchannel("A").getextrema()
    if low != 255 or high != 255:
        raise SystemExit(
            f"{path}: contains transparent pixels (alpha {low}-{high}); refusing to flatten"
        )


def ensure_rgb_png(path: Path, expected_size: tuple[int, int]) -> None:
    image = Image.open(path)
    image.load()
    if image.size != expected_size:
        raise SystemExit(
            f"{path}: {image.size[0]}x{image.size[1]} != {expected_size[0]}x{expected_size[1]}"
        )
    assert_fully_opaque(image, path)
    if image.mode != "RGB":
        image.convert("RGB").save(path, format="PNG", optimize=True)
    width, height, bit_depth, color_type = None, None, None, None
    (width, height, bit_depth, color_type), chunks = png_ihdr(path)
    if (width, height) != expected_size:
        raise SystemExit(f"{path}: IHDR {width}x{height} != {expected_size[0]}x{expected_size[1]}")
    if bit_depth != 8 or color_type != 2:
        raise SystemExit(f"{path}: expected 8-bit RGB, got bit depth {bit_depth} color type {color_type}")
    if b"tRNS" in chunks:
        raise SystemExit(f"{path}: PNG still has a tRNS chunk")
    print(f"OK {path} {width}x{height} RGB8 no-alpha")


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: verify-appstore-screenshots.py <appstore-screenshots-dir>")
    root = Path(sys.argv[1])
    for folder, size in EXPECTED.items():
        directory = root / folder
        files = sorted(directory.glob("*.png"))
        if not 3 <= len(files) <= 5:
            raise SystemExit(f"{folder}: expected 3 to 5 PNGs, found {len(files)}")
        for path in files:
            ensure_rgb_png(path, size)


if __name__ == "__main__":
    main()
