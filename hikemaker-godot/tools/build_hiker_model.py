#!/usr/bin/env python3
"""Build the hiker avatar from MakeHuman / MPFB data (CC0). Needs only Python and ffmpeg.

The body shape, skeleton and skin weights come from the MPFB repository, the clothes, shoes, hair
and textures from the "MakeHuman system assets" pack. Of the 280 MB pack only the needed files are
read (HTTP range requests). All inputs together are checked against a pinned SHA-256.

Usage: build_hiker_model.py [--cache DIR]   (DIR keeps the downloads for offline rebuilds)
"""

import argparse
import gzip
import hashlib
import io
import json
import pathlib
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from fetch_character_models import UA, Writer, normalize, pack_glb, pack_weights

OUT_DIR = pathlib.Path(__file__).resolve().parent.parent / "assets" / "models" / "hiker"
MPFB = "https://raw.githubusercontent.com/makehumancommunity/mpfb2/33c2ef9af463d4e3c245026dfb5e27902584102c/src/mpfb/data/"
PACK = "https://files.makehumancommunity.org/asset_packs/makehuman_system_assets/makehuman_system_assets_cc0.zip"
INPUTS_SHA256 = "00202c98e00a737001fa03cae5798f495273bf51aef42590243674d1f6f9ab2e"

TARGETS = {  # shape -> amount
    "targets/macrodetails/caucasian-male-young.target.gz": 0.85,
    "targets/macrodetails/caucasian-male-old.target.gz": 0.15,
    "targets/macrodetails/universal-male-young-maxmuscle-averageweight.target.gz": 0.25,
    "targets/macrodetails/proportions/male-young-averagemuscle-averageweight-idealproportions.target.gz": 0.5,
}
BASE, RIG, WEIGHTS = "3dobjs/base.obj", "rigs/standard/rig.mixamo.json", "rigs/standard/weights.mixamo.json"
OUTFIT, SHOES = "clothes/male_casualsuit01/male_casualsuit01", "clothes/shoes02/shoes02"
HAIR, BROWS, EYES = "hair/short02/short02", "eyebrows/eyebrow001/eyebrow001", "eyes/low-poly/low-poly"
SKIN_TEX = "skins/young_caucasian_male/young_lightskinned_male_diffuse.png"
EYE_TEX = "eyes/materials/brown_eye.png"

TEXTURES = {  # output -> (input, size, ffmpeg options)
    "skin.jpg": (SKIN_TEX, 1024, ["-q:v", "3"]),
    "outfit.jpg": (OUTFIT + "_diffuse.png", 1024, ["-q:v", "3"]),  # only the trousers use it
    "outfit_normal.jpg": (OUTFIT + "_normal.png", 1024, ["-q:v", "2"]),
    "outfit_ao.jpg": (OUTFIT + "_ao.png", 512, ["-q:v", "3"]),
    "shoes.jpg": (SHOES + "_diffuse.png", 512, ["-q:v", "3"]),
    "hair.png": (HAIR + "_diffuse.png", 512, []),
    "hair_normal.jpg": (HAIR + "_normal.png", 512, ["-q:v", "3"]),
    "brows.png": (BROWS + ".png", 256, []),
    "eyes.jpg": (EYE_TEX, 256, ["-q:v", "3"]),
}
# name -> (texture, normal map, occlusion map, roughness, alpha test)
MATERIALS = {
    "Skin": ("skin.jpg", None, None, 0.62, False),
    "Eyes": ("eyes.jpg", None, None, 0.10, False),
    "Brows": ("brows.png", None, None, 0.80, True),
    "Hair": ("hair.png", "hair_normal.jpg", None, 0.75, True),
    "Top": (None, "outfit_normal.jpg", "outfit_ao.jpg", 0.86, False),
    "Pants": ("outfit.jpg", "outfit_normal.jpg", "outfit_ao.jpg", 0.88, False),
    "Shoes": ("shoes.jpg", None, None, 0.60, False),
}


class RangeFile(io.RawIOBase):
    """Read-only view of a remote file, so that zipfile downloads only the members it opens."""

    BLOCK = 1 << 18

    def __init__(self, url: str):
        self.url, self.pos, self.blocks = url, 0, {}
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD", headers={"User-Agent": UA}), timeout=30) as r:
            self.size = int(r.headers["Content-Length"])

    def seekable(self): return True
    def readable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = off + (0, self.pos, self.size)[whence]
        return self.pos

    def read(self, n=-1):
        end = self.size if n < 0 else min(self.size, self.pos + n)
        out = bytearray()
        while self.pos < end:
            k, at = divmod(self.pos, self.BLOCK)
            if k not in self.blocks:
                rng = f"bytes={k * self.BLOCK}-{min(self.size, (k + 1) * self.BLOCK) - 1}"
                with urllib.request.urlopen(urllib.request.Request(self.url, headers={"User-Agent": UA, "Range": rng}), timeout=60) as r:
                    if r.status != 206:
                        raise ValueError("The server does not support range requests")
                    self.blocks[k] = r.read()
            part = self.blocks[k][at : at + end - self.pos]
            out += part
            self.pos += len(part)
        return bytes(out)


def load_inputs(cache: pathlib.Path | None) -> dict[str, bytes]:
    pack_files = [p + ext for p in (OUTFIT, SHOES, HAIR, BROWS, EYES) for ext in (".mhclo", ".obj")] + [t[0] for t in TEXTURES.values()]
    data, pack = {}, None
    for name in [BASE, RIG, WEIGHTS, *TARGETS, *pack_files]:
        cached = cache / name.replace("/", "__") if cache else None
        if cached and cached.exists():
            data[name] = cached.read_bytes()
            continue
        if name in pack_files:
            pack = pack or zipfile.ZipFile(RangeFile(PACK))
            data[name] = pack.read(name)
        else:
            with urllib.request.urlopen(urllib.request.Request(MPFB + name, headers={"User-Agent": UA}), timeout=60) as r:
                data[name] = r.read()
        if cached:
            cache.mkdir(parents=True, exist_ok=True)
            cached.write_bytes(data[name])
    digest = hashlib.sha256(b"".join(hashlib.sha256(n.encode() + b"\0" + data[n]).digest() for n in sorted(data))).hexdigest()
    if digest != INPUTS_SHA256:
        raise ValueError(f"Inputs have SHA-256 {digest}, not the pinned one; check the sources and their licence")
    return data


def parse_obj(raw: bytes) -> dict:
    verts, uvs, groups, group = [], [], {}, ""
    for line in raw.decode("utf-8", "replace").splitlines():
        p = line.split()
        if not p:
            continue
        if p[0] == "v":
            verts.append(tuple(map(float, p[1:4])))
        elif p[0] == "vt":
            uvs.append((float(p[1]), 1.0 - float(p[2])))
        elif p[0] == "g":
            group = p[1] if len(p) > 1 else ""
        elif p[0] == "f":
            groups.setdefault(group, []).append([tuple(int(i) - 1 for i in c.split("/")[:2]) for c in p[1:]])
    return {"v": verts, "vt": uvs, "groups": groups, "faces": [f for g in groups.values() for f in g]}


def parse_mhclo(raw: bytes) -> dict:
    """Clothes are tied to the body: every vertex is a weighted sum of three body vertices plus an offset."""
    scales, verts, deleted, mode = {}, [], set(), ""
    for line in raw.decode("utf-8", "replace").splitlines():
        p = line.split()
        if not p or p[0].startswith("#"):
            continue
        if p[0] in ("x_scale", "y_scale", "z_scale"):
            scales["xyz".index(p[0][0])] = (int(p[1]), int(p[2]), float(p[3]))
        elif p[0] in ("verts", "delete_verts"):
            mode = p[0]
        elif not p[0].isdigit():
            continue  # other keywords, may also stand between "verts" and its data
        elif mode == "verts":
            if len(p) == 1:
                verts.append(((int(p[0]),) * 3, (1.0, 0.0, 0.0), (0.0, 0.0, 0.0)))
            else:
                verts.append((tuple(map(int, p[:3])), tuple(map(float, p[3:6])), tuple(map(float, p[6:9]))))
        elif mode == "delete_verts":
            k = 0
            while k < len(p):
                if k + 2 < len(p) and p[k + 1] == "-":
                    deleted.update(range(int(p[k]), int(p[k + 2]) + 1))
                    k += 3
                else:
                    deleted.add(int(p[k]))
                    k += 1
    return {"scales": scales, "verts": verts, "deleted": deleted}


def outfit_part(face_uvs: list[tuple]) -> str | None:
    """The outfit is one mesh; its texture layout tells trousers, shirt and its simple shoes apart."""
    u, v = (sum(c[k] for c in face_uvs) / len(face_uvs) for k in (0, 1))
    if 0.355 < u < 0.715:
        return "Pants"
    if (u < 0.31 and v < 0.31) or (u > 0.715 and v < 0.195):
        return None  # replaced by the hiking shoes
    return "Top"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cache", type=pathlib.Path, help="directory for the downloaded source files")
    ap.add_argument("--out", type=pathlib.Path, default=OUT_DIR, help="output directory")
    args = ap.parse_args()
    data = load_inputs(args.cache)

    # Body shape
    base = parse_obj(data[BASE])
    body = [list(v) for v in base["v"]]
    for name, amount in TARGETS.items():
        for line in gzip.decompress(data[name]).decode().splitlines():
            p = line.split()
            if p and not p[0].startswith("#"):
                for k in range(3):
                    body[int(p[0])][k] += amount * float(p[k + 1])

    # Skeleton: joint positions follow the shape; bones keep the world axes
    rig = json.loads(data[RIG])["bones"]

    def joint(spec: dict) -> tuple:
        if spec["strategy"] == "CUBE":
            ids = {i for f in base["groups"][spec["cube_name"]] for i, _ in f}
        elif spec["strategy"] == "MEAN":
            ids = spec["vertex_indices"]
        else:
            ids = [spec["vertex_index"]]
        return tuple(sum(body[i][k] for i in ids) / len(ids) for k in range(3))

    order: list[str] = []
    while len(order) < len(rig):
        order += [b for b in rig if b not in order and (not rig[b]["parent"] or rig[b]["parent"] in order)]
    heads = {b: joint(rig[b]["head"]) for b in order}
    body_weights: list[dict[int, float]] = [{} for _ in body]
    for bone, rows in json.loads(data[WEIGHTS])["weights"].items():
        for i, x in rows:
            body_weights[i][order.index(bone)] = body_weights[i].get(order.index(bone), 0.0) + x

    # Parts: (material, positions, weights, faces, uvs)
    parts, hidden = [], set()
    for name in (OUTFIT, SHOES, HAIR, BROWS, EYES):
        obj, clo = parse_obj(data[name + ".obj"]), parse_mhclo(data[name + ".mhclo"])
        hidden |= clo["deleted"]
        scale = [abs(body[clo["scales"][k][0]][k] - body[clo["scales"][k][1]][k]) / clo["scales"][k][2] if k in clo["scales"] else 1.0 for k in range(3)]
        pos, wts = [], []
        for ids, w, off in clo["verts"]:
            pos.append(tuple(sum(w[n] * body[ids[n]][k] for n in range(3)) + off[k] * scale[k] for k in range(3)))
            mix: dict[int, float] = {}
            for n in range(3):
                for b, x in body_weights[ids[n]].items():
                    mix[b] = mix.get(b, 0.0) + max(0.0, w[n]) * x
            wts.append(mix)
        faces: dict[str, list] = {}
        for f in obj["faces"]:
            mat = {SHOES: "Shoes", HAIR: "Hair", BROWS: "Brows", EYES: "Eyes"}.get(name) or outfit_part([obj["vt"][t] for _, t in f])
            if mat:
                faces.setdefault(mat, []).append(f)
        parts += [(mat, pos, wts, fs, obj["vt"]) for mat, fs in faces.items()]
    skin_faces = [f for f in base["groups"]["body"] if not all(i in hidden for i, _ in f)]
    parts.append(("Skin", body, body_weights, skin_faces, base["vt"]))

    # The socks reach up into the trousers and would show through them
    hem = min(pos[i][1] for mat, pos, _, faces, _ in parts if mat == "Pants" for f in faces for i, _ in f)
    parts = [(mat, pos, wts, [f for f in faces if mat != "Shoes" or min(pos[i][1] for i, _ in f) < hem + 0.25], uvs) for mat, pos, wts, faces, uvs in parts]
    ground = min(pos[i][1] for _, pos, _, faces, _ in parts for f in faces for i, _ in f)

    def meters(p) -> tuple:
        return (p[0] * 0.1, (p[1] - ground) * 0.1, p[2] * 0.1)

    w = Writer()
    prims, tris = [], 0
    for mat, pos, wts, faces, uvs in sorted(parts, key=lambda p: list(MATERIALS).index(p[0])):
        normals: dict[int, list] = {}
        for f in faces:
            a, b, c = pos[f[0][0]], pos[f[1][0]], pos[f[2][0]]
            d = pos[f[3][0]] if len(f) > 3 else a
            u, v = [c[k] - a[k] for k in range(3)], [d[k] - b[k] for k in range(3)]
            if len(f) == 3:
                u, v = [b[k] - a[k] for k in range(3)], [c[k] - a[k] for k in range(3)]
            n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
            for i, _ in f:
                acc = normals.setdefault(i, [0.0, 0.0, 0.0])
                for k in range(3):
                    acc[k] += n[k]
        corners: dict[tuple, int] = {}
        idx = []
        for f in faces:
            ring = [corners.setdefault(c, len(corners)) for c in f]
            for k in range(1, len(ring) - 1):
                idx += [(ring[0],), (ring[k],), (ring[k + 1],)]
        top = [(sorted(wts[i].items(), key=lambda e: -e[1])[:4] + [(0, 0.0)] * 4)[:4] for i, _ in corners]
        prims.append({
            "attributes": {
                "POSITION": w.add([meters(pos[i]) for i, _ in corners], 5126, "VEC3", 34962, bounds=True),
                "NORMAL": w.add([normalize(normals[i]) for i, _ in corners], 5126, "VEC3", 34962),
                "TEXCOORD_0": w.add([uvs[t] for _, t in corners], 5126, "VEC2", 34962),
                "JOINTS_0": w.add([tuple(b for b, _ in t) for t in top], 5121, "VEC4", 34962),
                "WEIGHTS_0": w.add([pack_weights(tuple(x for _, x in t)) for t in top], 5123, "VEC4", 34962, normalized=True),
            },
            "indices": w.add(idx, 5123, "SCALAR", 34963),
            "material": list(MATERIALS).index(mat),
        })
        tris += len(idx) // 3
        print(f"  {mat}: {len(idx) // 3} tris, {len(corners)} vertices")

    # Textures
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, (src, size, opts) in TEXTURES.items():
            png = pathlib.Path(tmp) / "in.png"
            png.write_bytes(data[src])
            fmt = [] if name.endswith(".png") else ["-pix_fmt", "yuvj444p"]
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(png), "-vf", f"scale={size}:{size}:flags=area", *fmt, *opts, "-bitexact", str(args.out / f"hiker_{name}")], check=True)
    images = list(TEXTURES)

    def tex(name: str) -> dict:
        return {"index": images.index(name)}

    materials = []
    for name, (color, normal, ao, rough, cut) in MATERIALS.items():
        m = {"name": name, "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": rough}}
        if color:
            m["pbrMetallicRoughness"]["baseColorTexture"] = tex(color)
        if normal:
            m["normalTexture"] = tex(normal)
        if ao:
            m["occlusionTexture"] = tex(ao)
        if cut:
            m.update({"alphaMode": "MASK", "alphaCutoff": 0.4, "doubleSided": True})
        materials.append(m)

    # Bones are nodes 0..n-1 with translations only; the mesh follows them
    nodes = []
    for b in order:
        parent = rig[b]["parent"]
        at, origin = meters(heads[b]), meters(heads[parent]) if parent else (0.0, 0.0, 0.0)
        nodes.append({"name": b.split(":")[-1], "translation": [at[k] - origin[k] for k in range(3)]})
        if parent:
            nodes[order.index(parent)].setdefault("children", []).append(len(nodes) - 1)
    inverse_binds = [(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, *(-c for c in meters(heads[b])), 1) for b in order]
    skin = {"joints": list(range(len(order))), "inverseBindMatrices": w.add(inverse_binds, 5126, "MAT4")}
    nodes.append({"name": "Hiker_Mesh", "mesh": 0, "skin": 0})
    gltf = {
        "asset": {"version": "2.0", "generator": "build_hiker_model.py", "copyright": "MakeHuman community, CC0 1.0"},
        "scene": 0, "scenes": [{"nodes": [0, len(nodes) - 1]}], "nodes": nodes, "skins": [skin],
        "meshes": [{"name": "hiker", "primitives": prims}], "materials": materials,
        "textures": [{"source": k} for k in range(len(images))], "images": [{"uri": f"hiker_{n}"} for n in images],
        "buffers": [{"byteLength": len(w.blob)}], "bufferViews": w.views, "accessors": w.accessors,
    }
    (args.out / "hiker.glb").write_bytes(pack_glb(gltf, w.blob))
    (args.out / "ATTRIBUTION.md").write_text(f"""# Hiker Attribution

`hiker.glb` and its textures are built by `tools/build_hiker_model.py` ({tris:,} triangles) from data of the
[MakeHuman community](https://static.makehumancommunity.org), licensed **CC0 1.0** (public domain):

- body shape, skeleton and skin weights: [MPFB](https://github.com/makehumancommunity/mpfb2) (`LICENSE.ASSETS.md`)
- clothes, shoes, hair, eyes, eyebrows and skin: [MakeHuman system assets](https://static.makehumancommunity.org/assets/assetpacks/makehuman_system_assets.html)
""", encoding="utf-8")
    size = sum(p.stat().st_size for p in args.out.iterdir() if p.suffix in (".glb", ".jpg", ".png"))
    print(f"[OK] hiker: {tris} tris, {len(order)} bones, {size // 1024} KB with textures")
    return 0


if __name__ == "__main__":
    sys.exit(main())
