#!/usr/bin/env python3
"""A face front on with a centimetre grid in the bind pose's own metres, so the eyes, the mouth and
the brows can be read off it for tools/add_face.py (tools/rig/faces.json).

  python3 tools/face_grid.py OUT.png MODEL.glb [x0 y0 ...]   optional points (bind metres) marked in green
"""
import sys
import numpy as np
from PIL import Image, ImageDraw
import face_shot as fs


def grid(path, marks=()):
    im, _ = fs.render(path)
    L = fs.LAST
    col = Image.fromarray(im[:fs.PX]).convert('RGB')
    d = ImageDraw.Draw(col)
    sc, hx, top, c, s = L['scale'], L['hx'], L['top'], L['c'], L['s']
    def px(x, y):  # bind metres -> pixel
        return ((x - c[0]) * s - hx) * sc + fs.PX / 2, (top - (y - c[1]) * s) * sc
    for k in range(-8, 9):  # verticals every cm, the centre line brighter
        x = c[0] + (hx + k * 0.01) / s
        X, _ = px(x, 0)
        d.line([(X, 0), (X, fs.PX)], fill=(255, 255, 0) if k == 0 else (90, 90, 40), width=1)
        if k % 2 == 0: d.text((X + 2, 2), '%+.2f' % x, fill=(255, 255, 0))
    y0 = c[1] + (top - fs.HEAD) / s
    for k in range(0, 35):
        y = round(y0 + k * 0.01, 2)
        _, Y = px(0, y)
        d.line([(0, Y), (fs.PX, Y)], fill=(60, 90, 120), width=1)
        if k % 2 == 0: d.text((2, Y - 10), '%.2f' % y, fill=(140, 200, 255))
    for i in range(0, len(marks), 2):
        X, Y = px(marks[i], marks[i + 1])
        d.ellipse([X - 4, Y - 4, X + 4, Y + 4], outline=(0, 255, 0), width=2)
    return col


if __name__ == '__main__':
    out, model = sys.argv[1], sys.argv[2]
    marks = [float(v) for v in sys.argv[3:]]
    grid(model, marks).save(out)
    print(out)
