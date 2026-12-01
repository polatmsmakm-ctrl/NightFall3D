#!/usr/bin/env python3
"""Face bones for a rigged character (the owner: "faces, blinks and eye movements — create new bones").

Our characters are Meshy sculpts: one surface, the eyes painted on it, no eyeballs, no eyelids, no
inner mouth. So the face is moved the way a painted face can be:
  NF_LidL / NF_LidR   at the lower-lid line of each eye; the whole eye opening hangs on it, so
                      scaling it down in height closes the painted eye onto the lash line (a blink)
  NF_EyeL / NF_EyeR   children of the lids, at the eyeball's centre behind the surface; the iris
                      disc hangs on it, so turning it slides the iris about inside the eye (looking)
  NF_BrowL / NF_BrowR the band over each eye: raised (fear), lowered and drawn in (pain)
  NF_Jaw              at the jaw hinge; everything under the lips: opening it parts the lips
All are children of mixamorig:Head; the Head's own weight on those vertices is handed over, so at
rest the face is exactly as before. Nothing else changes: every triangle, UV, normal, material and
texture stays as it was (the same rule as tools/add_fingers.py). The points come from
tools/rig/faces.json (read off tools/face_grid.py renders: render-world metres, y up, +z forward).
`asset.extras.face` marks a done file and the tool skips it.

  python3 tools/add_face.py survivor10 [more ids]      (each base file and its _hi copy)
"""
import json, os, sys
import numpy as np
from add_fingers import load, save, acc_view, add_accessor, globals_of, trs, smoothstep

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def ss(a, b, x):
    return smoothstep(a, b, x)


def run(path, spec):
    j, blob = load(path)
    ex = j.setdefault('asset', {}).setdefault('extras', {})
    if ex.get('face'):
        print(path, 'already has face bones'); return
    skin = j['skins'][0]
    joints = list(skin['joints'])
    ibm, _, _ = acc_view(j, blob, skin['inverseBindMatrices'])
    IBM = [ibm[i].reshape(4, 4).T.astype(float) for i in range(len(joints))]
    G, parent = globals_of(j)
    names = [j['nodes'][n].get('name', '') for n in joints]
    hk = names.index('mixamorig:Head') if 'mixamorig:Head' in names else names.index('mixamorig_Head')
    head_node = joints[hk]
    bind_to_world = G[head_node] @ IBM[hk]
    world_to_bind = np.linalg.inv(bind_to_world)
    prims = []
    for mesh in j['meshes']:
        for pr in mesh['primitives']:
            at = pr['attributes']
            if 'JOINTS_0' not in at: continue
            P, _, _ = acc_view(j, blob, at['POSITION'])
            JJ, _, _ = acc_view(j, blob, at['JOINTS_0'])
            WW, _, _ = acc_view(j, blob, at['WEIGHTS_0'])
            Pw = (np.hstack([P.astype(float), np.ones((len(P), 1))]) @ bind_to_world.T)[:, :3]
            prims.append((Pw, JJ, WW))
    allP = np.concatenate([p[0] for p in prims])

    def surf_z(x, y):
        # the skin's depth at (x, y): the front 4 cm of what lies there (not the back of the head),
        # then the median (a strand of hair or a lens frame in front of it is a few points)
        m = (np.abs(allP[:, 0] - x) < 0.016) & (np.abs(allP[:, 1] - y) < 0.009)
        if not m.any(): raise SystemExit('%s: no surface at %.3f, %.3f' % (path, x, y))
        zs = allP[m, 2]
        return float(np.median(zs[zs > zs.max() - 0.04]))

    (lx, ly), (rx_, ry_) = spec['eyes']  # image-left eye first (the character's right eye)
    ipd = abs(rx_ - lx)
    ew = spec.get('eye_w', ipd * 0.24)        # half the width of the eye opening
    eh = spec.get('eye_h', ew * 0.55)         # half its height
    mouth = spec['mouth']                      # the line between the lips
    fx = spec.get('mid', (lx + rx_) / 2)
    eyes = []
    for side, (x, y) in (('R', (lx, ly)), ('L', (rx_, ry_))):
        z = surf_z(x, y)
        eyes.append({'side': side, 'x': x, 'y': y, 'z': z})
    zm = surf_z(fx, mouth)
    # bone positions (world)
    bones = []  # (name, parent name, world position)
    for e in eyes:
        bones.append(('NF_Lid' + e['side'], 'head', np.array([e['x'], e['y'] - eh * 0.55, e['z'] - 0.004])))
        bones.append(('NF_Eye' + e['side'], 'NF_Lid' + e['side'], np.array([e['x'], e['y'], e['z'] - 0.012])))
        bones.append(('NF_Brow' + e['side'], 'head', np.array([e['x'], e['y'] + eh * 2.0, e['z'] - 0.006])))
    bones.append(('NF_Jaw', 'head', np.array([fx, mouth + 0.028, zm - 0.075])))
    # add the nodes: no rotation, translation in the parent's space
    made = {}
    for nm, par, pos in bones:
        par_node = head_node if par == 'head' else made[par]
        par_G = G[par_node]
        t = (np.linalg.inv(par_G) @ np.append(pos, 1.0))[:3]
        # keep the bone's axes the world's: undo the parent's rotation
        rot = np.linalg.inv(par_G[:3, :3] / np.linalg.norm(par_G[:3, :3], axis=0))
        from_m = rot
        # quaternion from the rotation matrix
        m = from_m
        tr = m[0, 0] + m[1, 1] + m[2, 2]
        if tr > 0:
            s = np.sqrt(tr + 1.0) * 2; qw = 0.25 * s; qx = (m[2, 1] - m[1, 2]) / s; qy = (m[0, 2] - m[2, 0]) / s; qz = (m[1, 0] - m[0, 1]) / s
        elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
            s = np.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2; qw = (m[2, 1] - m[1, 2]) / s; qx = 0.25 * s; qy = (m[0, 1] + m[1, 0]) / s; qz = (m[0, 2] + m[2, 0]) / s
        elif m[1, 1] > m[2, 2]:
            s = np.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2; qw = (m[0, 2] - m[2, 0]) / s; qx = (m[0, 1] + m[1, 0]) / s; qy = 0.25 * s; qz = (m[1, 2] + m[2, 1]) / s
        else:
            s = np.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2; qw = (m[1, 0] - m[0, 1]) / s; qx = (m[0, 2] + m[2, 0]) / s; qy = (m[1, 2] + m[2, 1]) / s; qz = 0.25 * s
        node = {'name': nm, 'rotation': [float(qx), float(qy), float(qz), float(qw)], 'translation': [float(v) for v in t]}
        j['nodes'].append(node)
        ni = len(j['nodes']) - 1
        j['nodes'][par_node].setdefault('children', []).append(ni)
        Gn = par_G @ trs(node)
        G[ni] = Gn
        made[nm] = ni
        joints.append(ni)
        IBM.append(np.linalg.inv(world_to_bind @ Gn) if False else np.linalg.inv(np.linalg.inv(bind_to_world) @ Gn))
    skin['joints'] = joints
    jk = {nm: joints.index(ni) for nm, ni in made.items()}
    if len(joints) > 255: print('warning: more than 255 joints')
    # weights: hand the Head's share over to the face bones
    counts = {}
    for Pw, JJ, WW in prims:
        scale = 255.0 if WW.dtype == np.uint8 else (65535.0 if WW.dtype == np.uint16 else 1.0)
        W = WW.astype(float) / scale
        hw = np.where(JJ == hk, W, 0.0).sum(axis=1)
        cand = np.nonzero(hw > 1e-4)[0]
        x, y, z = Pw[cand, 0], Pw[cand, 1], Pw[cand, 2]
        shares = {}
        for e in eyes:
            front = ss(e['z'] - 0.016, e['z'] - 0.008, z) * ss(e['z'] + 0.009, e['z'] + 0.005, z)
            r = np.sqrt(((x - e['x']) / ew) ** 2 + ((y - e['y']) / eh) ** 2)
            lid = ss(1.45, 1.0, r) * front                       # the eye opening, fading at its rim
            core = ss(0.62, 0.42, np.sqrt(((x - e['x']) / (eh * 0.95)) ** 2 + ((y - e['y']) / (eh * 0.95)) ** 2)) * front
            core = np.minimum(core, lid)
            shares['NF_Eye' + e['side']] = core
            shares['NF_Lid' + e['side']] = lid - core
            bx = np.abs(x - e['x']) / (ew * 1.25)
            by = (y - (e['y'] + eh * 2.0)) / (eh * 1.1)
            brow = ss(1.0, 0.6, bx) * ss(1.0, 0.45, np.abs(by)) * ss(e['z'] - 0.03, e['z'] - 0.012, z) * ss(e['z'] + 0.02, e['z'] + 0.012, z)
            shares['NF_Brow' + e['side']] = brow * (1.0 - lid)
        jaw_y = ss(mouth + 0.0015, mouth - 0.006, y)              # the lower lip and everything under it
        jaw_x = ss(0.075, 0.045, np.abs(x - fx))
        jaw_z = ss(zm - 0.11, zm - 0.06, z) * ss(zm + 0.025, zm + 0.012, z)                     # the front of the face, not the back of the head
        jaw_low = ss(mouth - 0.11, mouth - 0.075, y)              # down to under the chin (the neck below)
        shares['NF_Jaw'] = jaw_y * jaw_x * jaw_z * jaw_low
        tot = np.zeros(len(cand))
        for k in shares: tot += shares[k]
        over = np.maximum(tot, 1.0)
        for ci, vi in enumerate(cand):
            if tot[ci] <= 1e-3: continue
            infl = {}
            for slot in range(4):
                if W[vi, slot] > 0: infl[int(JJ[vi, slot])] = infl.get(int(JJ[vi, slot]), 0) + W[vi, slot]
            moved = 0.0
            for nm, sh in shares.items():
                v = hw[vi] * sh[ci] / over[ci]
                if v <= 1e-5: continue
                infl[jk[nm]] = infl.get(jk[nm], 0) + v
                moved += v
                counts[nm] = counts.get(nm, 0) + 1
            infl[hk] = infl.get(hk, 0) - moved
            top = sorted([(w, a) for a, w in infl.items() if w > 1e-5], reverse=True)[:4]
            t = sum(w for w, _ in top) or 1.0
            for slot in range(4):
                if slot < len(top): JJ[vi, slot] = top[slot][1]; W[vi, slot] = top[slot][0] / t
                else: JJ[vi, slot] = 0; W[vi, slot] = 0.0
        if scale == 1.0: WW[:] = W.astype(WW.dtype)
        else:
            q = np.round(W * scale)
            q[:, 0] += scale - q.sum(axis=1)
            WW[:] = np.clip(q, 0, scale).astype(WW.dtype)
    del prims, ibm, P, JJ, WW, at
    skin['inverseBindMatrices'] = add_accessor(j, blob, np.array([m.T.reshape(16) for m in IBM]), 5126, 'MAT4')
    ex['face'] = 'tools/add_face.py %s' % json.dumps(spec)
    save(path, j, blob)
    print('%s: face bones, vertices %s' % (path, counts))


def main():
    faces = json.load(open(os.path.join(HERE, 'rig', 'faces.json')))
    args = sys.argv[1:]
    where = os.path.join(ROOT, 'assets', 'chars')
    if args and args[0] == '--dir': where = args[1]; args = args[2:]
    for cid in args:
        spec = faces[cid]
        for f in (cid, cid + '_hi'):
            p = os.path.join(where, f + '.glb')
            if os.path.exists(p): run(p, spec)


if __name__ == '__main__':
    main()
