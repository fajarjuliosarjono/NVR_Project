#!/usr/bin/env python3
"""Membuat ikon aplikasi NVR (1024x1024 PNG, tanpa transparansi) tanpa dependensi eksternal.

Pakai:  python3 mobile/tool/make_icon.py mobile/tool/icon.png
Ukuran lain dibuat dengan `sips -z` (lihat tool/apply_icon.sh).
"""
import math
import struct
import sys
import zlib

N = 1024


def smooth(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)


def sd_round_box(px, py, cx, cy, hw, hh, r):
    qx = abs(px - cx) - (hw - r)
    qy = abs(py - cy) - (hh - r)
    return math.hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - r


def sd_circle(px, py, cx, cy, r):
    return math.hypot(px - cx, py - cy) - r


def cover(d, aa=1.6):
    """Cakupan 0..1 dari jarak bertanda (negatif = di dalam)."""
    return 1.0 - smooth(-aa, aa, d)


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


C1 = (79, 70, 229)    # indigo
C2 = (124, 58, 237)   # ungu
WHITE = (255, 255, 255)
REC = (239, 68, 68)   # merah (titik rekam)


def pixel(x, y):
    u, v = x / N, y / N
    bg = mix(C1, C2, (u + v) / 2)
    col = bg

    # badan kamera
    body = sd_round_box(x, y, 512, 560, 300, 205, 70)
    # tonjolan di atas (viewfinder)
    bump = sd_round_box(x, y, 410, 372, 120, 52, 34)
    shape = min(body, bump)
    col = mix(col, WHITE, cover(shape))

    # lensa: cincin gradien di dalam badan
    ring = sd_circle(x, y, 512, 560, 128)
    col = mix(col, bg, cover(ring))
    col = mix(col, WHITE, cover(sd_circle(x, y, 512, 560, 74)))
    col = mix(col, mix(C1, C2, 0.5), cover(sd_circle(x, y, 512, 560, 52)))

    # titik rekam di pojok kanan atas badan
    col = mix(col, REC, cover(sd_circle(x, y, 735, 430, 26)))
    return col


def main(path):
    raw = bytearray()
    for y in range(N):
        raw.append(0)  # filter none
        for x in range(N):
            r, g, b = pixel(x + 0.5, y + 0.5)
            raw += bytes((int(r + 0.5), int(g + 0.5), int(b + 0.5)))

    def chunk(tag, data):
        c = struct.pack('>I', len(data)) + tag + data
        return c + struct.pack('>I', zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', N, N, 8, 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(png)
    print('ditulis', path, len(png), 'byte')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'icon.png')
