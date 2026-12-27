#!/usr/bin/env python3
"""Fetch CC0 photogrammetric 3D nature models (.gltf + textures) from Poly Haven API."""

import json
import os
import pathlib
import sys
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "assets" / "models" / "nature"
USER_AGENT = "HikeMakerGodot/1.0 (https://polyhaven.com)"

ASSETS = [
    ("pine_tree_01", "1k"),
    ("pine_sapling_medium", "1k"),
    ("tree_small_02", "1k"),
    ("boulder_01", "1k"),
    ("rock_moss_set_01", "1k"),
    ("namaqualand_cliff_02", "1k"),
    ("fern_02", "1k"),
    ("shrub_04", "1k"),
    ("dead_tree_trunk_02", "1k"),
    ("tree_stump_01", "1k"),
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


def http_get_json(url: str) -> dict:
    req = urllib.request.Request(_validate_https_url(url), headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dest: pathlib.Path, expected_size: int | None = None) -> bool:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and expected_size and dest.stat().st_size == expected_size:
        return False
    req = urllib.request.Request(_validate_https_url(url), headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = resp.read()
    dest.write_bytes(data)
    return True


def inspect_gltf_stats(gltf_path: pathlib.Path) -> tuple[int, int]:
    """Return (mesh_count, total_triangles) from a glTF 2.0 JSON."""
    data = json.loads(gltf_path.read_text(encoding="utf-8"))
    accessors = data.get("accessors", [])
    meshes = data.get("meshes", [])
    total_tris = 0
    for m in meshes:
        for prim in m.get("primitives", []):
            mode = prim.get("mode", 4)
            if mode != 4:
                continue
            if "indices" in prim:
                acc = accessors[prim["indices"]]
                total_tris += int(acc.get("count", 0)) // 3
            else:
                pos_idx = prim.get("attributes", {}).get("POSITION")
                if pos_idx is not None:
                    acc = accessors[pos_idx]
                    total_tris += int(acc.get("count", 0)) // 3
    return len(meshes), total_tris


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    results = []
    failed = []

    for asset_id, pref_res in ASSETS:
        api_url = f"https://api.polyhaven.com/files/{asset_id}"
        try:
            files_data = http_get_json(api_url)
        except Exception as exc:
            print(f"[FAIL] {asset_id}: API error: {exc}", file=sys.stderr)
            failed.append(asset_id)
            continue

        gltf_dict = files_data.get("gltf", {})
        if not gltf_dict:
            print(f"[FAIL] {asset_id}: no gltf section", file=sys.stderr)
            failed.append(asset_id)
            continue

        res_key = pref_res if pref_res in gltf_dict else ("2k" if "2k" in gltf_dict else next(iter(gltf_dict.keys())))
        res_block = gltf_dict[res_key]
        gltf_entry = res_block.get("gltf", {})
        if not gltf_entry or "url" not in gltf_entry:
            print(f"[FAIL] {asset_id}: missing gltf entry in {res_key}", file=sys.stderr)
            failed.append(asset_id)
            continue

        asset_dir = OUT_DIR / asset_id
        gltf_url = gltf_entry["url"]
        gltf_name = os.path.basename(gltf_url)
        # Normalize local scene filename to <asset_id>.gltf for clean predictable res:// paths
        gltf_dest = asset_dir / f"{asset_id}.gltf"
        download_file(gltf_url, gltf_dest, gltf_entry.get("size"))

        includes = gltf_entry.get("include", {})
        tex_count = 0
        for rel_path, info in includes.items():
            dest = _safe_join(asset_dir, rel_path)
            download_file(info["url"], dest, info.get("size"))
            if str(rel_path).lower().endswith((".png", ".jpg", ".jpeg", ".webp")):
                tex_count += 1

        mesh_cnt, tri_cnt = inspect_gltf_stats(gltf_dest)
        print(f"[OK] {asset_id:22s} res={res_key} meshes={mesh_cnt:2d} tris={tri_cnt:7d} textures={tex_count:2d} file={gltf_dest.relative_to(ROOT)}")
        results.append({
            "id": asset_id,
            "res": res_key,
            "meshes": mesh_cnt,
            "tris": tri_cnt,
            "textures": tex_count,
            "file": gltf_name,
        })

    # Write ATTRIBUTION.md
    lines = [
        "# Poly Haven CC0 3D Nature Model Attribution",
        "",
        "All photogrammetric 3D nature models under this directory are sourced from [Poly Haven](https://polyhaven.com/) under the **CC0 1.0 Public Domain** license.",
        "",
        "| Asset ID | Resolution | Meshes | Triangles | Textures | Source URL |",
        "| --- | --- | ---: | ---: | ---: | --- |",
    ]
    for r in results:
        lines.append(
            f"| `{r['id']}` | {r['res']} | {r['meshes']} | {r['tris']:,} | {r['textures']} | https://polyhaven.com/a/{r['id']} |"
        )
    lines.append("")
    (OUT_DIR / "ATTRIBUTION.md").write_text("\n".join(lines), encoding="utf-8")

    print(f"\nSummary: {len(results)}/{len(ASSETS)} downloaded cleanly. Failed: {failed}")
    return 0 if len(failed) <= 2 else 1


if __name__ == "__main__":
    raise SystemExit(main())
