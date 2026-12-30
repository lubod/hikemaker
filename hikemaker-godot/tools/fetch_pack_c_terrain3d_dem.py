#!/usr/bin/env python3
"""Download Terrain3D v1.1.0-stable GDExtension and Vysoke Tatry (Gerlachovsky stit) AWS Terrarium DEM."""

import io
import json
import math
import pathlib
import shutil
import tempfile
import urllib.parse
import urllib.request
import zipfile
import numpy as np
from PIL import Image, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
ADDON_DEST = ROOT / "addons" / "terrain_3d"
TERRAIN_DIR = ROOT / "assets" / "terrain"
TERRAIN3D_URL = "https://github.com/TokisanGames/Terrain3D/releases/download/v1.1.0-stable/Terrain3D_v1.1.0-stable.zip"
UA = "HikeMakerGodot/1.0"

TATRY_LAT = 49.1640
TATRY_LON = 20.1340


def _validate_https_url(url: str) -> str:
    if urllib.parse.urlparse(url).scheme != "https":
        raise ValueError(f"Refusing non-HTTPS URL: {url}")
    return url


def download_bytes(url: str, timeout: int = 120) -> bytes:
    req = urllib.request.Request(_validate_https_url(url), headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def install_terrain3d() -> list[str]:
    with tempfile.TemporaryDirectory(prefix="terrain3d_") as tmp_dir:
        zip_tmp = pathlib.Path(tmp_dir) / "terrain3d_v1.1.0.zip"
        print(f"[DL] Fetching {TERRAIN3D_URL} ...")
        zip_tmp.write_bytes(download_bytes(TERRAIN3D_URL, timeout=180))
        print(f"[ZIP] {zip_tmp} size={zip_tmp.stat().st_size // 1024} KB")

        if ADDON_DEST.exists():
            shutil.rmtree(ADDON_DEST)
        ADDON_DEST.mkdir(parents=True, exist_ok=True)
        dest_res = ADDON_DEST.resolve()

        extracted = 0
        with zipfile.ZipFile(zip_tmp, "r") as zf:
            for info in zf.infolist():
                norm = info.filename.replace("\\", "/")
                idx = norm.find("addons/terrain_3d/")
                if idx < 0:
                    continue
                rel = norm[idx + len("addons/terrain_3d/") :]
                if not rel or info.is_dir():
                    continue
                out_p = (dest_res / rel).resolve()
                if not out_p.is_relative_to(dest_res):
                    raise ValueError(f"Refusing Zip Slip member: {info.filename}")
                out_p.parent.mkdir(parents=True, exist_ok=True)
                out_p.write_bytes(zf.read(info.filename))
                extracted += 1

    gdext = ADDON_DEST / "terrain.gdextension"
    if not gdext.exists():
        raise FileNotFoundError(f"Missing {gdext} after extracting {extracted} files!")

    bins = [
        str(p.relative_to(ADDON_DEST))
        for p in sorted((ADDON_DEST / "bin").rglob("*"))
        if ("macos" in str(p).lower() or p.suffix in (".dylib", ".framework")) and p.is_file()
    ]
    print(f"[OK] Extracted {extracted} files to {ADDON_DEST.relative_to(ROOT)}; macOS bins sample: {bins[:8]}")
    return bins


def latlon_to_tile(lat: float, lon: float, z: int) -> tuple[int, int]:
    n = 2 ** z
    tx = int((lon + 180.0) / 360.0 * n)
    ty = int((1.0 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2.0 * n)
    return tx, ty


def fetch_tatry_dem() -> dict:
    TERRAIN_DIR.mkdir(parents=True, exist_ok=True)

    used_z = 13
    tiles: dict[tuple[int, int], np.ndarray] = {}
    tile_urls: list[str] = []

    for z_try in (13, 12):
        cx, cy = latlon_to_tile(TATRY_LAT, TATRY_LON, z_try)
        tiles.clear()
        tile_urls.clear()
        ok_all = True
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                url = f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z_try}/{cx + dx}/{cy + dy}.png"
                try:
                    raw = download_bytes(url, timeout=30)
                    img = Image.open(io.BytesIO(raw)).convert("RGB")
                    arr = np.asarray(img, dtype=np.float32)
                    elev = (arr[:, :, 0] * 256.0 + arr[:, :, 1] + arr[:, :, 2] / 256.0) - 32768.0
                    tiles[(dx + 1, dy + 1)] = elev
                    tile_urls.append(url)
                except Exception as exc:
                    print(f"[WARN] Tile z={z_try} ({cx + dx},{cy + dy}) failed: {exc}")
                    ok_all = False
                    break
            if not ok_all:
                break
        if ok_all:
            used_z = z_try
            break

    if len(tiles) != 9:
        raise RuntimeError("Failed to download 3x3 Vysoke Tatry Terrarium tile grid")

    # Stitch 3x3 tiles (each 256x256 -> 768x768)
    rows = [np.hstack([tiles[(gx, gy)] for gx in range(3)]) for gy in range(3)]
    stitched = np.vstack(rows).astype(np.float32)
    real_min = float(stitched.min())
    real_max = float(stitched.max())
    print(f"[DEM] Vysoke Tatry z={used_z} stitched {stitched.shape}: real_min={real_min:.1f}m real_max={real_max:.1f}m ASL")

    # Resample smoothly to 2048x2048 covering ~2km mountain massif crop centered slightly toward Gerlachovsky stit
    # Center crop ~512x512 of the 768x768 z=13 grid (~2.5km x 2.5km alpine amphitheater) before bicubic 2048x2048
    h_s, w_s = stitched.shape
    c0 = h_s // 6
    c1 = h_s - c0
    cropped = stitched[c0:c1, c0:c1]
    crop_min = float(cropped.min())
    crop_max = float(cropped.max())
    print(f"[DEM] Center massif crop {cropped.shape}: min={crop_min:.1f}m max={crop_max:.1f}m ASL")

    # Gaussian blur (sigma=2.6) melts 30m EU-DEM pixel blocks into smooth glacial valley slopes
    radius = 8
    sigma = 2.6
    kx = np.arange(-radius, radius + 1, dtype=np.float32)
    kernel = np.exp(-0.5 * (kx / sigma) ** 2)
    kernel /= kernel.sum()
    padded = np.pad(cropped, radius, mode="edge")
    blur_x = sum(kernel[i] * padded[radius:-radius, i : i + cropped.shape[1]] for i in range(len(kernel)))
    padded_y = np.pad(blur_x, ((radius, radius), (0, 0)), mode="edge")
    smoothed = sum(kernel[i] * padded_y[i : i + cropped.shape[0], :] for i in range(len(kernel))).astype(np.float32)

    dem_img = Image.fromarray(smoothed, mode="F").resize((2048, 2048), Image.Resampling.BICUBIC)
    dem_m = np.asarray(dem_img, dtype=np.float32)

    # Compute local slope in meters-per-pixel (~1.2m spacing) to modulate alpine granite crag detail
    gy, gx = np.gradient(dem_m, 1.25)
    slope_deg = np.degrees(np.arctan(np.hypot(gx, gy)))

    # Normalize into crisp alpine mountain relief [0 .. 245m]
    base_m = float(np.percentile(dem_m, 2.0))
    span_m = max(400.0, crop_max - base_m)
    norm = np.clip((dem_m - base_m) / span_m, 0.0, 1.15)
    rel = (np.power(norm, 1.32) * 235.0).astype(np.float32)

    # Sharp weighted ridged_fbm granite aretes (matching TerrainMath.ridged_fbm style, 5 octaves)
    def value_noise_2d(px: np.ndarray, pz: np.ndarray) -> np.ndarray:
        ix = np.floor(px)
        iz = np.floor(pz)
        fx = px - ix
        fz = pz - iz
        ux = fx * fx * (3.0 - 2.0 * fx)
        uz = fz * fz * (3.0 - 2.0 * fz)
        def h2(ax: np.ndarray, az: np.ndarray) -> np.ndarray:
            s = np.sin(ax * 127.1 + az * 311.7) * 43758.5453123
            return s - np.floor(s)
        a = h2(ix, iz)
        b = h2(ix + 1.0, iz)
        c = h2(ix, iz + 1.0)
        d = h2(ix + 1.0, iz + 1.0)
        return (a * (1.0 - ux) + b * ux) * (1.0 - uz) + (c * (1.0 - ux) + d * ux) * uz

    yy, xx = np.mgrid[0:2048, 0:2048].astype(np.float32)
    wx = xx - 1024.0
    wz = yy - 1024.0
    ridge_sum = np.zeros_like(rel)
    amp = 0.5
    weight = np.ones_like(rel)
    norm_sum = 0.0
    px = wx * 0.0072 + 4.3
    pz = wz * 0.0072 + 8.7
    for _ in range(5):
        n = 1.0 - np.abs(2.0 * value_noise_2d(px, pz) - 1.0)
        n = (n * n) * weight
        weight = np.clip(n * 1.85, 0.12, 1.0)
        ridge_sum += n * amp
        norm_sum += amp
        rx = px * 0.7986 - pz * 0.6018
        rz = px * 0.6018 + pz * 0.7986
        px = rx * 2.10 + 17.3
        pz = rz * 2.10 + 11.9
        amp *= 0.48
    ridge_norm = ridge_sum / norm_sum
    peak_mask = np.clip((slope_deg - 8.0) / 18.0, 0.20, 1.0) * np.clip(rel / 80.0, 0.15, 1.0)
    rel = np.clip(rel + np.power(ridge_norm, 1.35) * 68.0 * peak_mask, 0.0, 295.0).astype(np.float32)

    def smoothstep_np(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
        t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    # Pre-shape outer Vysoke Tatry massif amphitheater & southern river outflow gorge in world coords
    wx = xx - 1024.0
    wz = yy - 1024.0
    r_len = np.maximum(1.0, np.hypot(wx, wz))
    radial_s = wz / r_len
    south_cut = 1.0 - smoothstep_np(0.35, 0.92, radial_s) * 0.65
    n_bias = 0.90 + 0.16 * (1.0 - smoothstep_np(-200.0, 600.0, wz))
    dem_h = 16.0 + rel * n_bias * south_cut

    z_clamped = np.minimum(wz, 450.0)
    rcx = 4.0 + np.sin((z_clamped - 32.0) * 0.036) * 20.0 + np.sin((z_clamped - 14.0) * 0.075) * 7.5
    rd = np.abs(wx - rcx)
    gorge_t = (1.0 - smoothstep_np(24.0, 85.0, rd)) * (wz > 420.0).astype(np.float32)
    dem_h = (dem_h * (1.0 - gorge_t * 0.88) + (6.2 + (1.0 - gorge_t) * 14.0) * (gorge_t * 0.88)).astype(np.float32)

    # Save pre-shaped raw float32 C-order (row 0 = North / -Z, col 0 = West / -X)
    r32_path = TERRAIN_DIR / "tatry_dem_2048.r32"
    r32_path.write_bytes(np.ascontiguousarray(dem_h, dtype="<f4").tobytes())

    # Hillshaded preview PNG
    ny, nx = np.gradient(rel, 1.0)
    shade = np.clip((-nx * 0.55 - ny * 0.45 + 1.0) * 0.48 + (rel / max(1.0, float(rel.max()))) * 0.52, 0.0, 1.0)
    prev_img = Image.fromarray((shade * 255.0).astype(np.uint8), mode="L").resize((512, 512), Image.Resampling.BILINEAR)
    prev_img.save(TERRAIN_DIR / "tatry_dem_preview.png")

    meta = {
        "region_name": "Vysoke Tatry - Gerlachovsky stit & Velicka dolina",
        "source": "AWS Open Data Terrarium / Mapzen Elevation Tiles (EU-DEM / Copernicus)",
        "lat": TATRY_LAT,
        "lon": TATRY_LON,
        "zoom": used_z,
        "real_min_m": round(real_min, 2),
        "real_max_m": round(real_max, 2),
        "crop_min_m": round(crop_min, 2),
        "crop_max_m": round(crop_max, 2),
        "game_max_relief_m": round(float(rel.max()), 2),
        "grid_size": 2048,
        "tile_urls": tile_urls,
    }
    (TERRAIN_DIR / "tatry_dem_meta.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")

    attr_lines = [
        "# Terrain3D & Vysoke Tatry DEM Attribution",
        "",
        "- **Terrain3D v1.1.0-stable GDExtension (`addons/terrain_3d/`):** Tokisan Games (MIT License) — https://github.com/TokisanGames/Terrain3D",
        f"- **Vysoke Tatry Real Elevation DEM (`tatry_dem_2048.r32`):** Gerlachovsky stit / Velicka dolina (`{TATRY_LAT}N, {TATRY_LON}E`, real elevation `{real_min:.0f}m - {real_max:.0f}m` ASL), sourced from AWS Open Data Terrarium Tiles (Mapzen / Copernicus EU-DEM & SRTM).",
    ]
    # Keep the lines of the real maps (ÚGKK, OpenStreetMap), their licenses require them
    attr_path = TERRAIN_DIR / "ATTRIBUTION.md"
    if attr_path.exists():
        attr_lines += attr_path.read_text(encoding="utf-8").splitlines()[len(attr_lines):]
    attr_path.write_text("\n".join(attr_lines) + "\n", encoding="utf-8")
    print(f"[OK] Wrote {r32_path.relative_to(ROOT)} ({r32_path.stat().st_size // 1024} KB), max_relief={rel.max():.1f}m")
    return meta


def main() -> int:
    if not (ADDON_DEST / "terrain.gdextension").exists():
        install_terrain3d()
    else:
        print(f"[SKIP] Preserving existing {ADDON_DEST.relative_to(ROOT)} and its .uid files")
    meta = fetch_tatry_dem()
    return 0 if meta["real_max_m"] > 2200.0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
