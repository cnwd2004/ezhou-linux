#!/usr/bin/env python3
"""Generate brand-colored placeholder PNGs using only the Python standard library."""

import argparse
import os
import struct
import zlib


def chunk(tag, data):
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )


def parse_hex(value):
    value = value.lstrip("#")
    if len(value) != 6:
        raise ValueError("color must be 6 hex digits")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def make_image(width, height, color, accent):
    base = bytes(color) * width
    rows = [base for _ in range(height)]

    def rect(x0, y0, x1, y1, rgb):
        x0 = max(0, min(width, x0))
        x1 = max(0, min(width, x1))
        y0 = max(0, min(height, y0))
        y1 = max(0, min(height, y1))
        fill = bytes(rgb) * (x1 - x0)
        for y in range(y0, y1):
            rows[y] = rows[y][:x0 * 3] + fill + rows[y][x1 * 3:]

    bar = max(8, width // 80)
    rect(0, 0, bar, height, accent)
    rect(width - bar, 0, width, height, accent)
    rect(0, 0, width, max(6, height // 120), accent)
    rect(0, height - max(6, height // 120), width, height, accent)

    cx, cy = width // 2, height // 2
    bw, bh = width // 5, max(8, height // 60)
    rect(cx - bw // 2, cy - bh * 2, cx + bw // 2, cy - bh, accent)
    rect(cx - bw // 3, cy, cx + bw // 3, cy + bh, accent)
    rect(cx - bw // 6, cy + bh * 2, cx + bw // 6, cy + bh * 3, accent)

    raw = bytearray()
    for row in rows:
        raw.append(0)
        raw.extend(row)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    return png


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--name", default="wallpaper.png")
    parser.add_argument("--width", type=int, default=1920)
    parser.add_argument("--height", type=int, default=1080)
    parser.add_argument("--color", default="0C1F33")
    parser.add_argument("--accent", default="1D9E75")
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)
    path = os.path.join(args.out, args.name)
    with open(path, "wb") as handle:
        handle.write(make_image(
            args.width, args.height,
            parse_hex(args.color), parse_hex(args.accent),
        ))
    print(path)


if __name__ == "__main__":
    main()
