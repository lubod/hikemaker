#!/usr/bin/env python3
"""Fetch real 2K CC0 PBR textures from Poly Haven's public REST API."""

import json
import os
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API_ASSETS_URL = "https://api.polyhaven.com/assets?t=textures"
API_FILES_URL = "https://api.polyhaven.com/files/{slug}"
PROJECT_ROOT = Path(__file__).resolve().parent.parent
ATTR_PATH = PROJECT_ROOT / "assets" / "textures" / "ATTRIBUTION.md"
DL_ROOT: Path = Path(tempfile.gettempdir()) / "hikemaker_ph_dl"
HEADERS = {"User-Agent": "HikeMaker3D/1.0 (https://polyhaven.com)"}


def _validate_https_url(url: str) -> str:
    if urllib.parse.urlparse(url).scheme != "https":
        raise ValueError(f"Refusing non-HTTPS URL: {url}")
    return url

# Ordered role specifications: preferred slugs (verified if present) + keyword scoring fallback
ROLE_SPECS = [
    {
        "role": "rock",
        "size": 2048,
        "preferred": ["rock_face_03", "rock_wall_02", "rock_wall_08", "cliff_side", "granite_rock_wall"],
        "keywords": ["rock", "cliff", "granite", "slate", "boulder"],
        "exclude": ["brick", "tile", "paver", "mossy_brick", "plaster", "floor", "cobble"],
    },
    {
        "role": "forest",
        "size": 1024,
        "preferred": ["forrest_ground_01", "forest_leaves_02", "forest_leaves_03", "leaves_forest_ground"],
        "keywords": ["forest", "forrest", "pine", "leaves", "mulch", "needle", "soil"],
        "exclude": ["bark", "plaster", "concrete"],
    },
    {
        "role": "meadow",
        "size": 1024,
        "preferred": ["leafy_grass", "grass_path_2", "aerial_grass_rock", "brown_mud_leaves_01"],
        "keywords": ["grass", "meadow", "lawn", "turf"],
        "exclude": ["sand", "cobble", "paver", "brick", "snow"],
    },
    {
        "role": "cobble",
        "size": 1024,
        "preferred": ["river_small_rocks", "pebble_ground_01", "gravel_embedded_concrete", "coast_sand_rocks_02"],
        "keywords": ["river", "pebble", "gravel", "cobble", "shingle", "stones"],
        "exclude": ["brick", "asphalt", "tiles", "wall"],
    },
    {
        "role": "snow",
        "size": 1024,
        "preferred": ["snow_02", "snow_03", "snow_01", "snow_04"],
        "keywords": ["snow", "ice", "frost"],
        "exclude": ["mud", "brick", "road"],
    },
    {
        "role": "dirt",
        "size": 1024,
        "preferred": ["brown_mud_02", "brown_mud_dry", "brown_mud_03", "mud_cracked_dry_03"],
        "keywords": ["mud", "dirt", "earth", "soil", "clay"],
        "exclude": ["snow", "cobble", "concrete"],
    },
    {
        "role": "asphalt",
        "size": 1024,
        "preferred": ["asphalt_02", "asphalt_04", "asphalt_track", "asphalt_01"],
        "keywords": ["asphalt", "tarmac", "road"],
        "exclude": ["brick", "cobble"],
    },
    {
        "role": "spruce_bark",
        "size": 1024,
        "preferred": ["bark_brown_02", "bark_brown_01", "pine_bark", "tree_bark_02"],
        "keywords": ["bark", "spruce", "pine", "oak", "tree"],
        "exclude": ["birch", "plank", "board", "log_wall"],
    },
    {
        "role": "pine_bark",
        "size": 1024,
        "preferred": ["bark_willow", "bark_brown_01", "bark_debris_01", "bark_brown_02"],
        "keywords": ["bark", "willow", "pine", "tree"],
        "exclude": ["birch", "plank", "board"],
    },
    {
        "role": "birch_bark",
        "size": 1024,
        "preferred": ["birch_bark", "bark_willow_02", "bark_brown_02"],
        "keywords": ["birch", "bark", "tree"],
        "exclude": ["plank", "board"],
    },
    {
        "role": "wood_planks",
        "size": 2048,
        "preferred": ["weathered_brown_planks", "wood_planks_grey", "planks_brown_10", "dark_wooden_planks"],
        "keywords": ["plank", "wood", "timber", "board"],
        "exclude": ["bark", "parquet", "herringbone", "laminate"],
    },
    {
        "role": "stone_wall",
        "size": 2048,
        "preferred": ["stone_wall", "castle_wall_slates", "rock_wall_04", "rough_block_wall"],
        "keywords": ["stone", "wall", "masonry", "slate", "castle"],
        "exclude": ["modern", "plaster", "tile", "asphalt"],
    },
]


def fetch_json(url: str) -> dict:
    req = urllib.request.Request(_validate_https_url(url), headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and dest.stat().st_size > 1024:
        return
    req = urllib.request.Request(_validate_https_url(url), headers=HEADERS)
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = resp.read()
    dest.write_bytes(data)


def pick_slug(spec: dict, assets: dict, used: set[str]) -> str:
    for slug in spec["preferred"]:
        if slug in assets and (slug not in used or spec["role"] == "birch_bark"):
            return slug

    best_slug = None
    best_score = -1.0
    kws = spec["keywords"]
    exc = spec["exclude"]
    for slug, meta in assets.items():
        if slug in used and spec["role"] != "birch_bark":
            continue
        hay = " ".join([
            slug.lower(),
            str(meta.get("name", "")).lower(),
            " ".join(str(c).lower() for c in meta.get("categories", [])),
            " ".join(str(t).lower() for t in meta.get("tags", [])),
        ])
        if any(e in hay for e in exc):
            continue
        hits = sum(1 for k in kws if k in hay)
        if hits == 0:
            continue
        score = hits * 100.0 + min(float(meta.get("download_count", 0)) / 5000.0, 40.0)
        if slug.startswith(kws[0]):
            score += 25.0
        if score > best_score:
            best_score = score
            best_slug = slug

    if not best_slug:
        raise RuntimeError(f"Could not find Poly Haven texture slug for role '{spec['role']}'")
    return best_slug


def pick_map_entry(files_json: dict, candidates: list[str]) -> tuple[str, str] | None:
    for key in candidates:
        block = files_json.get(key)
        if not isinstance(block, dict):
            continue
        for res in ("2k", "1k"):
            res_block = block.get(res)
            if not isinstance(res_block, dict):
                continue
            for fmt in ("jpg", "png"):
                entry = res_block.get(fmt)
                if isinstance(entry, dict) and "url" in entry:
                    return entry["url"], fmt
    return None


def main() -> int:
    DL_ROOT.mkdir(parents=True, exist_ok=True)
    print("Querying Poly Haven texture catalog...")
    assets = fetch_json(API_ASSETS_URL)
    print(f"Found {len(assets)} Poly Haven texture assets.")

    used_slugs: set[str] = set()
    manifest = {}
    attribution_lines = [
        "# Poly Haven CC0 PBR Texture Attribution",
        "",
        "All real-world photogrammetry textures in this directory are sourced from [Poly Haven](https://polyhaven.com/) under the **CC0 1.0 Public Domain** license.",
        "",
        "| Role | Poly Haven Asset | Output Resolution | Source URL |",
        "| --- | --- | --- | --- |",
    ]

    for spec in ROLE_SPECS:
        role = spec["role"]
        slug = pick_slug(spec, assets, used_slugs)
        used_slugs.add(slug)
        print(f"[{role}] Selected '{slug}' -> querying files...")
        files = fetch_json(API_FILES_URL.format(slug=slug))

        diff_pick = pick_map_entry(files, ["Diffuse", "diff", "albedo", "col"])
        nor_pick = pick_map_entry(files, ["nor_gl", "Normal", "nor_dx"])
        arm_pick = pick_map_entry(files, ["arm", "ARM"])
        rough_pick = pick_map_entry(files, ["Rough", "rough"])
        ao_pick = pick_map_entry(files, ["AO", "ao"])
        disp_pick = pick_map_entry(files, ["Displacement", "displacement", "disp"])

        if not diff_pick or not nor_pick:
            raise RuntimeError(f"Asset '{slug}' missing required Diffuse/nor_gl maps")

        role_dir = DL_ROOT / role
        role_dir.mkdir(parents=True, exist_ok=True)
        rec = {"slug": slug, "size": spec["size"], "maps": {}}

        downloads = [
            ("diff", diff_pick),
            ("nor_gl", nor_pick),
            ("arm", arm_pick),
            ("rough", rough_pick),
            ("ao", ao_pick),
            ("disp", disp_pick),
        ]
        for mname, pick in downloads:
            if not pick:
                continue
            url, fmt = pick
            out_path = role_dir / f"{mname}.{fmt}"
            print(f"  downloading {mname}.{fmt} from {url}")
            download_file(url, out_path)
            if mname == "nor_gl" and "nor_dx" in url.lower():
                try:
                    import numpy as np
                    from PIL import Image
                    arr = np.asarray(Image.open(out_path).convert("RGB"), dtype=np.uint8).copy()
                    arr[..., 1] = 255 - arr[..., 1]
                    Image.fromarray(arr, mode="RGB").save(out_path)
                except ImportError:
                    print("  [WARN] PIL/numpy unavailable to flip nor_dx green channel")
            rec["maps"][mname] = str(out_path)

        manifest[role] = rec
        attribution_lines.append(
            f"| `{role}` | `{slug}` | {spec['size']}x{spec['size']} | https://polyhaven.com/a/{slug} |"
        )

    manifest_path = DL_ROOT / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    ATTR_PATH.parent.mkdir(parents=True, exist_ok=True)
    ATTR_PATH.write_text("\n".join(attribution_lines) + "\n", encoding="utf-8")
    print(f"Downloaded all 12 roles cleanly. Manifest: {manifest_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
