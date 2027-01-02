#!/usr/bin/env python3
"""Fetch the visitors (Quaternius, CC0) and the eagle (CC BY 3.0) and convert them for the game.

Needs only the standard library. Each source file is checked against a pinned SHA-256.
The visitors are rewritten as one skinned mesh:
  - surfaces are merged by role (Skin, Hair, Top, Pants, Gear) so the game can recolour clothes
    with one material each; the original shades are kept in the vertex colours,
  - flat facets get smooth normals (edges sharper than CREASE_DEG stay hard),
  - only the animations the game plays are kept, unused UVs are dropped.

The eagle only gets the colours of a golden eagle.

Usage: fetch_character_models.py [--cache DIR]   (DIR keeps the downloads for offline rebuilds)
"""

import argparse
import hashlib
import json
import math
import pathlib
import struct
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "assets" / "models" / "characters"
UA = "asset-fetcher/1.0"
CREASE_DEG = 62.0
ROLES = ["Skin", "Hair", "Top", "Pants", "Gear"]

POLY = "https://static.poly.pizza/"

# (mesh name part, material) -> (role, shade); everything else keeps its own colour as Gear
COMMON = {
    ("", "Skin"): ("Skin", 1.0),
    ("", "Skin_Darker"): ("Skin", 0.8),
    ("", "Hair"): ("Hair", 1.0),
    ("", "Hair_Brown"): ("Hair", 1.0),
    ("", "Eyebrows"): ("Hair", 0.7),
    ("", "Moustache"): ("Hair", 1.0),
}
ADVENTURER_M = {
    ("_Body", "Green"): ("Top", 1.0),
    ("_Body", "LightGreen"): ("Top", 0.72),
    ("_Legs", "Brown"): ("Pants", 1.0),
    ("_Legs", "Brown2"): ("Pants", 0.72),
}
MODELS = [
    {
        "name": "visitor_hiker_m", "url": POLY + "bbe369ee-a686-42c7-adad-14356f5f2f15.glb",
        "sha256": "4a8639cd8eee9d8a150464edc25eb0536ced464790704a64e40c8620d99f66db", "page": "https://poly.pizza/m/5EGWBMpuXq",
        "title": "Adventurer", "anims": ["Walk"], "roles": ADVENTURER_M,
    },
    {
        "name": "visitor_hiker_f", "url": POLY + "69689495-028d-4b81-8678-792338a5693e.glb",
        "sha256": "38e4e6429d8af5849bb23e9585266f8c17dfe3e987bda89dec58f606aaedcf31", "page": "https://poly.pizza/m/ZwF0K7WBmu",
        "title": "Adventurer", "anims": ["Walk"], "roles": {
            ("_Body", "LightGreen"): ("Top", 1.0),
            ("_Body", "Green"): ("Top", 0.72),
            ("_Legs", "LightGreen"): ("Pants", 1.0),
        },
    },
    {
        "name": "visitor_climber", "url": POLY + "3a5f3056-ffe6-42eb-bd52-122afcbd22b2.glb",
        "sha256": "9c28614f465b7dc105f908c20c22fc045f4b07caf8c5ef0e9f8049eceb6dd38d", "page": "https://poly.pizza/m/Yg2bQZO6Hj",
        "title": "Worker", "anims": ["Walk"], "roles": {
            ("_Body", "Worker_Vest"): ("Top", 1.0),
            ("_Body", "Worker_Yellow"): ("Top", 0.6),
            ("_Legs", "Brown"): ("Pants", 1.0),
            ("_Legs", "Brown2"): ("Pants", 0.72),
        },
    },
    {
        "name": "visitor_casual", "url": POLY + "90a9e2d4-053f-42f1-99a2-8f5e1180ea7f.glb",
        "sha256": "fea7e71271203e7073f1a073fa1208de7402df276f87f80e149bf7589b5d46b4", "page": "https://poly.pizza/m/kZ3DmIoGip",
        "title": "Casual Character", "anims": ["Walk", "Run"], "roles": {
            ("_Body", "LightBrown"): ("Top", 1.0),
            ("_Legs", "LightBlue"): ("Pants", 1.0),
        },
    },
]

EAGLE = {
    "name": "eagle", "url": POLY + "3b941b1e-c187-44ee-9c32-7b76bb23ebf3.glb",
    "sha256": "41fcab7d6c6de594bb8a4299e480305af44916e84d0dd52296036d1b4d53b859",
}
EAGLE_COLORS = {  # bald eagle -> golden eagle (linear RGB)
    (0.030, 0.012, 0.010): (0.042, 0.023, 0.012),  # body
    (0.554, 0.554, 0.554): (0.170, 0.085, 0.025),  # head and tail
}

COMP = {5120: ("b", 1, 127.0), 5121: ("B", 1, 255.0), 5122: ("h", 2, 32767.0), 5123: ("H", 2, 65535.0), 5125: ("I", 4, 1.0), 5126: ("f", 4, 1.0)}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def fetch(model: dict, cache: pathlib.Path | None) -> bytes:
    cached = cache / f"{model['name']}.src.glb" if cache else None
    if cached and cached.exists():
        data = cached.read_bytes()
    else:
        if not model["url"].startswith("https://"):
            raise ValueError(f"Refusing non-HTTPS URL: {model['url']}")
        req = urllib.request.Request(model["url"], headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=90) as resp:
            data = resp.read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != model["sha256"]:
        raise ValueError(f"{model['name']}: SHA-256 {digest} does not match the pinned value; check the source and its licence")
    if cached and not cached.exists():
        cache.mkdir(parents=True, exist_ok=True)
        cached.write_bytes(data)
    return data


def parse_glb(raw: bytes) -> tuple[dict, bytes]:
    if raw[:4] != b"glTF":
        raise ValueError("Not a GLB file")
    off, gltf, blob = 12, None, b""
    while off + 8 <= len(raw):
        length, kind = struct.unpack_from("<II", raw, off)
        chunk = raw[off + 8 : off + 8 + length]
        off += 8 + length
        if kind == 0x4E4F534A:
            gltf = json.loads(chunk)
        elif kind == 0x004E4942:
            blob = chunk
    if gltf is None:
        raise ValueError("GLB has no JSON chunk")
    return gltf, blob


def read_accessor(gltf: dict, blob: bytes, index: int) -> list[tuple]:
    acc = gltf["accessors"][index]
    view = gltf["bufferViews"][acc["bufferView"]]
    fmt, size, norm = COMP[acc["componentType"]]
    width = WIDTH[acc["type"]]
    stride = view.get("byteStride", size * width)
    base = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    rows = [struct.unpack_from(f"<{width}{fmt}", blob, base + i * stride) for i in range(acc["count"])]
    if acc.get("normalized"):
        rows = [tuple(max(-1.0, v / norm) for v in r) for r in rows]
    return rows


# --- 4x4 matrices, column-major like glTF ---
def mat_mul(a, b):
    return [sum(a[k * 4 + r] * b[c * 4 + k] for k in range(4)) for c in range(4) for r in range(4)]


def mat_inv(m):
    a = [[m[c * 4 + r] for c in range(4)] + [1.0 if r == c else 0.0 for c in range(4)] for r in range(4)]
    for i in range(4):
        p = max(range(i, 4), key=lambda r: abs(a[r][i]))
        a[i], a[p] = a[p], a[i]
        d = a[i][i]
        a[i] = [v / d for v in a[i]]
        for r in range(4):
            if r != i:
                f = a[r][i]
                a[r] = [x - f * y for x, y in zip(a[r], a[i])]
    return [a[r][4 + c] for c in range(4) for r in range(4)]


def xf_point(m, p):
    return tuple(m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r] for r in range(3))


def normalize(v):
    n = math.sqrt(v[0] ** 2 + v[1] ** 2 + v[2] ** 2)
    return (v[0] / n, v[1] / n, v[2] / n) if n > 0 else (0.0, 1.0, 0.0)


def smooth_normals(points: list[tuple], tris: list[tuple]) -> list[tuple]:
    """Normal of every triangle corner: mean of the touching faces that meet below the crease angle."""
    span = max(max(p[a] for p in points) - min(p[a] for p in points) for a in range(3))
    key = [tuple(round(c / span * 20000) for c in p) for p in points]
    faces, touching = [], {}
    for t in tris:
        a, b, c = (points[i] for i in t)
        u, v = [b[k] - a[k] for k in range(3)], [c[k] - a[k] for k in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        for i in {key[i] for i in t}:
            touching.setdefault(i, []).append(len(faces))
        faces.append((n, normalize(n)))
    limit = math.cos(math.radians(CREASE_DEG))
    out = []
    for fi, t in enumerate(tris):
        unit = faces[fi][1]
        for i in t:
            acc = [0.0, 0.0, 0.0]
            for other in touching[key[i]]:
                area, other_unit = faces[other]
                if sum(x * y for x, y in zip(unit, other_unit)) >= limit:
                    acc = [x + y for x, y in zip(acc, area)]
            out.append(normalize(acc) if any(acc) else unit)
    return out


class Writer:
    def __init__(self):
        self.blob, self.views, self.accessors = bytearray(), [], []

    def add(self, rows, comp: int, kind: str, target: int | None = None, bounds: bool = False, normalized: bool = False) -> int:
        fmt, _, _ = COMP[comp]
        self.blob.extend(b"\0" * (-len(self.blob) % 4))
        start = len(self.blob)
        pack = struct.Struct(f"<{WIDTH[kind]}{fmt}")
        for r in rows:
            self.blob.extend(pack.pack(*r))
        view = {"buffer": 0, "byteOffset": start, "byteLength": len(self.blob) - start}
        if target:
            view["target"] = target
        self.views.append(view)
        acc = {"bufferView": len(self.views) - 1, "componentType": comp, "count": len(rows), "type": kind}
        if normalized:
            acc["normalized"] = True
        if bounds:
            f32 = [struct.unpack(f"<{WIDTH[kind]}f", struct.pack(f"<{WIDTH[kind]}f", *r)) for r in rows]
            acc["min"] = [min(r[k] for r in f32) for k in range(WIDTH[kind])]
            acc["max"] = [max(r[k] for r in f32) for k in range(WIDTH[kind])]
        self.accessors.append(acc)
        return len(self.accessors) - 1


def pack_glb(gltf: dict, blob: bytes) -> bytes:
    js = json.dumps(gltf, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    data = bytes(blob) + b"\0" * (-len(blob) % 4)
    return struct.pack("<4sII", b"glTF", 2, 28 + len(js) + len(data)) + struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(data), 0x004E4942) + data


def pack_weights(w: tuple) -> tuple:
    total = sum(w) or 1.0
    q = [round(v / total * 65535) for v in w]
    q[q.index(max(q))] += 65535 - sum(q)
    return tuple(q)


def convert(raw: bytes, model: dict) -> tuple[bytes, dict]:
    gltf, blob = parse_glb(raw)
    nodes = gltf["nodes"]
    mesh_nodes = [i for i, n in enumerate(nodes) if "mesh" in n]
    skins = gltf["skins"]
    ref_skin = skins[nodes[mesh_nodes[0]]["skin"]]
    ref_ibm = read_accessor(gltf, blob, ref_skin["inverseBindMatrices"])
    roles = {**COMMON, **model["roles"]}
    prims = {r: {"verts": {}, "idx": []} for r in ROLES}

    for ni in mesh_nodes:
        mesh, skin = gltf["meshes"][nodes[ni]["mesh"]], skins[nodes[ni]["skin"]]
        if skin["joints"] != ref_skin["joints"]:
            raise ValueError(f"{model['name']}: meshes use different joints")
        # the parts have different bind spaces: move them to the one of the first mesh
        ibm = read_accessor(gltf, blob, skin["inverseBindMatrices"])
        bake = mat_mul(mat_inv(ref_ibm[0]), ibm[0])
        points, corners, tris = [], [], []
        for prim in mesh["primitives"]:
            mat = gltf["materials"][prim["material"]]
            role, shade = next((v for (part, name), v in roles.items() if part in mesh["name"] and name == mat["name"]), ("Gear", None))
            color = tuple(mat["pbrMetallicRoughness"]["baseColorFactor"][:3]) if shade is None else (shade,) * 3
            attrs, base = prim["attributes"], len(points)
            points += [xf_point(bake, p) for p in read_accessor(gltf, blob, attrs["POSITION"])]
            corners += [(role, color, j, pack_weights(w)) for j, w in zip(read_accessor(gltf, blob, attrs["JOINTS_0"]), read_accessor(gltf, blob, attrs["WEIGHTS_0"]))]
            idx = [r[0] + base for r in read_accessor(gltf, blob, prim["indices"])]
            tris += [tuple(idx[k : k + 3]) for k in range(0, len(idx), 3)]
        for corner, nrm in zip((i for t in tris for i in t), smooth_normals(points, tris)):
            role, color, joints, weights = corners[corner]
            vert = (points[corner], tuple(round(c, 3) for c in nrm), joints, weights, color)
            verts = prims[role]["verts"]
            prims[role]["idx"].append((verts.setdefault(vert, len(verts)),))

    w = Writer()
    out_prims, materials = [], []
    for role in ROLES:
        verts, idx = list(prims[role]["verts"]), prims[role]["idx"]
        if not idx:
            continue
        out_prims.append({
            "attributes": {
                "POSITION": w.add([v[0] for v in verts], 5126, "VEC3", 34962, bounds=True),
                "NORMAL": w.add([normalize(v[1]) for v in verts], 5126, "VEC3", 34962),
                "JOINTS_0": w.add([v[2] for v in verts], 5121, "VEC4", 34962),
                "WEIGHTS_0": w.add([v[3] for v in verts], 5123, "VEC4", 34962, normalized=True),
                "COLOR_0": w.add([tuple(round(c * 65535) for c in v[4]) + (65535,) for v in verts], 5123, "VEC4", 34962, normalized=True),
            },
            "indices": w.add(idx, 5123 if len(verts) < 65535 else 5125, "SCALAR", 34963),
            "material": len(materials),
        })
        materials.append({"name": role, "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 0.85}})

    # nodes without the old mesh nodes, plus one for the merged mesh
    remap = {old: new for new, old in enumerate(i for i in range(len(nodes)) if i not in mesh_nodes)}
    out_nodes = [dict(nodes[i], children=[remap[c] for c in nodes[i].get("children", []) if c in remap]) for i in remap]
    for n in out_nodes:
        if not n["children"]:
            del n["children"]
    parent = next((remap[i] for i in remap if mesh_nodes[0] in nodes[i].get("children", [])), None)
    body = {"name": "Body_Mesh", "mesh": 0, "skin": 0}
    body.update({k: nodes[mesh_nodes[0]][k] for k in ("translation", "rotation", "scale") if k in nodes[mesh_nodes[0]]})
    out_nodes.append(body)
    scene_nodes = [remap[i] for i in gltf["scenes"][gltf.get("scene", 0)]["nodes"] if i in remap]
    if parent is None:
        scene_nodes.append(len(out_nodes) - 1)
    else:
        out_nodes[parent].setdefault("children", []).append(len(out_nodes) - 1)

    animations = []
    for want in model["anims"]:
        src = next(a for a in gltf["animations"] if a["name"].split("|")[-1] == want)
        samplers = [{
            "input": w.add(read_accessor(gltf, blob, s["input"]), 5126, "SCALAR", bounds=True),
            "output": w.add(read_accessor(gltf, blob, s["output"]), 5126, gltf["accessors"][s["output"]]["type"]),
            "interpolation": s.get("interpolation", "LINEAR"),
        } for s in src["samplers"]]
        channels = [dict(c, target=dict(c["target"], node=remap[c["target"]["node"]])) for c in src["channels"]]
        animations.append({"name": want, "samplers": samplers, "channels": channels})

    skin = {"joints": [remap[j] for j in ref_skin["joints"]], "inverseBindMatrices": w.add(ref_ibm, 5126, "MAT4")}
    out = {
        "asset": {"version": "2.0", "generator": "fetch_character_models.py", "copyright": "Quaternius, CC0 1.0"},
        "scene": 0, "scenes": [{"nodes": scene_nodes}], "nodes": out_nodes, "skins": [skin],
        "meshes": [{"name": model["name"], "primitives": out_prims}], "materials": materials,
        "buffers": [{"byteLength": len(w.blob)}], "bufferViews": w.views, "accessors": w.accessors,
    }
    if animations:
        out["animations"] = animations
    return pack_glb(out, w.blob), {"tris": sum(len(p["idx"]) for p in prims.values()) // 3, "verts": sum(len(p["verts"]) for p in prims.values())}


def recolor_eagle(raw: bytes) -> bytes:
    gltf, blob = parse_glb(raw)
    out = bytearray(blob)
    index = gltf["meshes"][0]["primitives"][0]["attributes"]["COLOR_0"]
    start = gltf["bufferViews"][gltf["accessors"][index]["bufferView"]].get("byteOffset", 0) + gltf["accessors"][index].get("byteOffset", 0)
    for i, color in enumerate(read_accessor(gltf, blob, index)):
        new = EAGLE_COLORS.get(tuple(round(c, 3) for c in color))
        if new:
            struct.pack_into("<3f", out, start + 12 * i, *new)
    gltf["asset"]["copyright"] = "Google Data Arts Team, CC BY 3.0, recoloured"
    return pack_glb(gltf, out)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cache", type=pathlib.Path, help="directory for the downloaded source files")
    ap.add_argument("--out", type=pathlib.Path, default=OUT_DIR, help="output directory of the visitors")
    ap.add_argument("--eagle-out", type=pathlib.Path, default=OUT_DIR.parent / "wildlife", help="output directory of the eagle")
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Visitor Attribution",
        "",
        "All visitors are by [Quaternius](https://quaternius.com), licensed **CC0 1.0** (public domain).",
        "Converted by `tools/fetch_character_models.py`: merged surfaces, smooth normals, unused animations removed.",
        "",
        "| File | Original | Triangles | Animations | Source |",
        "|---|---|---|---|---|",
    ]
    for model in MODELS:
        glb, info = convert(fetch(model, args.cache), model)
        (args.out / f"{model['name']}.glb").write_bytes(glb)
        print(f"[OK] {model['name']}: {info['tris']} tris, {info['verts']} vertices, {len(glb) // 1024} KB, animations {model['anims']}")
        lines.append(f"| `{model['name']}.glb` | {model['title']} | {info['tris']:,} | {', '.join(model['anims'])} | {model['page']} |")
    (args.eagle_out / "eagle.glb").write_bytes(recolor_eagle(fetch(EAGLE, args.cache)))
    print("[OK] eagle")
    (args.out / "ATTRIBUTION.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
