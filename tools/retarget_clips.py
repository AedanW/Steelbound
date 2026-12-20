"""Copy the duel clips from one Mixamo-rigged GLB onto another Mixamo-rigged GLB.

Usage: python3 tools/retarget_clips.py SOURCE.glb TARGET.glb OUT.glb [--axe] [--armature-scale S]
       [--clips a,b] [--keep-target]

Each bone's animated world rotation is taken relative to the source rest pose and
applied on top of the target's rest pose, so rigs whose bones point differently at
rest still move the same way. Hips translation is scaled by the hips' rest height.
--axe copies the source's BattleAxe node (mesh, materials, texture) into the
target's right hand. --armature-scale sets the target Armature node's scale, so
the model can share the source's per-enemy scale.
--clips a,b copies only those source clips. --keep-target keeps the target's
own clips (a copied clip replaces the target's clip of the same name), so a new
clip can be added to a model that already has the duel clips.
"""
import json
import struct
import sys

import numpy as np
from scipy.spatial.transform import Rotation as R, Slerp


class Glb:
    def __init__(self, path):
        b = open(path, "rb").read()
        jl = struct.unpack("<I", b[12:16])[0]
        self.j = json.loads(b[20:20 + jl])
        bl = struct.unpack("<I", b[20 + jl:24 + jl])[0]
        self.bin = bytearray(b[28 + jl:28 + jl + bl])

    def acc(self, i):
        a = self.j["accessors"][i]
        bv = self.j["bufferViews"][a["bufferView"]]
        n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        dt = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
        o = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = bv.get("byteStride", 0)
        size = np.dtype(dt).itemsize * n
        if stride and stride != size:
            rows = [np.frombuffer(self.bin[o + k * stride:o + k * stride + size], dt) for k in range(a["count"])]
            return np.array(rows)
        arr = np.frombuffer(self.bin[o:o + a["count"] * size], dt)
        return arr.reshape(-1, n) if n > 1 else arr

    def add_view(self, data: bytes) -> int:
        while len(self.bin) % 4:
            self.bin.append(0)
        off = len(self.bin)
        self.bin += data
        self.j["bufferViews"].append({"buffer": 0, "byteOffset": off, "byteLength": len(data)})
        return len(self.j["bufferViews"]) - 1

    def add_acc(self, arr, typ, minmax=False) -> int:
        arr = np.ascontiguousarray(arr, np.float32)
        v = self.add_view(arr.tobytes())
        a = {"bufferView": v, "componentType": 5126, "count": int(arr.shape[0]), "type": typ}
        if minmax:
            flat = arr.reshape(arr.shape[0], -1)
            a["min"] = flat.min(0).tolist()
            a["max"] = flat.max(0).tolist()
        self.j["accessors"].append(a)
        return len(self.j["accessors"]) - 1

    def save(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.j["buffers"] = [{"byteLength": len(self.bin)}]
        js = json.dumps(self.j, separators=(",", ":")).encode()
        while len(js) % 4:
            js += b" "
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        out = struct.pack("<III", 0x46546C67, 2, total)
        out += struct.pack("<II", len(js), 0x4E4F534A) + js
        out += struct.pack("<II", len(self.bin), 0x004E4942) + bytes(self.bin)
        open(path, "wb").write(out)


def rig(g: Glb):
    """Joint name -> (node index, parent joint name or None, rest rotation, rest translation)."""
    N = g.j["nodes"]
    joints = g.j["skins"][0]["joints"]
    par = {}
    for i, n in enumerate(N):
        for c in n.get("children", []):
            par[c] = i
    jset = set(joints)
    out = {}
    for i in joints:
        p = par.get(i)
        pname = N[p]["name"] if p in jset else None
        out[N[i]["name"]] = (i, pname, R.from_quat(N[i].get("rotation", [0, 0, 0, 1])), np.array(N[i].get("translation", [0, 0, 0]), float))
    return out


def order(rg):
    done, seq = set(), []
    def visit(n):
        if n in done:
            return
        p = rg[n][1]
        if p:
            visit(p)
        done.add(n)
        seq.append(n)
    for n in rg:
        visit(n)
    return seq


def globals_of(rg, seq, local):
    g = {}
    for n in seq:
        p = rg[n][1]
        g[n] = g[p] * local[n] if p else local[n]
    return g


def main():
    src_p, dst_p, out_p = sys.argv[1:4]
    want_axe = "--axe" in sys.argv
    arm_scale = None
    if "--armature-scale" in sys.argv:
        arm_scale = float(sys.argv[sys.argv.index("--armature-scale") + 1])
    only = None
    if "--clips" in sys.argv:
        only = set(sys.argv[sys.argv.index("--clips") + 1].split(","))
    keep = "--keep-target" in sys.argv
    S, T = Glb(src_p), Glb(dst_p)
    rs, rt = rig(S), rig(T)
    seq_s, seq_t = order(rs), order(rt)
    gs_rest = globals_of(rs, seq_s, {n: rs[n][2] for n in rs})
    gt_rest = globals_of(rt, seq_t, {n: rt[n][2] for n in rt})
    hips = "mixamorig:Hips"
    h_ratio = rt[hips][3][1] / rs[hips][3][1]
    name_of = {rs[n][0]: n for n in rs}
    copied = [a for a in S.j["animations"] if only is None or a["name"] in only]
    names = {a["name"] for a in copied}
    T.j["animations"] = [a for a in T.j.get("animations", []) if keep and a["name"] not in names]
    for a in copied:
        rot_keys, hip_t = {}, None
        times = None
        for ch in a["channels"]:
            node = ch["target"]["node"]
            if node not in name_of:
                continue
            smp = a["samplers"][ch["sampler"]]
            t_in = S.acc(smp["input"]).astype(float)
            vals = S.acc(smp["output"]).astype(float)
            times = t_in if times is None or len(t_in) > len(times) else times
            if ch["target"]["path"] == "rotation":
                rot_keys[name_of[node]] = (t_in, vals)
            elif ch["target"]["path"] == "translation" and name_of[node] == hips:
                hip_t = (t_in, vals)
        if times is None:
            continue
        nt = len(times)
        # source local rotations per bone at every key time
        local_s = {}
        for n in rs:
            if n in rot_keys:
                t_in, q = rot_keys[n]
                if len(t_in) == 1:
                    local_s[n] = R.from_quat(np.repeat(q, nt, 0))
                else:
                    local_s[n] = Slerp(t_in, R.from_quat(q))(np.clip(times, t_in[0], t_in[-1]))
            else:
                local_s[n] = R.from_quat(np.repeat([rs[n][2].as_quat()], nt, 0))
        gs = globals_of(rs, seq_s, local_s)
        # target globals: same world delta from rest, on the target's rest
        gt = {}
        for n in seq_t:
            if n in gs:
                gt[n] = gs[n] * gs_rest[n].inv() * gt_rest[n]
            else:  # bone only the target has: rides its parent at rest
                p = rt[n][1]
                gt[n] = (gt[p] if p else R.identity(nt)) * rt[n][2]
        ch_out, smp_out = [], []
        t_acc = T.add_acc(times.reshape(-1, 1), "SCALAR", minmax=True)
        for n in seq_t:
            p = rt[n][1]
            loc = (gt[p].inv() * gt[n]) if p else gt[n]
            q = loc.as_quat()
            for k in range(1, nt):  # keep quaternions on one hemisphere for clean interpolation
                if np.dot(q[k], q[k - 1]) < 0:
                    q[k] = -q[k]
            smp_out.append({"input": t_acc, "output": T.add_acc(q, "VEC4"), "interpolation": "LINEAR"})
            ch_out.append({"sampler": len(smp_out) - 1, "target": {"node": rt[n][0], "path": "rotation"}})
        if hip_t is not None:
            t_in, v = hip_t
            if len(t_in) > 1:
                v = np.stack([np.interp(times, t_in, v[:, c]) for c in range(3)], 1)
            else:
                v = np.repeat(v, nt, 0)
            v = rt[hips][3] + (v - rs[hips][3]) * h_ratio
            smp_out.append({"input": t_acc, "output": T.add_acc(v, "VEC3"), "interpolation": "LINEAR"})
            ch_out.append({"sampler": len(smp_out) - 1, "target": {"node": rt[hips][0], "path": "translation"}})
        T.j["animations"].append({"name": a["name"], "channels": ch_out, "samplers": smp_out})

    if arm_scale:
        for n in T.j["nodes"]:
            if n.get("name") == "Armature":
                n["scale"] = [arm_scale] * 3

    if want_axe:
        copy_axe(S, T, rs, rt, gs_rest, gt_rest)
    T.save(out_p)
    print(out_p, "clips:", len(T.j["animations"]), "size KB:", len(T.bin) // 1024)


def copy_axe(S, T, rs, rt, gs_rest, gt_rest):
    N = S.j["nodes"]
    ai = next(i for i, n in enumerate(N) if n.get("name") == "BattleAxe")
    an = N[ai]
    hand = "mixamorig:RightHand"
    # keep the axe where it sits relative to the hand, across the two rest poses
    fix = gt_rest[hand].inv() * gs_rest[hand]
    r = fix * R.from_quat(an.get("rotation", [0, 0, 0, 1]))
    t = fix.apply(np.array(an.get("translation", [0, 0, 0]), float))
    # materials and textures, remapped
    img_map, tex_map, mat_map = {}, {}, {}
    T.j.setdefault("images", []); T.j.setdefault("textures", []); T.j.setdefault("materials", []); T.j.setdefault("samplers", [])
    def copy_image(ii):
        if ii not in img_map:
            im = dict(S.j["images"][ii])
            bv = S.j["bufferViews"][im["bufferView"]]
            data = bytes(S.bin[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv["byteLength"]])
            im["bufferView"] = T.add_view(data)
            T.j["images"].append(im)
            img_map[ii] = len(T.j["images"]) - 1
        return img_map[ii]
    def copy_tex(ti):
        if ti not in tex_map:
            tx = dict(S.j["textures"][ti])
            tx["source"] = copy_image(tx["source"])
            if "sampler" in tx:
                T.j["samplers"].append(S.j["samplers"][tx["sampler"]])
                tx["sampler"] = len(T.j["samplers"]) - 1
            T.j["textures"].append(tx)
            tex_map[ti] = len(T.j["textures"]) - 1
        return tex_map[ti]
    def copy_mat(mi):
        if mi not in mat_map:
            m = json.loads(json.dumps(S.j["materials"][mi]))
            pbr = m.get("pbrMetallicRoughness", {})
            if "baseColorTexture" in pbr:
                pbr["baseColorTexture"]["index"] = copy_tex(pbr["baseColorTexture"]["index"])
            T.j["materials"].append(m)
            mat_map[mi] = len(T.j["materials"]) - 1
        return mat_map[mi]
    def copy_acc(i):
        a = dict(S.j["accessors"][i])
        bv = S.j["bufferViews"][a["bufferView"]]
        o = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
        csize = {5126: 4, 5125: 4, 5123: 2, 5121: 1}[a["componentType"]]
        stride = bv.get("byteStride", 0) or n * csize
        chunks = [bytes(S.bin[o + k * stride:o + k * stride + n * csize]) for k in range(a["count"])]
        a["bufferView"] = T.add_view(b"".join(chunks))
        a.pop("byteOffset", None)
        T.j["accessors"].append(a)
        return len(T.j["accessors"]) - 1
    mesh = json.loads(json.dumps(S.j["meshes"][an["mesh"]]))
    for p in mesh["primitives"]:
        p["attributes"] = {k: copy_acc(v) for k, v in p["attributes"].items()}
        if "indices" in p:
            p["indices"] = copy_acc(p["indices"])
        if "material" in p:
            p["material"] = copy_mat(p["material"])
    T.j["meshes"].append(mesh)
    node = {"name": "BattleAxe", "mesh": len(T.j["meshes"]) - 1,
            "translation": t.tolist(), "rotation": r.as_quat().tolist(), "scale": an.get("scale", [1, 1, 1])}
    T.j["nodes"].append(node)
    hi = rt[hand][0]
    T.j["nodes"][hi].setdefault("children", []).append(len(T.j["nodes"]) - 1)


if __name__ == "__main__":
    main()
