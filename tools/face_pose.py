#!/usr/bin/env python3
"""Render a character's face (tools/face_shot.py) with its face bones moved, to judge tools/add_face.py.

  python3 tools/face_pose.py OUT.png MODEL.glb [blink=1] [jaw=deg] [look=dx,dy mm] [brow=mm]
"""
import sys
import numpy as np
from PIL import Image
import face_shot as fs
import pose_sheet as ps

def main():
    out, path = sys.argv[1], sys.argv[2]
    kw = dict(a.split('=') for a in sys.argv[3:])
    orig = ps.load
    def patched(p):
        j, blob = orig(p)
        for n in j['nodes']:
            nm = n.get('name', '')
            if nm.startswith('NF_Lid') and 'blink' in kw:
                n['scale'] = [1, max(0.05, 1 - float(kw['blink'])), 1]
            if nm.startswith('NF_Eye') and 'look' in kw:
                dx, dy = [float(v) / 1000 for v in kw['look'].split(',')]
                t = n['translation']; n['translation'] = [t[0] + dx, t[1] + dy, t[2]]
            if nm.startswith('NF_Brow') and 'brow' in kw:
                t = n['translation']; n['translation'] = [t[0], t[1] + float(kw['brow']) / 1000, t[2]]
            if nm == 'NF_Jaw' and 'jaw' in kw:
                a = np.radians(float(kw['jaw'])) / 2
                q = n['rotation']  # world-aligned bone: turn about x after its own rest rotation
                x, y, z, w = q
                bx, bw = np.sin(a), np.cos(a)
                n['rotation'] = [w * bx + x * bw, y * bw + z * bx, z * bw - y * bx, w * bw - x * bx]
        return j, blob
    ps.load = patched
    im, _ = fs.render(path)
    Image.fromarray(im[:fs.PX]).save(out)

if __name__ == '__main__':
    main()
