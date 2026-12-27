#!/usr/bin/env python3
"""Fetch & calibrate lush Tatras/Dolomites/Alps CC0 PBR terrain textures from Poly Haven."""

import json
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image

API_ASSETS_URL = "https://api.polyhaven.com/assets?t=textures"
API_FILES_URL = "https://api.polyhaven.com/files/{slug}"
PROJECT_ROOT = Path(__file__).resolve().parent.parent
TEX_DIR = PROJECT_ROOT / "assets" / "textures"
ATTR_PATH = TEX_DIR / "ATTRIBUTION.md"
DL_ROOT: Path = Path(tempfile.gettempdir()) / "hikemaker_ph_alpine"
HEADERS = {"User-Agent": "HikeMaker3D/1.0 (https://polyhaven.com)"}


def _validate_https_url(url: str) -> str:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme != "https":
        raise ValueError(f"Refusing non-HTTPS URL: {url}")
    return url

ROLE_CANDIDATES = {
    "meadow": {
        "size": 1024,
        "preferred": [
            "leafy_grass",
            "sparse_grass",
            "aerial_grass_rock",
            "grass_ground",
        ],
        "keywords": ["grass", "meadow", "lawn", "turf"],
        "exclude": ["dry", "dead", "mud", "sand", "cobble", "brick", "paver", "path", "snow", "rock", "burnt", "brown", "wood", "plank", "roof", "plaster", "tile"],
        "res_order": ("1k", "2k"),
    },
    "forest": {
        "size": 1024,
        "preferred": [
            "forrest_ground_01",
            "moss_ground",
            "forrest_ground_03",
            "mossy_ground",
            "forest_floor",
        ],
        "keywords": ["moss", "forest", "forrest", "pine", "needle"],
        "exclude": ["bark", "plaster", "concrete", "brick", "rock_wall", "cobble", "dry_leaves", "wood", "roof", "tile"],
        "res_order": ("1k", "2k"),
    },
    "rock": {
        "size": 2048,
        "preferred": [
            "marble_cliff_04",
            "marble_cliff_03",
            "marble_cliff_05",
            "marble_cliff_01",
            "rock_face_04",
            "rock_boulder_dry",
            "rock_face_03",
        ],
        "keywords": ["cliff", "granite", "limestone", "marble_cliff", "rock_face", "rock_boulder"],
        "exclude": ["wall", "brick", "tile", "paver", "mossy_brick", "plaster", "floor", "cobble", "lava", "sand", "wood"],
        "res_order": ("2k", "1k"),
    },
    "cobble": {
        "size": 1024,
        "preferred": ["gravel_stones", "river_small_rocks", "pebble_ground_01", "coast_sand_rocks_02"],
        "keywords": ["river", "pebble", "gravel", "cobble", "stones"],
        "exclude": ["brick", "asphalt", "tiles", "wall"],
        "res_order": ("1k", "2k"),
    },
}


def fetch_json(url: str) -> dict:
    req = urllib.request.Request(_validate_https_url(url), headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and dest.stat().st_size > 1024:
        return
    req = urllib.request.Request(_validate_https_url(url), headers=HEADERS)
    with urllib.request.urlopen(req, timeout=90) as resp:
        dest.write_bytes(resp.read())


def find_matching_slugs(spec: dict, assets: dict, max_cands: int = 8) -> list[str]:
    out: list[str] = []
    for s in spec["preferred"]:
        if s in assets and s not in out:
            out.append(s)

    scored: list[tuple[float, str]] = []
    kws = spec["keywords"]
    exc = spec["exclude"]
    for slug, meta in assets.items():
        if slug in out:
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
        if any(slug.startswith(k) for k in kws[:2]):
            score += 20.0
        scored.append((score, slug))
    scored.sort(reverse=True)
    for _, slug in scored[:max_cands]:
        if slug not in out:
            out.append(slug)
    return out[:max_cands]


def pick_map_entry(files_json: dict, candidates: list[str], res_order: tuple[str, ...]) -> tuple[str, str] | None:
    for key in candidates:
        block = files_json.get(key)
        if not isinstance(block, dict):
            continue
        for res in res_order:
            res_block = block.get(res)
            if not isinstance(res_block, dict):
                continue
            for fmt in ("jpg", "png"):
                entry = res_block.get(fmt)
                if isinstance(entry, dict) and "url" in entry:
                    return entry["url"], fmt
    return None


def pick_best_slug(role: str, spec: dict, assets: dict) -> tuple[str, dict]:
    cands = find_matching_slugs(spec, assets, max_cands=8)
    best_slug = None
    best_files = None
    best_score = -1e9

    for slug in cands:
        try:
            files = fetch_json(API_FILES_URL.format(slug=slug))
        except Exception:
            continue
        diff_pick = pick_map_entry(files, ["Diffuse", "diff", "albedo", "col"], spec["res_order"])
        nor_pick = pick_map_entry(files, ["nor_gl", "Normal", "nor_dx"], spec["res_order"])
        if not diff_pick or not nor_pick:
            continue

        # Probe 1k diffuse thumbnail/map to rank greenness (meadow/forest) or cool neutrality (rock)
        probe_pick = pick_map_entry(files, ["Diffuse", "diff", "albedo", "col"], ("1k", "2k"))
        if not probe_pick:
            continue
        url, fmt = probe_pick
        probe_path = DL_ROOT / "_probes" / f"{slug}_diff.{fmt}"
        try:
            download_file(url, probe_path)
            arr = np.asarray(Image.open(probe_path).convert("RGB").resize((256, 256), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        except Exception:
            continue

        r_m, g_m, b_m = float(arr[..., 0].mean()), float(arr[..., 1].mean()), float(arr[..., 2].mean())
        if role in ("meadow", "forest"):
            green_frac = float(((arr[..., 1] > arr[..., 0] + 0.02) & (arr[..., 1] > arr[..., 2] + 0.02)).mean())
            score = (g_m - r_m) * 4.0 + green_frac * 2.0 - max(0.0, r_m - g_m) * 3.0
        elif role == "rock":
            warm_bias = max(0.0, r_m - b_m)
            score = 1.0 - warm_bias * 5.0 - abs(0.50 - float(arr.mean())) * 0.6
        else:
            score = 1.0 - abs(r_m - b_m)

        print(f"  probe [{role}] {slug}: mean=({r_m:.2f},{g_m:.2f},{b_m:.2f}) score={score:.3f}")
        if score > best_score:
            best_score = score
            best_slug = slug
            best_files = files

    if not best_slug or best_files is None:
        raise RuntimeError(f"No valid Poly Haven asset found for '{role}'")
    return best_slug, best_files


def load_resized_rgb(path: Path, size: int) -> np.ndarray:
    img = Image.open(path).convert("RGB")
    if img.size != (size, size):
        img = img.resize((size, size), Image.Resampling.LANCZOS)
    return np.asarray(img, dtype=np.float32) / 255.0


def load_resized_gray(path: Path, size: int) -> np.ndarray:
    img = Image.open(path).convert("L")
    if img.size != (size, size):
        img = img.resize((size, size), Image.Resampling.LANCZOS)
    return np.asarray(img, dtype=np.float32) / 255.0


def grade_alpine_albedo(role: str, rgb: np.ndarray) -> np.ndarray:
    """Apply natural photographic Tatras/Dolomites/Alps color calibration while keeping detail contrast."""
    luma = 0.299 * rgb[..., 0] + 0.587 * rgb[..., 1] + 0.114 * rgb[..., 2]

    if role == "meadow":
        # Convert dry leaves/soil pixels into fresh emerald alpine turf while keeping real botanical contrast
        brown_mask = np.clip((rgb[..., 0] - rgb[..., 1] + 0.03) / 0.12, 0.0, 1.0)
        green_r = luma * 0.66
        green_g = np.clip(luma * 1.18 + 0.03, 0.0, 1.0)
        green_b = luma * 0.42
        recolored = np.stack([green_r, green_g, green_b], axis=-1)
        out = rgb * (1.0 - brown_mask[..., None] * 0.88) + recolored * (brown_mask[..., None] * 0.88)
        # Preserve texture micro-variation while reaching lush summer alpine meadow target ~(0.24, 0.41, 0.14)
        cur_mean = out.mean(axis=(0, 1))
        tgt = np.array([0.24, 0.41, 0.14], dtype=np.float32)
        gain = np.clip(tgt / np.maximum(cur_mean, 0.04), 0.55, 1.85)
        out = out * gain
        return np.clip(out, 0.0, 1.0)

    if role == "forest":
        # Lush Carpathian mossy pine-needle forest floor ~(0.16, 0.28, 0.12)
        moss_r = luma * 0.68
        moss_g = np.clip(luma * 1.22 + 0.02, 0.0, 1.0)
        moss_b = luma * 0.46
        moss_mix = np.stack([moss_r, moss_g, moss_b], axis=-1)
        out = rgb * 0.30 + moss_mix * 0.70
        cur_mean = out.mean(axis=(0, 1))
        tgt = np.array([0.17, 0.28, 0.12], dtype=np.float32)
        gain = np.clip(tgt / np.maximum(cur_mean, 0.04), 0.55, 1.80)
        return np.clip(out * gain, 0.0, 1.0)

    if role == "rock":
        # Neutralize sandstone orange into cool pale Dolomites limestone / High Tatras silver-grey granite
        out = rgb * 0.22 + luma[..., None] * 0.78
        out = out * np.array([0.96, 0.99, 1.04], dtype=np.float32)
        cur_luma = float(out.mean())
        if cur_luma > 0.05:
            out = out * (0.55 / cur_luma)
        # Gentle contrast preservation around midtone
        out = np.clip((out - 0.55) * 1.10 + 0.55, 0.0, 1.0)
        return out

    if role == "cobble":
        # Cool alpine glacial limestone/granite river pebbles ~(0.47, 0.50, 0.54)
        out = rgb * 0.28 + luma[..., None] * 0.72
        out = out * np.array([0.95, 0.99, 1.05], dtype=np.float32)
        cur_luma = float(out.mean())
        if cur_luma > 0.05:
            out = out * (0.50 / cur_luma)
        return np.clip(out, 0.0, 1.0)

    return np.clip(rgb, 0.0, 1.0)


def save_rgb(arr: np.ndarray, path: Path) -> None:
    u8 = np.clip(np.round(arr * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="RGB").save(path, format="PNG")


def update_attribution(chosen: dict[str, tuple[str, int]]) -> None:
    if not ATTR_PATH.exists():
        return
    lines = ATTR_PATH.read_text(encoding="utf-8").splitlines()
    new_lines: list[str] = []
    seen: set[str] = set()
    for line in lines:
        replaced = False
        for role, (slug, sz) in chosen.items():
            if line.startswith(f"| `{role}` |"):
                new_lines.append(f"| `{role}` | `{slug}` | {sz}x{sz} | https://polyhaven.com/a/{slug} |")
                seen.add(role)
                replaced = True
                break
        if not replaced:
            new_lines.append(line)
    for role, (slug, sz) in chosen.items():
        if role not in seen:
            new_lines.append(f"| `{role}` | `{slug}` | {sz}x{sz} | https://polyhaven.com/a/{slug} |")
    ATTR_PATH.write_text("\n".join(new_lines) + "\n", encoding="utf-8")


def main() -> int:
    global DL_ROOT
    with tempfile.TemporaryDirectory(prefix="hikemaker_ph_alpine_") as tmp_dir:
        DL_ROOT = Path(tmp_dir)
        TEX_DIR.mkdir(parents=True, exist_ok=True)
        print("Querying Poly Haven catalog for lush alpine textures...")
        assets = fetch_json(API_ASSETS_URL)
        print(f"Catalog loaded ({len(assets)} assets).")

        chosen: dict[str, tuple[str, int]] = {}
        for role, spec in ROLE_CANDIDATES.items():
            sz = int(spec["size"])
            print(f"\nSelecting best Poly Haven asset for '{role}' ({sz}x{sz})...")
            slug, files = pick_best_slug(role, spec, assets)
            chosen[role] = (slug, sz)
            print(f"[{role}] Picked '{slug}'")

            role_dir = DL_ROOT / role / slug
            role_dir.mkdir(parents=True, exist_ok=True)

            diff_pick = pick_map_entry(files, ["Diffuse", "diff", "albedo", "col"], spec["res_order"])
            nor_pick = pick_map_entry(files, ["nor_gl", "Normal", "nor_dx"], spec["res_order"])
            arm_pick = pick_map_entry(files, ["arm", "ARM"], spec["res_order"])
            rough_pick = pick_map_entry(files, ["Rough", "rough"], spec["res_order"])
            ao_pick = pick_map_entry(files, ["AO", "ao"], spec["res_order"])
            disp_pick = pick_map_entry(files, ["Displacement", "displacement", "disp"], spec["res_order"])

            maps: dict[str, Path] = {}
            for mname, pick in [
                ("diff", diff_pick),
                ("nor_gl", nor_pick),
                ("arm", arm_pick),
                ("rough", rough_pick),
                ("ao", ao_pick),
                ("disp", disp_pick),
            ]:
                if not pick:
                    continue
                url, fmt = pick
                dest = role_dir / f"{mname}.{fmt}"
                download_file(url, dest)
                maps[mname] = dest

            diff_rgb = load_resized_rgb(maps["diff"], sz)
            nor_rgb = load_resized_rgb(maps["nor_gl"], sz)
            if nor_pick and "nor_dx" in nor_pick[0].lower():
                nor_rgb = nor_rgb.copy()
                nor_rgb[..., 1] = 1.0 - nor_rgb[..., 1]

            if "arm" in maps:
                arm_rgb = load_resized_rgb(maps["arm"], sz)
                ao = arm_rgb[..., 0]
                rough = arm_rgb[..., 1]
            else:
                ao = load_resized_gray(maps["ao"], sz) if "ao" in maps else np.ones((sz, sz), dtype=np.float32)
                rough = load_resized_gray(maps["rough"], sz) if "rough" in maps else np.full((sz, sz), 0.78, dtype=np.float32)

            if "disp" in maps:
                disp = load_resized_gray(maps["disp"], sz)
            else:
                disp = np.clip(0.299 * diff_rgb[..., 0] + 0.587 * diff_rgb[..., 1] + 0.114 * diff_rgb[..., 2], 0.0, 1.0)

            graded_alb = grade_alpine_albedo(role, diff_rgb)
            orm_rgb = np.stack([ao, rough, disp], axis=-1)

            save_rgb(graded_alb, TEX_DIR / f"{role}_albedo.png")
            save_rgb(nor_rgb, TEX_DIR / f"{role}_normal.png")
            save_rgb(orm_rgb, TEX_DIR / f"{role}_orm.png")
            print(
                f"  wrote {role}_{{albedo,normal,orm}}.png ({sz}x{sz}), "
                f"mean_alb=({graded_alb[...,0].mean():.2f},{graded_alb[...,1].mean():.2f},{graded_alb[...,2].mean():.2f})"
            )

        update_attribution(chosen)
        print("\nAlpine texture upgrade & calibration complete.")
        return 0


if __name__ == "__main__":
    sys.exit(main())
