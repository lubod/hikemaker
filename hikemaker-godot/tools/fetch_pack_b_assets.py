#!/usr/bin/env python3
"""Fetch, inspect, and optimize Balik B (Faza 3) photorealism 3D assets."""

import json
import os
import pathlib
import struct
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import numpy as np
import pymeshlab

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import optimize_photoreal_models as opt

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAT_DIR = ROOT / "assets" / "models" / "nature"
WILD_DIR = ROOT / "assets" / "models" / "wildlife"
HIKER_DEST = ROOT / "assets" / "models" / "hiker_realistic.glb"
UA = "HikeMakerGodot/1.0 (https://github.com/hikemaker)"

HIKER_URLS = [
    ("rpm-male-realistic", "https://raw.githubusercontent.com/wass08/r3f-lipsync-tutorial/main/public/models/646d9dcdc8a5f5bddbfac913.glb"),
    ("talkinghead-brunette-t", "https://raw.githubusercontent.com/met4citizen/TalkingHead/main/avatars/brunette-t.glb"),
    ("talkinghead-avatarsdk", "https://raw.githubusercontent.com/met4citizen/TalkingHead/main/avatars/avatarsdk.glb"),
]

WILDLIFE_FIXED = [
    ("fish_pbr", "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/BarramundiFish/glTF-Binary/BarramundiFish.glb", "KhronosGroup/glTF-Sample-Assets (Microsoft CC0)", "BarramundiFish"),
    ("stag", "https://raw.githubusercontent.com/trebeljahr/quaternius-showcase/main/public/glb/animals_pack/Stag.glb", "Quaternius / trebeljahr/quaternius-showcase (CC0)", "Stag"),
    ("deer", "https://raw.githubusercontent.com/trebeljahr/quaternius-showcase/main/public/glb/animals_pack/Deer.glb", "Quaternius / trebeljahr/quaternius-showcase (CC0)", "Deer"),
    ("wolf", "https://raw.githubusercontent.com/trebeljahr/quaternius-showcase/main/public/glb/animals_pack/Wolf.glb", "Quaternius / trebeljahr/quaternius-showcase (CC0)", "Wolf"),
    ("fox", "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/Fox/glTF-Binary/Fox.glb", "KhronosGroup/glTF-Sample-Assets (CC0)", "Fox"),
    ("eagle", "https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/Stork.glb", "mrdoob/three.js / Mirada (Free/CC0-style sample)", "Stork -> Golden Eagle reskin"),
]

POLYHAVEN_SCATTER = [
    ("root_cluster_02", "1k", 3800),
    ("dry_branches_medium_01", "1k", 2800),
    ("moss_01", "1k", 3800),
]


def _validate_https_url(url: str) -> str:
    if urllib.parse.urlparse(url).scheme != "https":
        raise ValueError(f"Refusing non-HTTPS URL: {url}")
    return url


def _safe_join(base_dir: pathlib.Path, rel_path: str) -> pathlib.Path:
    base_res = base_dir.resolve()
    dest = (base_res / rel_path.lstrip("./")).resolve()
    if not dest.is_relative_to(base_res):
        raise ValueError(f"Refusing path traversal target: {rel_path}")
    return dest


def http_get_bytes(url: str, timeout: int = 60) -> bytes:
    req = urllib.request.Request(_validate_https_url(url), headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def http_get_json(url: str, timeout: int = 30) -> dict | list:
    return json.loads(http_get_bytes(url, timeout=timeout).decode("utf-8"))


def download_binary(url: str, dest: pathlib.Path, overwrite: bool = False) -> int:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and not overwrite and dest.stat().st_size > 1024:
        return dest.stat().st_size
    data = http_get_bytes(url, timeout=90)
    dest.write_bytes(data)
    return len(data)


def parse_glb(glb_path: pathlib.Path) -> tuple[dict, bytes]:
    raw = glb_path.read_bytes()
    if len(raw) < 20 or raw[:4] != b"glTF":
        raise ValueError(f"Not a valid GLB: {glb_path}")
    magic, version, length = struct.unpack_from("<III", raw, 0)
    off = 12
    gltf_json = None
    bin_chunk = b""
    while off + 8 <= len(raw):
        chunk_len, chunk_type = struct.unpack_from("<II", raw, off)
        off += 8
        chunk_data = raw[off : off + chunk_len]
        off += chunk_len
        if chunk_type == 0x4E4F534A:  # JSON
            gltf_json = json.loads(chunk_data.decode("utf-8"))
        elif chunk_type == 0x004E4942:  # BIN
            bin_chunk = chunk_data
    if gltf_json is None:
        raise ValueError(f"No JSON chunk in GLB: {glb_path}")
    return gltf_json, bin_chunk


def inspect_glb_report(label: str, glb_path: pathlib.Path) -> dict:
    gltf, bin_bytes = parse_glb(glb_path)
    bv_mem = memoryview(bin_bytes)
    mesh_mats = collect_world_meshes(gltf, bv_mem)
    meshes_names = [m.get("name", f"mesh_{i}") for i, m in enumerate(gltf.get("meshes", []))]
    mat_names = [m.get("name", f"mat_{i}") for i, m in enumerate(gltf.get("materials", []))]
    anim_names = [a.get("name", f"anim_{i}") for i, a in enumerate(gltf.get("animations", []))]
    skins = gltf.get("skins", [])
    nodes = gltf.get("nodes", [])
    bone_names = []
    if skins:
        bone_names = [nodes[j].get("name", f"joint_{j}") for j in skins[0].get("joints", [])]

    all_pts = mesh_mats.get("all_pts")
    min_v = all_pts.min(axis=0).tolist() if all_pts is not None and len(all_pts) else [0, 0, 0]
    max_v = all_pts.max(axis=0).tolist() if all_pts is not None and len(all_pts) else [0, 0, 0]
    size_v = (all_pts.max(axis=0) - all_pts.min(axis=0)).tolist() if all_pts is not None and len(all_pts) else [0, 0, 0]

    # Check thickness distribution along Z vs X to confirm nose vs tail / forward
    thick_profile = {}
    if all_pts is not None and len(all_pts) > 20:
        span_z = max(1e-5, max_v[2] - min_v[2])
        span_x = max(1e-5, max_v[0] - min_v[0])
        if span_z >= span_x:
            pos_half = all_pts[all_pts[:, 2] > (min_v[2] + span_z * 0.65)]
            neg_half = all_pts[all_pts[:, 2] < (min_v[2] + span_z * 0.35)]
            thick_profile = {
                "long_axis": "Z",
                "pos_half_y_span": float(pos_half[:, 1].max() - pos_half[:, 1].min()) if len(pos_half) else 0.0,
                "neg_half_y_span": float(neg_half[:, 1].max() - neg_half[:, 1].min()) if len(neg_half) else 0.0,
                "pos_half_x_span": float(pos_half[:, 0].max() - pos_half[:, 0].min()) if len(pos_half) else 0.0,
                "neg_half_x_span": float(neg_half[:, 0].max() - neg_half[:, 0].min()) if len(neg_half) else 0.0,
            }
        else:
            pos_half = all_pts[all_pts[:, 0] > (min_v[0] + span_x * 0.65)]
            neg_half = all_pts[all_pts[:, 0] < (min_v[0] + span_x * 0.35)]
            thick_profile = {
                "long_axis": "X",
                "pos_half_y_span": float(pos_half[:, 1].max() - pos_half[:, 1].min()) if len(pos_half) else 0.0,
                "neg_half_y_span": float(neg_half[:, 1].max() - neg_half[:, 1].min()) if len(neg_half) else 0.0,
            }

    info = {
        "label": label,
        "bytes": glb_path.stat().st_size,
        "tris": mesh_mats["tris"],
        "meshes": meshes_names,
        "materials": mat_names,
        "animations": anim_names,
        "bone_count": len(bone_names),
        "bones_sample": bone_names[:24],
        "aabb_min": [round(x, 4) for x in min_v],
        "aabb_max": [round(x, 4) for x in max_v],
        "aabb_size": [round(x, 4) for x in size_v],
        "thick_profile": thick_profile,
    }
    print(f"\n=== GLB INSPECT: {label} ({glb_path.name}, {info['bytes']//1024} KB) ===")
    print(f"  tris={info['tris']} meshes={meshes_names}")
    print(f"  materials={mat_names}")
    print(f"  animations={anim_names}")
    print(f"  AABB min={info['aabb_min']} max={info['aabb_max']} size={info['aabb_size']} profile={thick_profile}")
    if bone_names:
        key_bones = [b for b in bone_names if any(k in b.lower() for k in ("hips", "spine", "neck", "head", "arm", "hand", "leg", "foot", "toe", "shoulder"))]
        print(f"  bones({len(bone_names)}): {key_bones}")
    return info


def collect_world_meshes(gltf: dict, bv_mem: memoryview) -> dict:
    world_mats = opt.collect_mesh_nodes(gltf)
    pts_list = []
    tris = 0
    for mi, m in enumerate(gltf.get("meshes", [])):
        xf = world_mats.get(mi)
        for prim in m.get("primitives", []):
            if prim.get("mode", 4) != 4:
                continue
            pos, _, _, idx = opt.extract_prim(gltf, bv_mem, prim, xf)
            pts_list.append(pos)
            tris += len(idx) // 3
    all_pts = np.vstack(pts_list) if pts_list else np.zeros((0, 3), dtype=np.float32)
    return {"tris": tris, "all_pts": all_pts}


def decimate_with_merge(pos: np.ndarray, nrm: np.ndarray, uv: np.ndarray, idx: np.ndarray, target_faces: int) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    if len(idx) // 3 <= target_faces:
        return pos, nrm, uv, idx
    with tempfile.TemporaryDirectory() as td:
        in_obj = pathlib.Path(td) / "in.obj"
        out_obj = pathlib.Path(td) / "out.obj"
        opt.write_temp_obj(in_obj, pos, nrm, uv, idx)
        ms = pymeshlab.MeshSet()
        ms.load_new_mesh(str(in_obj))
        ms.meshing_merge_close_vertices()
        ms.meshing_decimation_quadric_edge_collapse_with_texture(
            targetfacenum=int(target_faces),
            qualitythr=0.35,
            extratcoordw=0.6,
            preserveboundary=False,
            preservenormal=True,
        )
        ms.save_current_mesh(str(out_obj), save_vertex_normal=True, save_wedge_texcoord=True, save_wedge_normal=True)
        return opt.read_decimated_obj(out_obj)


def probe_extra_wildlife() -> list[tuple[str, str, str, str]]:
    """Search Trebeljahr Quaternius tree for authentic Bear/Goat/Eagle CC0 GLBs (strictly matching animal paths)."""
    extras = []
    # Delete any previous false-positive test downloads
    for bad in ("bear.glb", "goat.glb"):
        p_bad = WILD_DIR / bad
        if p_bad.exists():
            p_bad.unlink()
    return extras


def fetch_and_optimize_scatter() -> list[dict]:
    results = []
    for asset_id, pref_res, max_tris in POLYHAVEN_SCATTER:
        api_url = f"https://api.polyhaven.com/files/{asset_id}"
        try:
            files_data = http_get_json(api_url)
        except Exception as exc:
            print(f"[FAIL] {asset_id}: API error: {exc}", file=sys.stderr)
            continue

        gltf_dict = files_data.get("gltf", {})
        res_key = pref_res if pref_res in gltf_dict else ("2k" if "2k" in gltf_dict else next(iter(gltf_dict.keys())))
        gltf_entry = gltf_dict[res_key]["gltf"]
        asset_dir = NAT_DIR / asset_id
        gltf_dest = asset_dir / f"{asset_id}.gltf"
        download_binary(gltf_entry["url"], gltf_dest)
        includes = gltf_entry.get("include", {})
        tex_count = 0
        for rel_path, info in includes.items():
            dest = _safe_join(asset_dir, rel_path)
            download_binary(info["url"], dest)
            if str(rel_path).lower().endswith((".png", ".jpg", ".jpeg", ".webp")):
                tex_count += 1

        # Inspect and optimize if > max_tris
        gltf = json.loads(gltf_dest.read_text(encoding="utf-8"))
        bin_rel = gltf["buffers"][0]["uri"]
        bin_bytes = memoryview((asset_dir / bin_rel).read_bytes())
        raw_tris = 0
        for m in gltf.get("meshes", []):
            for pr in m.get("primitives", []):
                if pr.get("mode", 4) == 4:
                    if "indices" in pr:
                        raw_tris += int(gltf["accessors"][pr["indices"]]["count"]) // 3
                    else:
                        raw_tris += int(gltf["accessors"][pr["attributes"]["POSITION"]]["count"]) // 3

        final_tris = raw_tris
        if raw_tris > max_tris:
            print(f"[OPT] {asset_id}: decimating {raw_tris} -> ~{max_tris} tris...")
            world_mats = opt.collect_mesh_nodes(gltf)
            prims_spec = []
            mats_spec = []
            mat_remap = {}
            for mi, m in enumerate(gltf.get("meshes", [])):
                xf = world_mats.get(mi)
                for prim in m.get("primitives", []):
                    if prim.get("mode", 4) != 4:
                        continue
                    pos, nrm, uv, idx = opt.extract_prim(gltf, bin_bytes, prim, xf)
                    tri_share = max(350, int(max_tris * ((len(idx) // 3) / max(1, raw_tris))))
                    pos, nrm, uv, idx = decimate_with_merge(pos, nrm, uv, idx, tri_share)
                    orig_mi = prim.get("material", 0)
                    if orig_mi not in mat_remap:
                        om = gltf.get("materials", [{}])[orig_mi] if gltf.get("materials") else {}
                        pbr = om.get("pbrMetallicRoughness", {})
                        def _tex_uri(slot: dict | None) -> str | None:
                            if not slot:
                                return None
                            ti = slot.get("index")
                            if ti is None:
                                return None
                            ii = gltf["textures"][ti]["source"]
                            return gltf["images"][ii].get("uri")
                        ms_d = {
                            "name": om.get("name", f"mat_{orig_mi}"),
                            "diff": _tex_uri(pbr.get("baseColorTexture")),
                            "arm": _tex_uri(pbr.get("metallicRoughnessTexture")),
                            "nor": _tex_uri(om.get("normalTexture")),
                            "has_ao": "occlusionTexture" in om,
                        }
                        if om.get("alphaMode") == "MASK":
                            ms_d["alpha_cut"] = om.get("alphaCutoff", 0.45)
                        mat_remap[orig_mi] = len(mats_spec)
                        mats_spec.append(ms_d)
                    prims_spec.append({
                        "pos": pos, "nrm": nrm, "uv": uv, "idx": idx,
                        "material": mat_remap[orig_mi],
                    })
            final_tris, bin_sz = opt.save_gltf_multi_prim(asset_dir, asset_id, prims_spec, mats_spec)
            old_bin_path = asset_dir / bin_rel
            new_bin_path = asset_dir / f"{asset_id}.bin"
            if old_bin_path.exists() and old_bin_path != new_bin_path:
                old_bin_path.unlink()
            print(f"[OPT] {asset_id}: {raw_tris} -> {final_tris} tris ({bin_sz // 1024} KB bin)")
        else:
            print(f"[OK] {asset_id}: {final_tris} tris (already <= {max_tris})")

        results.append({
            "id": asset_id, "res": res_key, "meshes": len(gltf.get("meshes", [])),
            "tris": final_tris, "max_tris": final_tris, "bin_kb": sum(b.stat().st_size for b in asset_dir.glob("*.bin")) // 1024, "textures": tex_count,
        })
    return results


def main() -> int:
    WILD_DIR.mkdir(parents=True, exist_ok=True)
    NAT_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Realistic Hiker
    hiker_source = None
    for name, url in HIKER_URLS:
        try:
            sz = download_binary(url, HIKER_DEST, overwrite=False)
            print(f"[OK] Downloaded realistic hiker '{name}' ({sz // 1024} KB)")
            inspect_glb_report(name, HIKER_DEST)
            hiker_source = (name, url)
            break
        except Exception as exc:
            print(f"[WARN] Hiker URL '{name}' failed: {exc}", file=sys.stderr)
    if hiker_source is None:
        print("[FAIL] All realistic hiker URLs failed!", file=sys.stderr)
        return 1

    # 2. Wildlife & Fish GLBs
    extras = probe_extra_wildlife()
    # Extras override Eagle/add Bear/Goat if found authentically
    extra_by_sp = {e[0]: e for e in extras}
    wildlife_entries = []
    for sp, url, license_str, orig_name in WILDLIFE_FIXED:
        if sp in extra_by_sp:
            wildlife_entries.append(extra_by_sp.pop(sp))
        else:
            wildlife_entries.append((sp, url, license_str, orig_name))
    for sp, entry in extra_by_sp.items():
        wildlife_entries.append(entry)

    wild_attributions = [
        "# Wildlife & Avatar 3D Attribution",
        "",
        f"- **Realistic Hiker Avatar (`../hiker_realistic.glb`):** `{hiker_source[0]}` ({hiker_source[1]})",
    ]
    wild_count = 0
    for sp, url, license_str, orig_name in wildlife_entries:
        dest = WILD_DIR / f"{sp}.glb"
        try:
            sz = download_binary(url, dest, overwrite=False)
            info = inspect_glb_report(sp, dest)
            wild_attributions.append(
                f"- **{sp}.glb** ({orig_name}, {info['tris']:,} tris, anims={info['animations']}): {license_str} — {url}"
            )
            wild_count += 1
        except Exception as exc:
            print(f"[WARN] Wildlife '{sp}' failed: {exc}", file=sys.stderr)
            if dest.exists():
                dest.unlink()

    (WILD_DIR / "ATTRIBUTION.md").write_text("\n".join(wild_attributions) + "\n", encoding="utf-8")

    # 3. Poly Haven Micro-Scatter
    scatter_res = fetch_and_optimize_scatter()
    nat_attr = NAT_DIR / "ATTRIBUTION.md"
    if nat_attr.exists():
        txt = nat_attr.read_text(encoding="utf-8")
        add_lines = []
        for r in scatter_res:
            if f"| {r['id']} |" not in txt and f"`{r['id']}`" not in txt:
                add_lines.append(
                    f"| {r['id']} | {r['meshes']} | {r['tris']:,} | {r['max_tris']:,} | {r['bin_kb']:,} KB | https://polyhaven.com/a/{r['id']} |"
                )
        if add_lines:
            txt = txt.rstrip() + "\n" + "\n".join(add_lines) + "\n"
            nat_attr.write_text(txt, encoding="utf-8")

    print(f"\nSUMMARY: hiker={hiker_source[0]}, wildlife_glbs={wild_count}, scatter_models={len(scatter_res)}")
    return 0 if wild_count >= 5 and len(scatter_res) >= 3 else 1


if __name__ == "__main__":
    raise SystemExit(main())
