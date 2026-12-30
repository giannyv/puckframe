#!/usr/bin/env python3
"""Genera el icono 1024x1024 de PuckFrame (brackets amarillos sobre negro).
Solo stdlib: el PNG no se versiona, se genera en CI antes de compilar."""
import struct, zlib, os

S = 1024
BG = (10, 10, 12)
YELLOW = (255, 214, 10)
rows = []
m, arm, t = 150, 300, 64  # margen, longitud del brazo, grosor
for y in range(S):
    row = bytearray()
    for x in range(S):
        px = BG
        # Cuatro esquinas tipo bracket
        in_x_arm = (m <= x < m + arm) or (S - m - arm <= x < S - m)
        in_y_arm = (m <= y < m + arm) or (S - m - arm <= y < S - m)
        in_x_bar = (m <= x < m + t) or (S - m - t <= x < S - m)
        in_y_bar = (m <= y < m + t) or (S - m - t <= y < S - m)
        if (in_y_bar and in_x_arm) or (in_x_bar and in_y_arm):
            px = YELLOW
        # Punto central (sujeto enfocado)
        dx, dy = x - S // 2, y - S // 2
        if dx * dx + dy * dy < 46 * 46:
            px = YELLOW
        row += bytes(px)
    rows.append(b"\x00" + bytes(row))
raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9))
       + chunk(b"IEND", b""))
out = os.path.join(os.path.dirname(__file__), "..",
                   "PuckFrame/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
with open(os.path.normpath(out), "wb") as f:
    f.write(png)
print("icono generado:", len(png), "bytes")
