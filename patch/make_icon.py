#!/usr/bin/env python3
"""Generate a white/blue four-square Windows-style icon set (stdlib only)."""
import json
import pathlib
import struct
import sys
import zlib

BLUE = (0x00, 0x78, 0xD4, 0xFF)
WHITE = (0xFF, 0xFF, 0xFF, 0xFF)


def png_chunk(tag: bytes, data: bytes) -> bytes:
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))


def write_png(path: pathlib.Path, width: int, height: int) -> None:
    # Geometry follows the classic four-pane Windows mark on a white tile.
    margin = max(1, int(width * 0.085))
    gap = max(1, int(width * 0.045))
    side = max(1, (min(width, height) - 2 * margin - gap) // 2)
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # PNG filter: none
        for x in range(width):
            in_blue = False
            for gx in (0, 1):
                for gy in (0, 1):
                    x0 = margin + gx * (side + gap)
                    y0 = margin + gy * (side + gap)
                    if x0 <= x < x0 + side and y0 <= y < y0 + side:
                        in_blue = True
            rows.extend(BLUE if in_blue else WHITE)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    data = (b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", ihdr)
            + png_chunk(b"IDAT", zlib.compress(bytes(rows), 9))
            + png_chunk(b"IEND", b""))
    path.write_bytes(data)


def main() -> None:
    catalog = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    contents = json.loads((catalog / "Contents.json").read_text(encoding="utf-8"))
    for item in contents.get("images", []):
        filename = item.get("filename")
        if not filename:
            continue
        size = item.get("size", "1024x1024")
        w, h = (int(round(float(v))) for v in size.lower().split("x"))
        scale = item.get("scale", "1x")
        factor = 2 if scale == "2x" else 3 if scale == "3x" else 1
        write_png(catalog / filename, w * factor, h * factor)
        print(f"icon {filename} {w * factor}x{h * factor}")


if __name__ == "__main__":
    main()
