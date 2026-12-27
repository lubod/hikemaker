#!/usr/bin/env python3
"""Optimize Poly Haven photogrammetric glTF scans into game-ready <18k-tri LOD0 assets."""

import json
import math
import pathlib
import struct
import tempfile
import numpy as np
import pymeshlab
from PIL import Image, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAT_DIR = ROOT / "assets" / "models" / "nature"

CT_MAP = {
    5120: (np.int8, 1),
    5121: (np.uint8, 1),
    5122: (np.int16, 2),
    5123: (np.uint16, 2),
    5125: (np.uint32, 4),
    5126: (np.float32, 4),
}
TYPE_CNT = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_accessor(gltf: dict, bin_bytes: memoryview, acc_idx: int) -> np.ndarray:
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    dt, sz = CT_MAP[acc["componentType"]]
    n_comp = TYPE_CNT[acc["type"]]
    count = int(acc["count"])
    bv_off = int(bv.get("byteOffset", 0))
    acc_off = int(acc.get("byteOffset", 0))
    stride = int(bv.get("byteStride", sz * n_comp))
    start = bv_off + acc_off
    elem_bytes = sz * n_comp
    if stride == elem_bytes:
        arr = np.frombuffer(bin_bytes, dtype=dt, count=count * n_comp, offset=start)
        arr = arr.reshape((count, n_comp))
    else:
        raw = np.lib.stride_tricks.as_strided(
            np.frombuffer(bin_bytes, dtype=np.uint8, offset=start, count=stride * (count - 1) + elem_bytes),
            shape=(count, elem_bytes),
            strides=(stride, 1),
        )
        arr = np.ascontiguousarray(raw).view(dt).reshape((count, n_comp))
    return arr[:, 0] if n_comp == 1 else arr


def node_local_matrix(node: dict) -> np.ndarray:
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape((4, 4)).T
    m = np.eye(4, dtype=np.float64)
    if "translation" in node:
        m[:3, 3] = node["translation"]
    if "rotation" in node:
        qx, qy, qz, qw = node["rotation"]
        r = np.array([
            [1 - 2*(qy*qy + qz*qz), 2*(qx*qy - qz*qw), 2*(qx*qz + qy*qw)],
            [2*(qx*qy + qz*qw), 1 - 2*(qx*qx + qz*qz), 2*(qy*qz - qx*qw)],
            [2*(qx*qz - qy*qw), 2*(qy*qz + qx*qw), 1 - 2*(qx*qx + qy*qy)],
        ], dtype=np.float64)
        m[:3, :3] = r
    if "scale" in node:
        sx, sy, sz = node["scale"]
        m[:3, :3] = m[:3, :3] @ np.diag([sx, sy, sz])
    return m


def collect_mesh_nodes(gltf: dict) -> dict[int, np.ndarray]:
    """Map mesh_idx -> first world 4x4 matrix in scene."""
    nodes = gltf.get("nodes", [])
    scenes = gltf.get("scenes", [])
    roots = scenes[gltf.get("scene", 0)].get("nodes", []) if scenes else []
    out: dict[int, np.ndarray] = {}

    def walk(ni: int, parent_m: np.ndarray) -> None:
        nd = nodes[ni]
        wm = parent_m @ node_local_matrix(nd)
        if "mesh" in nd and nd["mesh"] not in out:
            out[nd["mesh"]] = wm
        for ch in nd.get("children", []):
            walk(ch, wm)

    for r in roots:
        walk(r, np.eye(4, dtype=np.float64))
    return out


def extract_prim(gltf: dict, bin_bytes: memoryview, prim: dict, xform: np.ndarray | None = None) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    attrs = prim["attributes"]
    pos = read_accessor(gltf, bin_bytes, attrs["POSITION"]).astype(np.float32)
    nrm = (
        read_accessor(gltf, bin_bytes, attrs["NORMAL"]).astype(np.float32)
        if "NORMAL" in attrs
        else np.tile(np.array([0.0, 1.0, 0.0], dtype=np.float32), (len(pos), 1))
    )
    uv = (
        read_accessor(gltf, bin_bytes, attrs["TEXCOORD_0"]).astype(np.float32)
        if "TEXCOORD_0" in attrs
        else np.zeros((len(pos), 2), dtype=np.float32)
    )
    if "indices" in prim:
        idx = read_accessor(gltf, bin_bytes, prim["indices"]).astype(np.uint32)
    else:
        idx = np.arange(len(pos), dtype=np.uint32)

    if xform is not None and not np.allclose(xform, np.eye(4)):
        rot = xform[:3, :3].astype(np.float32)
        trn = xform[:3, 3].astype(np.float32)
        pos = pos @ rot.T + trn
        det = float(np.linalg.det(rot))
        nrm_m = np.linalg.inv(rot).astype(np.float32) if abs(det) > 1e-8 else np.eye(3, dtype=np.float32)
        nrm = nrm @ nrm_m
        ln = np.linalg.norm(nrm, axis=1, keepdims=True)
        nrm = np.divide(nrm, np.maximum(ln, 1e-6))
    return pos, nrm, uv, idx


def write_temp_obj(path: pathlib.Path, pos: np.ndarray, nrm: np.ndarray, uv: np.ndarray, idx: np.ndarray) -> None:
    lines = []
    for p in pos:
        lines.append(f"v {p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
    for t in uv:
        # OBJ V = 1 - glTF V
        lines.append(f"vt {t[0]:.6f} {1.0 - t[1]:.6f}\n")
    for n in nrm:
        lines.append(f"vn {n[0]:.6f} {n[1]:.6f} {n[2]:.6f}\n")
    tris = idx.reshape((-1, 3)) + 1
    for a, b, c in tris:
        lines.append(f"f {a}/{a}/{a} {b}/{b}/{b} {c}/{c}/{c}\n")
    path.write_text("".join(lines), encoding="utf-8")


def read_decimated_obj(path: pathlib.Path) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    vs, vts, vns = [], [], []
    vert_map: dict[tuple[int, int, int], int] = {}
    out_pos, out_uv, out_nrm, out_idx = [], [], [], []
    with path.open("r", encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("v "):
                parts = line.split()
                vs.append((float(parts[1]), float(parts[2]), float(parts[3])))
            elif line.startswith("vt "):
                parts = line.split()
                vts.append((float(parts[1]), 1.0 - float(parts[2])))
            elif line.startswith("vn "):
                parts = line.split()
                vns.append((float(parts[1]), float(parts[2]), float(parts[3])))
            elif line.startswith("f "):
                parts = line.split()[1:]
                tri_ids = []
                for p in parts[:3]:
                    toks = p.split("/")
                    vi = int(toks[0]) - 1
                    ti = int(toks[1]) - 1 if len(toks) > 1 and toks[1] else -1
                    ni = int(toks[2]) - 1 if len(toks) > 2 and toks[2] else -1
                    key = (vi, ti, ni)
                    mapped = vert_map.get(key)
                    if mapped is None:
                        mapped = len(out_pos)
                        vert_map[key] = mapped
                        out_pos.append(vs[vi])
                        out_uv.append(vts[ti] if 0 <= ti < len(vts) else (0.0, 0.0))
                        out_nrm.append(vns[ni] if 0 <= ni < len(vns) else (0.0, 1.0, 0.0))
                    tri_ids.append(mapped)
                out_idx.extend(tri_ids)
    pos_a = np.array(out_pos, dtype=np.float32)
    nrm_a = np.array(out_nrm, dtype=np.float32)
    ln = np.linalg.norm(nrm_a, axis=1, keepdims=True)
    nrm_a = np.divide(nrm_a, np.maximum(ln, 1e-6))
    uv_a = np.array(out_uv, dtype=np.float32)
    idx_a = np.array(out_idx, dtype=np.uint32)
    return pos_a, nrm_a, uv_a, idx_a


def decimate_with_uv(pos: np.ndarray, nrm: np.ndarray, uv: np.ndarray, idx: np.ndarray, target_faces: int) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    if len(idx) // 3 <= target_faces:
        return pos, nrm, uv, idx
    with tempfile.TemporaryDirectory() as td:
        in_obj = pathlib.Path(td) / "in.obj"
        out_obj = pathlib.Path(td) / "out.obj"
        write_temp_obj(in_obj, pos, nrm, uv, idx)
        ms = pymeshlab.MeshSet()
        ms.load_new_mesh(str(in_obj))
        ms.meshing_decimation_quadric_edge_collapse_with_texture(
            targetfacenum=int(target_faces),
            qualitythr=0.35,
            extratcoordw=0.6,
            preserveboundary=False,
            preservenormal=True,
        )
        ms.save_current_mesh(str(out_obj), save_vertex_normal=True, save_wedge_texcoord=True, save_wedge_normal=True)
        return read_decimated_obj(out_obj)


def save_gltf_multi_prim(
    out_dir: pathlib.Path,
    asset_id: str,
    primitives_spec: list[dict],
    materials_spec: list[dict],
) -> tuple[int, int]:
    """Write compact glTF 2.0 + .bin and return (total_tris, bin_bytes)."""
    buf = bytearray()
    buffer_views = []
    accessors = []
    primitives = []
    textures = []
    images = []
    image_map: dict[str, int] = {}

    def add_bytes(raw: bytes, target: int) -> tuple[int, int]:
        while len(buf) % 4 != 0:
            buf.append(0)
        off = len(buf)
        buf.extend(raw)
        bv_idx = len(buffer_views)
        buffer_views.append({"buffer": 0, "byteOffset": off, "byteLength": len(raw), "target": target})
        return bv_idx, len(raw)

    def reg_tex(rel_uri: str) -> int:
        if rel_uri in image_map:
            return image_map[rel_uri]
        ii = len(images)
        images.append({"uri": rel_uri})
        ti = len(textures)
        textures.append({"source": ii})
        image_map[rel_uri] = ti
        return ti

    gltf_mats = []
    for ms in materials_spec:
        pbr = {"metallicFactor": 0.0, "roughnessFactor": 1.0}
        if ms.get("diff"):
            pbr["baseColorTexture"] = {"index": reg_tex(ms["diff"])}
        if ms.get("arm"):
            pbr["metallicRoughnessTexture"] = {"index": reg_tex(ms["arm"])}
        md = {"name": ms["name"], "pbrMetallicRoughness": pbr}
        if ms.get("nor"):
            md["normalTexture"] = {"index": reg_tex(ms["nor"])}
        if ms.get("arm") and ms.get("has_ao", True):
            md["occlusionTexture"] = {"index": reg_tex(ms["arm"])}
        if ms.get("alpha_cut") is not None:
            md["alphaMode"] = "MASK"
            md["alphaCutoff"] = float(ms["alpha_cut"]) if ms["alpha_cut"] > 0.0 else 0.5
            md["doubleSided"] = True
        gltf_mats.append(md)

    total_tris = 0
    for ps in primitives_spec:
        pos = np.ascontiguousarray(ps["pos"], dtype=np.float32)
        nrm = np.ascontiguousarray(ps["nrm"], dtype=np.float32)
        uv = np.ascontiguousarray(ps["uv"], dtype=np.float32)
        idx = ps["idx"]
        use_u16 = len(pos) < 65535
        idx_c = np.ascontiguousarray(idx, dtype=np.uint16 if use_u16 else np.uint32)

        bv_pos, _ = add_bytes(pos.tobytes(), 34962)
        bv_nrm, _ = add_bytes(nrm.tobytes(), 34962)
        bv_uv, _ = add_bytes(uv.tobytes(), 34962)
        bv_idx, _ = add_bytes(idx_c.tobytes(), 34963)

        acc_pos = len(accessors)
        accessors.append({
            "bufferView": bv_pos, "componentType": 5126, "count": len(pos), "type": "VEC3",
            "min": [float(v) for v in pos.min(axis=0)],
            "max": [float(v) for v in pos.max(axis=0)],
        })
        acc_nrm = len(accessors)
        accessors.append({"bufferView": bv_nrm, "componentType": 5126, "count": len(nrm), "type": "VEC3"})
        acc_uv = len(accessors)
        accessors.append({"bufferView": bv_uv, "componentType": 5126, "count": len(uv), "type": "VEC2"})
        acc_idx = len(accessors)
        accessors.append({"bufferView": bv_idx, "componentType": 5123 if use_u16 else 5125, "count": len(idx_c), "type": "SCALAR"})

        primitives.append({
            "attributes": {"POSITION": acc_pos, "NORMAL": acc_nrm, "TEXCOORD_0": acc_uv},
            "indices": acc_idx,
            "material": ps["material"],
        })
        total_tris += len(idx_c) // 3

    bin_path = out_dir / f"{asset_id}.bin"
    bin_path.write_bytes(bytes(buf))
    gltf_doc = {
        "asset": {"version": "2.0", "generator": "HikeMaker-OptimizePhotoreal"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": asset_id}],
        "meshes": [{"name": asset_id, "primitives": primitives}],
        "materials": gltf_mats,
        "textures": textures,
        "images": images,
        "buffers": [{"uri": f"{asset_id}.bin", "byteLength": len(buf)}],
        "bufferViews": buffer_views,
        "accessors": accessors,
    }
    (out_dir / f"{asset_id}.gltf").write_text(json.dumps(gltf_doc, indent=2), encoding="utf-8")
    return total_tris, len(buf)


def dilate_rgba(img: Image.Image, iters: int = 4) -> Image.Image:
    """Bleed foreground RGB outward into transparent pixels to prevent black mip halos."""
    arr = np.array(img, dtype=np.uint8)
    rgb = arr[:, :, :3].copy()
    alpha = arr[:, :, 3]
    mask = alpha > 16
    for _ in range(iters):
        dil_mask = mask.copy()
        new_rgb = rgb.copy()
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            sh_m = np.roll(np.roll(mask, dy, axis=0), dx, axis=1)
            sh_c = np.roll(np.roll(rgb, dy, axis=0), dx, axis=1)
            fill = (~dil_mask) & sh_m
            new_rgb[fill] = sh_c[fill]
            dil_mask |= sh_m
        rgb = new_rgb
        mask = dil_mask
    out = np.dstack([rgb, alpha])
    return Image.fromarray(out, mode="RGBA")


def build_pine_bough_atlases() -> None:
    src_dir = NAT_DIR / "pine_tree_01" / "textures"
    diff = Image.open(src_dir / "pine_tree_01_twig_diff_1k.jpg").convert("RGB")
    nor = Image.open(src_dir / "pine_tree_01_twig_nor_gl_1k.jpg").convert("RGB")
    w, h = diff.size

    # Crop two lush photographed pine needle sprays on dark background
    spray_a = diff.crop((int(w * 0.015), int(h * 0.03), int(w * 0.245), int(h * 0.44)))
    spray_a_n = nor.crop((int(w * 0.015), int(h * 0.03), int(w * 0.245), int(h * 0.44)))
    spray_b = diff.crop((int(w * 0.635), int(h * 0.325), int(w * 0.955), int(h * 0.525))).rotate(90, expand=True)
    spray_b_n = nor.crop((int(w * 0.635), int(h * 0.325), int(w * 0.955), int(h * 0.525))).rotate(90, expand=True)

    def make_rgba(c_img: Image.Image) -> Image.Image:
        ar = np.array(c_img, dtype=np.float32)
        mx = ar.max(axis=2)
        a = np.clip((mx - 17.0) * 6.5, 0.0, 255.0).astype(np.uint8)
        rgba = np.dstack([np.clip(ar * 1.12, 0, 255).astype(np.uint8), a])
        return dilate_rgba(Image.fromarray(rgba, mode="RGBA"), 5)

    ra = make_rgba(spray_a).resize((260, 420), Image.Resampling.LANCZOS)
    rb = make_rgba(spray_b).resize((240, 400), Image.Resampling.LANCZOS)
    rna = spray_a_n.resize((260, 420), Image.Resampling.BILINEAR).convert("RGBA")
    rnb = spray_b_n.resize((240, 400), Image.Resampling.BILINEAR).convert("RGBA")
    rna.putalpha(ra.split()[3])
    rnb.putalpha(rb.split()[3])

    canvas = Image.new("RGBA", (512, 512), (24, 42, 18, 0))
    ncanvas = Image.new("RGBA", (512, 512), (128, 128, 255, 255))

    placements = [
        (ra, rna, -34, (40, 85)),
        (rb, rnb, 32, (225, 95)),
        (ra, rna, 12, (118, 55)),
        (rb, rnb, -12, (150, 75)),
    ]
    for c_im, n_im, ang, pos in placements:
        rc = c_im.rotate(ang, expand=True, resample=Image.Resampling.BICUBIC)
        rn = n_im.rotate(ang, expand=True, resample=Image.Resampling.BILINEAR)
        canvas.alpha_composite(rc, pos)
        ncanvas.alpha_composite(rn, pos)

    canvas = dilate_rgba(canvas, 6)
    for target_dir in [NAT_DIR / "pine_tree_01" / "textures", NAT_DIR / "pine_sapling_medium" / "textures"]:
        canvas.save(target_dir / "pine_bough_albedo.png")
        ncanvas.convert("RGB").save(target_dir / "pine_bough_normal.png")


def build_broadleaf_bough_atlas() -> None:
    src_dir = NAT_DIR / "tree_small_02" / "textures"
    diff = Image.open(src_dir / "tree_small_02_leaves_diff_1k.jpg").convert("RGB")
    nor = Image.open(src_dir / "tree_small_02_leaves_nor_gl_1k.jpg").convert("RGB")
    w, h = diff.size

    twig = diff.crop((int(w * 0.545), int(h * 0.025), int(w * 0.845), int(h * 0.675)))
    twig_n = nor.crop((int(w * 0.545), int(h * 0.025), int(w * 0.845), int(h * 0.675)))
    ar = np.array(twig, dtype=np.float32)
    mx = ar.max(axis=2)
    a = np.clip((mx - 18.0) * 6.5, 0.0, 255.0).astype(np.uint8)
    rgba = dilate_rgba(Image.fromarray(np.dstack([np.clip(ar * 1.08, 0, 255).astype(np.uint8), a]), mode="RGBA"), 5)

    rt = rgba.resize((270, 440), Image.Resampling.LANCZOS)
    rn = twig_n.resize((270, 440), Image.Resampling.BILINEAR).convert("RGBA")
    rn.putalpha(rt.split()[3])

    canvas = Image.new("RGBA", (512, 512), (46, 68, 28, 0))
    ncanvas = Image.new("RGBA", (512, 512), (128, 128, 255, 255))
    for ang, pos in [(-28, (35, 65)), (28, (205, 65)), (0, (120, 35))]:
        rc = rt.rotate(ang, expand=True, resample=Image.Resampling.BICUBIC)
        rnc = rn.rotate(ang, expand=True, resample=Image.Resampling.BILINEAR)
        canvas.alpha_composite(rc, pos)
        ncanvas.alpha_composite(rnc, pos)

    canvas = dilate_rgba(canvas, 6)
    canvas.save(src_dir / "broadleaf_bough_albedo.png")
    ncanvas.convert("RGB").save(src_dir / "broadleaf_bough_normal.png")


def build_crossed_foliage_cards(clusters: np.ndarray, card_size: float, rng_seed: int) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Generate 3 intersecting angled cards per canopy cluster with outward normals."""
    rng = np.random.default_rng(rng_seed)
    pos_l, nrm_l, uv_l, idx_l = [], [], [], []
    vcnt = 0
    for c in clusters:
        cx, cy, cz = float(c[0]), float(c[1]), float(c[2])
        rad_dir = np.array([cx, 0.25, cz], dtype=np.float32)
        rl = float(np.linalg.norm(rad_dir))
        rad_dir = rad_dir / rl if rl > 1e-4 else np.array([0.0, 0.5, 1.0], dtype=np.float32)
        base_yaw = math.atan2(rad_dir[0], rad_dir[2])
        w = card_size * float(rng.uniform(0.84, 1.18))
        h = card_size * float(rng.uniform(0.90, 1.24))

        for k in range(3):
            yaw = base_yaw + (k - 1) * 1.0472 + float(rng.uniform(-0.22, 0.22))
            pitch = (0.35 if k != 1 else -0.42) + float(rng.uniform(-0.22, 0.22))
            cyw, syw = math.cos(yaw), math.sin(yaw)
            cph, sph = math.cos(pitch), math.sin(pitch)
            right = np.array([cyw, 0.0, -syw], dtype=np.float32)
            up = np.array([syw * sph, cph, cyw * sph], dtype=np.float32)
            fwd = np.cross(right, up)

            hw = w * 0.5
            hh = h * 0.5
            # Slightly bent quad (5 verts -> 4 tris? No, 4 verts tilted slightly for crisp silhouette)
            p0 = np.array([cx, cy, cz], dtype=np.float32) - right * hw - up * hh
            p1 = np.array([cx, cy, cz], dtype=np.float32) + right * hw - up * hh
            p2 = np.array([cx, cy, cz], dtype=np.float32) + right * hw + up * hh
            p3 = np.array([cx, cy, cz], dtype=np.float32) - right * hw + up * hh

            n_out = rad_dir * 0.65 + np.array([0.0, 0.45, 0.0], dtype=np.float32) + fwd * 0.25
            n_out = n_out / max(1e-5, float(np.linalg.norm(n_out)))

            pos_l.extend([p0, p1, p2, p3])
            nrm_l.extend([n_out, n_out, n_out, n_out])
            uv_l.extend([(0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)])
            idx_l.extend([vcnt, vcnt + 1, vcnt + 2, vcnt, vcnt + 2, vcnt + 3])
            vcnt += 4
    return (
        np.array(pos_l, dtype=np.float32),
        np.array(nrm_l, dtype=np.float32),
        np.array(uv_l, dtype=np.float32),
        np.array(idx_l, dtype=np.uint32),
    )


def voxel_cluster_points(pts: np.ndarray, voxel_size: float, max_clusters: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    keys = np.floor(pts / voxel_size).astype(np.int32)
    _, unique_idx = np.unique(keys, axis=0, return_index=True)
    sampled = pts[unique_idx]
    if len(sampled) > max_clusters:
        pick = rng.choice(len(sampled), size=max_clusters, replace=False)
        sampled = sampled[pick]
    return sampled


def optimize_solid_scan(asset_id: str, target_tris: int, diff: str, nor: str, arm: str) -> tuple[int, int]:
    d = NAT_DIR / asset_id
    gltf_p = d / f"{asset_id}.gltf"
    gltf = json.loads(gltf_p.read_text(encoding="utf-8"))
    bin_p = d / gltf["buffers"][0]["uri"]
    bin_bytes = memoryview(bin_p.read_bytes())

    mesh_xforms = collect_mesh_nodes(gltf)
    all_pos, all_nrm, all_uv, all_idx = [], [], [], []
    v_off = 0
    for mi, m in enumerate(gltf["meshes"]):
        xf = mesh_xforms.get(mi)
        for prim in m["primitives"]:
            p, n, u, idx = extract_prim(gltf, bin_bytes, prim, xf)
            all_pos.append(p); all_nrm.append(n); all_uv.append(u); all_idx.append(idx + v_off)
            v_off += len(p)

    d_pos, d_nrm, d_uv, d_idx = decimate_with_uv(
        np.vstack(all_pos), np.vstack(all_nrm), np.vstack(all_uv), np.concatenate(all_idx), target_tris
    )
    del bin_bytes
    if bin_p.name != f"{asset_id}.bin":
        bin_p.unlink(missing_ok=True)
    return save_gltf_multi_prim(
        d,
        asset_id,
        [{"pos": d_pos, "nrm": d_nrm, "uv": d_uv, "idx": d_idx, "material": 0}],
        [{"name": asset_id, "diff": f"textures/{diff}", "nor": f"textures/{nor}", "arm": f"textures/{arm}"}],
    )


def optimize_hero_tree(
    asset_id: str,
    mesh_name: str,
    bark_mat_substrings: tuple[str, ...],
    foliage_mat_substr: str,
    bark_target_tris: int,
    bark_diff: str,
    bark_nor: str,
    bark_arm: str,
    bough_diff: str,
    bough_nor: str,
    voxel_sz: float,
    max_clusters: int,
    card_sz: float,
    seed: int,
) -> tuple[int, int]:
    d = NAT_DIR / asset_id
    gltf_p = d / f"{asset_id}.gltf"
    gltf = json.loads(gltf_p.read_text(encoding="utf-8"))
    bin_p = d / gltf["buffers"][0]["uri"]
    raw_bytes = bin_p.read_bytes()
    bin_bytes = memoryview(raw_bytes)

    mesh_xforms = collect_mesh_nodes(gltf)
    mats = [m.get("name", "") for m in gltf.get("materials", [])]
    target_mi = 0
    for mi, m in enumerate(gltf["meshes"]):
        if m.get("name", "") == mesh_name:
            target_mi = mi
            break
    mesh = gltf["meshes"][target_mi]
    xf = mesh_xforms.get(target_mi)

    bark_pos, bark_nrm, bark_uv, bark_idx = [], [], [], []
    bark_voff = 0
    fol_pts = []

    for prim in mesh["primitives"]:
        mname = mats[prim.get("material", 0)].lower()
        if foliage_mat_substr in mname:
            # Stride-sample position accessor directly to stay super fast on 6M+ prims!
            pos_acc_idx = prim["attributes"]["POSITION"]
            pos_arr = read_accessor(gltf, bin_bytes, pos_acc_idx)
            step = max(1, len(pos_arr) // 16000)
            pts = pos_arr[::step].astype(np.float32)
            if xf is not None and not np.allclose(xf, np.eye(4)):
                pts = pts @ xf[:3, :3].astype(np.float32).T + xf[:3, 3].astype(np.float32)
            fol_pts.append(pts)
        elif any(sub in mname for sub in bark_mat_substrings):
            p, n, u, idx = extract_prim(gltf, bin_bytes, prim, xf)
            bark_pos.append(p); bark_nrm.append(n); bark_uv.append(u); bark_idx.append(idx + bark_voff)
            bark_voff += len(p)

    b_pos, b_nrm, b_uv, b_idx = decimate_with_uv(
        np.vstack(bark_pos), np.vstack(bark_nrm), np.vstack(bark_uv), np.concatenate(bark_idx), bark_target_tris
    )
    clusters = voxel_cluster_points(np.vstack(fol_pts), voxel_sz, max_clusters, seed)
    c_pos, c_nrm, c_uv, c_idx = build_crossed_foliage_cards(clusters, card_sz, seed + 17)

    del bin_bytes
    del raw_bytes
    if bin_p.name != f"{asset_id}.bin":
        bin_p.unlink(missing_ok=True)

    return save_gltf_multi_prim(
        d,
        asset_id,
        [
            {"pos": b_pos, "nrm": b_nrm, "uv": b_uv, "idx": b_idx, "material": 0},
            {"pos": c_pos, "nrm": c_nrm, "uv": c_uv, "idx": c_idx, "material": 1},
        ],
        [
            {"name": f"{asset_id}_bark", "diff": f"textures/{bark_diff}", "nor": f"textures/{bark_nor}", "arm": f"textures/{bark_arm}"},
            {"name": f"{asset_id}_bough_foliage", "diff": f"textures/{bough_diff}", "nor": f"textures/{bough_nor}", "alpha_cut": 0.36, "has_ao": False},
        ],
    )


def inspect_final_stats(gltf_path: pathlib.Path) -> tuple[int, int, int]:
    j = json.loads(gltf_path.read_text(encoding="utf-8"))
    acc = j["accessors"]
    mesh_tris = [sum(int(acc[p["indices"]]["count"]) // 3 for p in m["primitives"] if "indices" in p) for m in j["meshes"]]
    return len(j["meshes"]), sum(mesh_tris), max(mesh_tris, default=0)


def optimize_first_prim_in_place(asset_id: str, target_tris: int) -> tuple[int, int]:
    d = NAT_DIR / asset_id
    gltf_p = d / f"{asset_id}.gltf"
    gltf = json.loads(gltf_p.read_text(encoding="utf-8"))
    bin_p = d / gltf["buffers"][0]["uri"]
    bin_bytes = memoryview(bin_p.read_bytes())
    prims = gltf["meshes"][0]["primitives"]
    p0, n0, u0, i0 = extract_prim(gltf, bin_bytes, prims[0], None)
    d0 = decimate_with_uv(p0, n0, u0, i0, target_tris)
    specs = [{"pos": d0[0], "nrm": d0[1], "uv": d0[2], "idx": d0[3], "material": 0}]
    for pi in range(1, len(prims)):
        pk, nk, uk, ik = extract_prim(gltf, bin_bytes, prims[pi], None)
        specs.append({"pos": pk, "nrm": nk, "uv": uk, "idx": ik, "material": prims[pi].get("material", pi)})
    mats = []
    for m in gltf["materials"]:
        pbr = m.get("pbrMetallicRoughness", {})
        txs = gltf.get("textures", [])
        imgs = gltf.get("images", [])
        uri_of = lambda t_obj: imgs[txs[t_obj["index"]]["source"]]["uri"] if t_obj else None
        mats.append({
            "name": m.get("name", "mat"),
            "diff": uri_of(pbr.get("baseColorTexture")),
            "arm": uri_of(pbr.get("metallicRoughnessTexture")),
            "nor": uri_of(m.get("normalTexture")),
            "alpha_cut": m.get("alphaCutoff"),
            "has_ao": "occlusionTexture" in m,
        })
    del bin_bytes
    return save_gltf_multi_prim(d, asset_id, specs, mats)


def main() -> int:
    print("Refining meshes with >18k tris...")
    for aid, tgt, df, nr, am in [
        ("boulder_01", 5000, "boulder_01_diff_1k.jpg", "boulder_01_nor_gl_1k.jpg", "boulder_01_arm_1k.jpg"),
        ("namaqualand_cliff_02", 7000, "namaqualand_cliff_02_diff_1k.jpg", "namaqualand_cliff_02_nor_gl_1k.jpg", "namaqualand_cliff_02_arm_1k.jpg"),
    ]:
        tris, bsz = optimize_solid_scan(aid, tgt, df, nr, am)
        print(f"[OPT] {aid:22s} tris={tris:6d} bin={bsz // 1024:4d} KB")

    tris_t, bsz_t = optimize_first_prim_in_place("tree_small_02", 3600)
    print(f"[OPT] {'tree_small_02':22s} tris={tris_t:6d} bin={bsz_t // 1024:4d} KB")

    # Verify all 10 gltfs & update ATTRIBUTION.md
    lines = [
        "# Poly Haven CC0 3D Nature Model Attribution",
        "",
        "All photogrammetric 3D nature models under this directory are sourced from [Poly Haven](https://polyhaven.com/) under the **CC0 1.0 Public Domain** license (game-ready UV-preserving LOD0 decimation + scanned branch foliage cards).",
        "",
        "| Asset ID | Meshes | Total Tris | Max Submesh Tris | `.bin` Size | Source URL |",
        "| --- | ---: | ---: | ---: | ---: | --- |",
    ]
    max_sub_tris = 0
    for d in sorted(NAT_DIR.iterdir()):
        if not d.is_dir():
            continue
        gp = d / f"{d.name}.gltf"
        if not gp.exists():
            continue
        mc, tc, mxt = inspect_final_stats(gp)
        bsz_kb = sum(b.stat().st_size for b in d.glob("*.bin")) // 1024
        max_sub_tris = max(max_sub_tris, mxt)
        lines.append(f"| `{d.name}` | {mc} | {tc:,} | {mxt:,} | {bsz_kb:,} KB | https://polyhaven.com/a/{d.name} |")
    lines.append("")
    (NAT_DIR / "ATTRIBUTION.md").write_text("\n".join(lines), encoding="utf-8")
    print(f"\nMax per-submesh tris across all 10 models: {max_sub_tris}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
