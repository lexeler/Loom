#!/usr/bin/env python3
"""Writes mac_layers.rgba: the middle 120 x 100 device pixels of `loomc shot`
(400 x 700 points at 2x) for every page of layers.txt, straight RGBA over white.
Usage: make_layers.py path/to/loomc"""
import os, struct, subprocess, sys, tempfile, zlib

W, H, CW, CH = 800, 1400, 120, 100

def decode(path):
    data = open(path, 'rb').read()
    i, idat, ct = 8, b'', 6
    while i < len(data):
        n, = struct.unpack('>I', data[i:i + 4])
        kind, body = data[i + 4:i + 8], data[i + 8:i + 8 + n]
        i += 12 + n
        if kind == b'IHDR':
            w, h, _, ct = struct.unpack('>IIBB', body[:10])
            assert (w, h) == (W, H)
        if kind == b'IDAT':
            idat += body
    raw, bpp = zlib.decompress(idat), 4 if ct == 6 else 3
    rows, prev, pos = [], bytearray(W * bpp), 0
    for _ in range(H):
        f = raw[pos]; pos += 1
        line = bytearray(raw[pos:pos + W * bpp]); pos += W * bpp
        for x in range(len(line)):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line); prev = line
    return rows, bpp

loomc = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
out = bytearray()
for case in open(os.path.join(here, 'layers.txt')).read().strip().split('\n\n'):
    name, source = case.split('\n', 1)
    with tempfile.TemporaryDirectory() as folder:
        screen, shot = os.path.join(folder, name + '.loom'), os.path.join(folder, name + '.png')
        open(screen, 'w').write(source + '\n')
        subprocess.run([loomc, 'shot', screen, shot], check=True, stdout=subprocess.DEVNULL)
        rows, bpp = decode(shot)
    left, top = (W - CW) // 2, (H - CH) // 2
    for y in range(top, top + CH):
        for x in range(left, left + CW):
            px = rows[y][x * bpp:x * bpp + 3]
            out += bytes(px) + b'\xff'
open(os.path.join(here, 'mac_layers.rgba'), 'wb').write(out)
