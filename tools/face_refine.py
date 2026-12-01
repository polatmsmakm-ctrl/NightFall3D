#!/usr/bin/env python3
"""Snap rough eye readings to the eye itself: the centre of the white of each eye (bright, grey, not
skin) on a tools/face_grid.py render, and the mouth to the darkest row between the lips. Writes the
result into tools/rig/faces.json and a check picture with the points marked.

  python3 tools/face_refine.py CHAR xL yL xR yR mouth_y [mid_x]  -> /tmp/faces/CHAR_ok.png
"""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw
import face_shot as fs
import face_grid as fgr

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    cid = sys.argv[1]
    v = [float(a) for a in sys.argv[2:]]
    xl, yl, xr, yr, my = v[:5]
    mid = v[5] if len(v) > 5 else None
    path = os.path.join(HERE, '..', 'assets', 'chars', cid + '.glb')
    im, _ = fs.render(path)
    L = fs.LAST
    col = im[:fs.PX].astype(float)
    sc, hx, top, c, s = L['scale'], L['hx'], L['top'], L['c'], L['s']
    def px(x, y): return ((x - c[0]) * s - hx) * sc + fs.PX / 2, (top - (y - c[1]) * s) * sc
    def mt(X, Y): return (X - fs.PX / 2) / sc / s + hx / s + c[0], c[1] + (top - Y / sc) / s
    lum = col.mean(axis=2)
    out = []
    for (x, y) in ((xl, yl), (xr, yr)):
        X, Y = px(x, y)
        # skin: the cheek under the eye; the eye: what is far from that colour, in a band the
        # height of an eye opening (the brow sits 12-15 mm higher and stays out)
        CX, CY = px(x, y - 0.022)
        skin = np.median(col[int(CY) - 4:int(CY) + 4, int(CX) - 4:int(CX) + 4].reshape(-1, 3), axis=0)
        rx, ry = 0.011 * sc, 0.0045 * sc
        x0, x1 = int(X - rx), int(X + rx); y0, y1 = int(Y - ry), int(Y + ry)
        sub = col[y0:y1, x0:x1]
        dist = np.linalg.norm(sub - skin, axis=2)
        w = np.clip(dist - 55.0, 0, None)
        if w.sum() > 200:
            ys, xs = np.mgrid[y0:y1, x0:x1]
            X2, Y2 = (xs * w).sum() / w.sum(), (ys * w).sum() / w.sum()
            out.append(mt(X2, Y2)); print('eye snapped by %.1f mm' % (np.hypot(X2 - X, Y2 - Y) / sc * 1000))
        else:
            out.append((x, y)); print('eye kept')
    out = [(float(a), float(b)) for a, b in out]
    # the mouth: the darkest row near the given height, over the middle of the lips
    mx_ = mid if mid is not None else (out[0][0] + out[1][0]) / 2
    X, Y = px(mx_, my)
    rows = range(int(Y - 0.008 * sc), int(Y + 0.008 * sc))
    xs = slice(int(X - 0.01 * sc), int(X + 0.01 * sc))
    best = min(rows, key=lambda yy: lum[yy, xs].mean())
    mouth = float(mt(X, best)[1])
    spec = {'eyes': [[round(out[0][0], 4), round(out[0][1], 4)], [round(out[1][0], 4), round(out[1][1], 4)]], 'mouth': round(mouth, 4)}
    if mid is not None: spec['mid'] = mid
    fp = os.path.join(HERE, 'rig', 'faces.json')
    faces = json.load(open(fp)) if os.path.exists(fp) else {}
    faces[cid] = spec
    json.dump(faces, open(fp, 'w'), indent=1, sort_keys=True)
    img = Image.fromarray(im[:fs.PX]).convert('RGB')
    d = ImageDraw.Draw(img)
    for (x, y) in out:
        Xp, Yp = px(x, y); d.ellipse([Xp - 4, Yp - 4, Xp + 4, Yp + 4], outline=(0, 255, 0), width=2)
    Xp, Yp = px(mx_, mouth); d.line([(Xp - 25, Yp), (Xp + 25, Yp)], fill=(0, 255, 0), width=2)
    img.save('/tmp/faces/%s_ok.png' % cid)
    print(cid, spec)


if __name__ == '__main__':
    main()
