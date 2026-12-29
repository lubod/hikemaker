#!/usr/bin/env python3
"""Build real 1:1 High Tatras (Velická dolina) terrain & OSM trail dataset.

Pure Python 3 stdlib (no PIL/numpy required).
Sources:
  - Elevation: ÚGKK SR DMR 5.0 (1 m LiDAR, CC BY 4.0) via INSPIRE WCS 2.0.1
  - Trails, water bodies, landmarks: OpenStreetMap contributors (ODbL) via Overpass API

Outputs:
  - hikemaker-godot/assets/terrain/velicka_dem_2048.r32  (2048x2048 LE float32, world_y = asl - 920)
  - hikemaker-godot/assets/terrain/velicka_real.json     (trails, tarns, waterfall, ferrata, landmarks)
"""

from __future__ import annotations

import array
import concurrent.futures
import json
import math
import os
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

# World projection constants (ETRS89 / UTM Zone 34N = EPSG:3046)
E0 = 438500.0
N0 = 5444500.0
DEM_SIZE = 2048
VERTEX_SPACING = 3.5
WORLD_SIZE = DEM_SIZE * VERTEX_SPACING  # 7168.0 m
HALF_WORLD = WORLD_SIZE * 0.5  # 3584.0 m
PLAY_LIMIT = 3420.0
ELEVATION_OFFSET_M = 960.5  # 920.0 base + ~40.5 m High Tatras geoid undulation (ETRS89 ellipsoidal -> Bpv/EVRS ASL)
GEOID_CORRECTION_M = 40.5

E_MIN = E0 - HALF_WORLD  # 434916.0
E_MAX = E0 + HALF_WORLD  # 442084.0
N_MIN = N0 - HALF_WORLD  # 5440916.0
N_MAX = N0 + HALF_WORLD  # 5448084.0

TILE_SPAN = 1024
TILE_MARGIN = 16
TILES_PER_AXIS = 7  # 7 * 1024 = 7168

WCS_URL = "https://inspirews.skgeodesy.sk/geoserver/el/wcs"
OVERPASS_URLS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]

CACHE_DIR = Path("/tmp/dmr5_cache")
REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = REPO_ROOT / "hikemaker-godot" / "assets" / "terrain"
OUT_R32 = OUT_DIR / "velicka_dem_2048.r32"
OUT_JSON = OUT_DIR / "velicka_real.json"

# Verified WGS84 reference coordinates
KEY_LANDMARKS_WGS84: dict[str, dict[str, Any]] = {
    "polianka": {
        "name": "Tatranská Polianka",
        "subtitle": "Štart zelenej značky (1005 m n.m.)",
        "category": "start",
        "lat": 49.1233184,
        "lon": 20.1852463,
        "ele_ref": 1005,
        "look_key": "sliezsky_dom",
    },
    "sliezsky_dom": {
        "name": "Sliezsky dom",
        "subtitle": "Horský hotel pri Velickom plese (1670 m n.m.)",
        "category": "hut",
        "lat": 49.1560871,
        "lon": 20.1571956,
        "ele_ref": 1670,
        "look_key": "velicke_pleso",
    },
    "velicke_pleso": {
        "name": "Velické pleso",
        "subtitle": "Ľadovcové pleso vo Velickej doline (1665 m n.m.)",
        "category": "water",
        "lat": 49.1576554,
        "lon": 20.1560042,
        "ele_ref": 1665,
        "look_key": "gerlach",
    },
    "velicky_vodopad": {
        "name": "Velický vodopád",
        "subtitle": "15 m vysoký skalný vodopád (1730 m n.m.)",
        "category": "water",
        "lat": 49.1606917,
        "lon": 20.1549976,
        "ele_ref": 1730,
        "look_key": "kvetnica",
    },
    "kvetnica": {
        "name": "Kvetnica",
        "subtitle": "Alpská záhrada — morénová lúka (1820 m n.m.)",
        "category": "sight",
        "lat": 49.16280,
        "lon": 20.15020,
        "ele_ref": 1820,
        "look_key": "dlhe_pleso",
    },
    "dlhe_pleso": {
        "name": "Dlhé pleso",
        "subtitle": "Vyšné pleso pod Poľským hrebeňom (1939 m n.m.)",
        "category": "water",
        "lat": 49.1658587,
        "lon": 20.1441146,
        "ele_ref": 1939,
        "look_key": "polsky_hreben",
    },
    "polsky_hreben": {
        "name": "Poľský hrebeň",
        "subtitle": "Vysokohorské sedlo s reťazami (2200 m n.m.)",
        "category": "pass",
        "lat": 49.1734861,
        "lon": 20.1402944,
        "ele_ref": 2200,
        "look_key": "vychodna_vysoka",
    },
    "vychodna_vysoka": {
        "name": "Východná Vysoká",
        "subtitle": "Vyhliadkový štít nad Tatrami (2429 m n.m.)",
        "category": "peak",
        "lat": 49.1752787,
        "lon": 20.1454588,
        "ele_ref": 2429,
        "look_key": "gerlach",
    },
    "gerlach": {
        "name": "Gerlachovský štít",
        "subtitle": "Najvyšší vrchol Slovenska — výhľad (2655 m n.m.)",
        "category": "peak",
        "lat": 49.1640319,
        "lon": 20.1340595,
        "ele_ref": 2655,
        "look_key": "sliezsky_dom",
    },
    "magistrala_east": {
        "name": "Tatranská magistrála (V)",
        "subtitle": "Červená značka smer Hrebienok",
        "category": "sight",
        "lat": 49.15660,
        "lon": 20.16700,
        "ele_ref": 1685,
        "look_key": "sliezsky_dom",
    },
    "magistrala_west": {
        "name": "Tatranská magistrála (Z)",
        "subtitle": "Červená značka smer Batizovské pleso",
        "category": "sight",
        "lat": 49.15180,
        "lon": 20.14450,
        "ele_ref": 1790,
        "look_key": "gerlach",
    },
}


# ---------------------------------------------------------------------------
# Exact GRS80 / WGS84 Transverse Mercator -> UTM Zone 34N (EPSG:3046)
# ---------------------------------------------------------------------------
def latlon_to_utm34n(lat_deg: float, lon_deg: float) -> tuple[float, float]:
    a = 6378137.0
    f = 1.0 / 298.257222101  # GRS80 (ETRS89)
    e2 = 2 * f - f * f
    ep2 = e2 / (1.0 - e2)
    k0 = 0.9996
    lon0 = math.radians(21.0)  # UTM 34N central meridian
    lat = math.radians(lat_deg)
    lon = math.radians(lon_deg)

    sin_l = math.sin(lat)
    cos_l = math.cos(lat)
    tan_l = math.tan(lat)

    N = a / math.sqrt(1.0 - e2 * sin_l * sin_l)
    T = tan_l * tan_l
    C = ep2 * cos_l * cos_l
    A = cos_l * (lon - lon0)

    M = a * (
        (1.0 - e2 / 4.0 - 3.0 * e2**2 / 64.0 - 5.0 * e2**3 / 256.0) * lat
        - (3.0 * e2 / 8.0 + 3.0 * e2**2 / 32.0 + 45.0 * e2**3 / 1024.0) * math.sin(2.0 * lat)
        + (15.0 * e2**2 / 256.0 + 45.0 * e2**3 / 1024.0) * math.sin(4.0 * lat)
        - (35.0 * e2**3 / 3072.0) * math.sin(6.0 * lat)
    )

    easting = 500000.0 + k0 * N * (
        A
        + (1.0 - T + C) * (A**3) / 6.0
        + (5.0 - 18.0 * T + T * T + 72.0 * C - 58.0 * ep2) * (A**5) / 120.0
    )
    northing = k0 * (
        M
        + N * tan_l * (
            (A * A) / 2.0
            + (5.0 - T + 9.0 * C + 4.0 * C * C) * (A**4) / 24.0
            + (61.0 - 58.0 * T + T * T + 600.0 * C - 330.0 * ep2) * (A**6) / 720.0
        )
    )
    return easting, northing


def utm_to_world(e: float, n: float) -> tuple[float, float]:
    """Convert UTM 34N (E, N) to Godot world (x, z) where North is -Z."""
    return e - E0, -(n - N0)


def latlon_to_world(lat: float, lon: float) -> tuple[float, float]:
    e, n = latlon_to_utm34n(lat, lon)
    return utm_to_world(e, n)


# ---------------------------------------------------------------------------
# Pure-stdlib uncompressed Float32 GeoTIFF reader (tiled & stripped)
# ---------------------------------------------------------------------------
class GeoTIFFFloat32:
    TYPE_SIZES = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 12: 8}
    TYPE_FMT = {1: "B", 3: "H", 4: "I", 12: "d"}

    def __init__(self, path: Path) -> None:
        self.data = path.read_bytes()
        if len(self.data) < 16:
            raise ValueError(f"TIFF too small: {path}")
        bom = self.data[:2]
        if bom == b"MM":
            self.endian = ">"
        elif bom == b"II":
            self.endian = "<"
        else:
            raise ValueError(f"Invalid TIFF header {bom!r} in {path}")
        magic, ifd_off = struct.unpack(self.endian + "HI", self.data[2:8])
        if magic != 42:
            raise ValueError(f"Unsupported TIFF magic {magic} in {path}")

        tags = self._read_ifd(ifd_off)
        self.width = int(tags[256][0])
        self.height = int(tags[257][0])
        bps = int(tags.get(258, [32])[0])
        comp = int(tags.get(259, [1])[0])
        sfmt = int(tags.get(339, [3])[0])
        if bps != 32 or comp != 1 or sfmt != 3:
            raise ValueError(f"Unsupported TIFF format bps={bps} comp={comp} samplefmt={sfmt} in {path}")

        if 34264 in tags:
            mt = tags[34264]
            self.sx = float(mt[0])
            self.sy = abs(float(mt[5]))
            self.origin_e = float(mt[3])
            self.origin_n = float(mt[7])
        elif 33550 in tags and 33922 in tags:
            ps = tags[33550]
            tp = tags[33922]
            self.sx = float(ps[0])
            self.sy = float(ps[1])
            self.origin_e = float(tp[3]) - float(tp[0]) * self.sx
            self.origin_n = float(tp[4]) + float(tp[1]) * self.sy
        else:
            raise ValueError(f"Missing GeoTIFF transform tags in {path}")

        self.is_tiled = 322 in tags and 323 in tags and 324 in tags
        if self.is_tiled:
            self.tile_w = int(tags[322][0])
            self.tile_h = int(tags[323][0])
            self.tiles_x = (self.width + self.tile_w - 1) // self.tile_w
            self.tile_offsets = [int(v) for v in tags[324]]
            self.tile_counts = [int(v) for v in tags[325]]
        else:
            self.rows_per_strip = int(tags.get(278, [self.height])[0])
            self.strip_offsets = [int(v) for v in tags[273]]
            self.strip_counts = [int(v) for v in tags[279]]

        # Cache unpacked tiles lazily
        self._tile_cache: dict[int, tuple[float, ...]] = {}

    def _read_vals(self, typ: int, count: int, val_bytes: bytes) -> list[Any]:
        sz = self.TYPE_SIZES.get(typ)
        if sz is None:
            return []
        total = sz * count
        if total <= 4:
            raw = val_bytes[:total]
        else:
            off = struct.unpack(self.endian + "I", val_bytes)[0]
            raw = self.data[off : off + total]
        if typ == 5:  # RATIONAL
            u = struct.unpack(self.endian + f"{count * 2}I", raw)
            return [u[2 * i] / u[2 * i + 1] if u[2 * i + 1] else 0.0 for i in range(count)]
        fmt = self.TYPE_FMT.get(typ)
        if fmt is None:
            return []
        return list(struct.unpack(self.endian + f"{count}{fmt}", raw))

    def _read_ifd(self, ifd_off: int) -> dict[int, list[Any]]:
        n = struct.unpack(self.endian + "H", self.data[ifd_off : ifd_off + 2])[0]
        tags: dict[int, list[Any]] = {}
        pos = ifd_off + 2
        for _ in range(n):
            tag, typ, count = struct.unpack(self.endian + "HHI", self.data[pos : pos + 8])
            val_bytes = self.data[pos + 8 : pos + 12]
            pos += 12
            if tag in (256, 257, 258, 259, 273, 278, 279, 322, 323, 324, 325, 339, 33550, 33922, 34264):
                tags[tag] = self._read_vals(typ, count, val_bytes)
        return tags

    def get_pixel(self, col: int, row: int) -> float:
        if col < 0 or row < 0 or col >= self.width or row >= self.height:
            return math.nan
        if self.is_tiled:
            tx = col // self.tile_w
            ty = row // self.tile_h
            tidx = ty * self.tiles_x + tx
            buf = self._tile_cache.get(tidx)
            if buf is None:
                off = self.tile_offsets[tidx]
                cnt = self.tile_counts[tidx]
                raw = self.data[off : off + cnt]
                n_f = cnt // 4
                buf = struct.unpack(self.endian + f"{n_f}f", raw)
                self._tile_cache[tidx] = buf
            lx = col - tx * self.tile_w
            ly = row - ty * self.tile_h
            return buf[ly * self.tile_w + lx]
        sidx = row // self.rows_per_strip
        buf = self._tile_cache.get(sidx)
        if buf is None:
            off = self.strip_offsets[sidx]
            cnt = self.strip_counts[sidx]
            raw = self.data[off : off + cnt]
            buf = struct.unpack(self.endian + f"{cnt // 4}f", raw)
            self._tile_cache[sidx] = buf
        ly = row - sidx * self.rows_per_strip
        return buf[ly * self.width + col]

    def sample_avg(self, e: float, n: float, radius_px: int = 1) -> float:
        fc = (e - self.origin_e) / self.sx - 0.5
        fr = (self.origin_n - n) / self.sy - 0.5
        cc = int(round(fc))
        cr = int(round(fr))
        acc = 0.0
        cnt = 0
        for dr in range(-radius_px, radius_px + 1):
            r = cr + dr
            if r < 0 or r >= self.height:
                continue
            for dc in range(-radius_px, radius_px + 1):
                c = cc + dc
                if c < 0 or c >= self.width:
                    continue
                v = self.get_pixel(c, r)
                if math.isfinite(v) and 500.0 <= v <= 2800.0:
                    acc += v
                    cnt += 1
        return acc / cnt if cnt > 0 else math.nan


# ---------------------------------------------------------------------------
# DMR 5.0 download + mosaic to 2048x2048
# ---------------------------------------------------------------------------
def download_tile(ix: int, iz: int) -> tuple[int, int, Path]:
    e0 = int(round(E_MIN + ix * TILE_SPAN - TILE_MARGIN))
    e1 = int(round(E_MIN + (ix + 1) * TILE_SPAN + TILE_MARGIN))
    n0 = int(round(N_MIN + iz * TILE_SPAN - TILE_MARGIN))
    n1 = int(round(N_MIN + (iz + 1) * TILE_SPAN + TILE_MARGIN))
    path = CACHE_DIR / f"tile_{ix}_{iz}.tif"
    if path.exists() and path.stat().st_size > 100_000:
        head = path.read_bytes()[:4]
        if head in (b"MM\x00*", b"II*\x00"):
            return ix, iz, path

    params = urllib.parse.urlencode(
        {
            "service": "WCS",
            "version": "2.0.1",
            "request": "GetCoverage",
            "coverageId": "el__EL.GridCoverage",
            "format": "image/tiff",
        }
    )
    url = f"{WCS_URL}?{params}&subset=E({e0},{e1})&subset=N({n0},{n1})"
    tmp = path.with_suffix(".tif.tmp")
    last_err: Exception | None = None
    for attempt in range(1, 5):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "HikeMaker3D/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            if len(data) < 100_000 or data[:4] not in (b"MM\x00*", b"II*\x00"):
                raise ValueError(f"Unexpected WCS payload len={len(data)} head={data[:32]!r}")
            tmp.write_bytes(data)
            os.replace(tmp, path)
            return ix, iz, path
        except Exception as exc:
            last_err = exc
            time.sleep(1.5 * attempt)
    raise RuntimeError(f"Failed tile ({ix},{iz}) after 4 attempts: {last_err}")


def build_dem() -> tuple[array.array, float, float]:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    jobs = [(ix, iz) for iz in range(TILES_PER_AXIS) for ix in range(TILES_PER_AXIS)]
    print(f"[DEM] Ensuring {len(jobs)} ÚGKK SR DMR 5.0 1m LiDAR tiles...", flush=True)
    t0 = time.monotonic()
    tile_paths: dict[tuple[int, int], Path] = {}
    done = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
        futs = [ex.submit(download_tile, ix, iz) for ix, iz in jobs]
        for fut in concurrent.futures.as_completed(futs):
            ix, iz, p = fut.result()
            tile_paths[(ix, iz)] = p
            done += 1
            if done % 7 == 0 or done == len(jobs):
                print(f"  [DEM] {done}/{len(jobs)} tiles ready ({time.monotonic() - t0:.1f}s)", flush=True)

    print("[DEM] Resampling 1m GeoTIFF tiles to 2048x2048 @ 3.5m...", flush=True)
    asl = array.array("f", [math.nan]) * (DEM_SIZE * DEM_SIZE)
    t1 = time.monotonic()
    # Process row-of-tiles at a time to keep RAM low and cache hot
    for iz in range(TILES_PER_AXIS):
        n_lo = N_MIN + iz * TILE_SPAN
        n_hi = n_lo + TILE_SPAN
        # oz range mapping to N in [n_lo, n_hi]: N = N_MAX - oz * VERTEX_SPACING
        oz_start = max(0, int(math.floor((N_MAX - n_hi) / VERTEX_SPACING)))
        oz_end = min(DEM_SIZE - 1, int(math.ceil((N_MAX - n_lo) / VERTEX_SPACING)))
        for ix in range(TILES_PER_AXIS):
            e_lo = E_MIN + ix * TILE_SPAN
            e_hi = e_lo + TILE_SPAN
            ox_start = max(0, int(math.floor((e_lo - E_MIN) / VERTEX_SPACING)))
            ox_end = min(DEM_SIZE - 1, int(math.ceil((e_hi - E_MIN) / VERTEX_SPACING)))
            tif = GeoTIFFFloat32(tile_paths[(ix, iz)])
            for oz in range(oz_start, oz_end + 1):
                n = N_MAX - oz * VERTEX_SPACING
                if n < n_lo or n >= n_hi:
                    continue
                row_off = oz * DEM_SIZE
                for ox in range(ox_start, ox_end + 1):
                    e = E_MIN + ox * VERTEX_SPACING
                    if e < e_lo or e >= e_hi:
                        continue
                    v = tif.sample_avg(e, n, radius_px=1)
                    if math.isfinite(v):
                        asl[row_off + ox] = v

    # Fill any nodata voids via iterative 4/8-neighbor relaxation
    nan_count = sum(1 for v in asl if not math.isfinite(v))
    print(f"  [DEM] Resampled in {time.monotonic() - t1:.1f}s, initial voids={nan_count}", flush=True)
    for it in range(12):
        still_nan = 0
        fixes: list[tuple[int, float]] = []
        for oz in range(DEM_SIZE):
            ro = oz * DEM_SIZE
            for ox in range(DEM_SIZE):
                idx = ro + ox
                if math.isfinite(asl[idx]):
                    continue
                acc = 0.0
                cnt = 0
                for dz in (-1, 0, 1):
                    nz = oz + dz
                    if nz < 0 or nz >= DEM_SIZE:
                        continue
                    nro = nz * DEM_SIZE
                    for dx in (-1, 0, 1):
                        nx = ox + dx
                        if nx < 0 or nx >= DEM_SIZE or (dx == 0 and dz == 0):
                            continue
                        nv = asl[nro + nx]
                        if math.isfinite(nv):
                            acc += nv
                            cnt += 1
                if cnt > 0:
                    fixes.append((idx, acc / cnt))
                else:
                    still_nan += 1
        for idx, val in fixes:
            asl[idx] = val
        if not fixes:
            break
    if still_nan > 0:
        # Fallback for any remaining corner void
        valid = [v for v in asl if math.isfinite(v)]
        fill_v = sum(valid) / len(valid) if valid else 1200.0
        for i in range(len(asl)):
            if not math.isfinite(asl[i]):
                asl[i] = fill_v

    real_min = min(asl)
    real_max = max(asl)
    print(f"  [DEM] ASL range: {real_min:.1f} m .. {real_max:.1f} m", flush=True)
    return asl, real_min, real_max


def sample_dem_asl(asl: array.array, wx: float, wz: float) -> float:
    fx = (wx + HALF_WORLD) / VERTEX_SPACING
    fz = (wz + HALF_WORLD) / VERTEX_SPACING
    fx = max(0.0, min(float(DEM_SIZE - 1), fx))
    fz = max(0.0, min(float(DEM_SIZE - 1), fz))
    x0 = min(DEM_SIZE - 2, int(fx))
    z0 = min(DEM_SIZE - 2, int(fz))
    tx = fx - x0
    tz = fz - z0
    h00 = asl[z0 * DEM_SIZE + x0]
    h10 = asl[z0 * DEM_SIZE + x0 + 1]
    h01 = asl[(z0 + 1) * DEM_SIZE + x0]
    h11 = asl[(z0 + 1) * DEM_SIZE + x0 + 1]
    return (h00 * (1.0 - tx) + h10 * tx) * (1.0 - tz) + (h01 * (1.0 - tx) + h11 * tx) * tz


# ---------------------------------------------------------------------------
# OpenStreetMap Overpass API fetch + processing
# ---------------------------------------------------------------------------
def fetch_overpass() -> dict[str, Any]:
    cache_path = CACHE_DIR / "overpass_velicka.json"
    if cache_path.exists() and cache_path.stat().st_size > 10_000:
        data = json.loads(cache_path.read_text(encoding="utf-8"))
        if data.get("elements"):
            print(f"[OSM] Loaded cached Overpass ({len(data['elements'])} elements)", flush=True)
            return data

    query = """
[out:json][timeout:60];
(
  relation["route"="hiking"](49.118,20.115,49.182,20.205);
  way["highway"~"^(service|track|unclassified|path|footway)$"](49.118,20.115,49.182,20.205);
  way["natural"="water"](49.118,20.115,49.182,20.205);
  relation["natural"="water"](49.118,20.115,49.182,20.205);
  way["waterway"="stream"](49.118,20.115,49.182,20.205);
  node["waterway"="waterfall"](49.118,20.115,49.182,20.205);
  node["tourism"~"^(alpine_hut|hotel)$"](49.118,20.115,49.182,20.205);
  way["tourism"~"^(alpine_hut|hotel)$"](49.118,20.115,49.182,20.205);
  node["natural"~"^(peak|saddle)$"](49.118,20.115,49.182,20.205);
  node["information"="guidepost"](49.118,20.115,49.182,20.205);
);
out body;
>;
out skel qt;
""".strip()

    body = urllib.parse.urlencode({"data": query}).encode("utf-8")
    last_err: Exception | None = None
    for url in OVERPASS_URLS:
        for attempt in range(1, 3):
            try:
                print(f"[OSM] Querying {url} (attempt {attempt})...", flush=True)
                req = urllib.request.Request(
                    url,
                    data=body,
                    headers={"User-Agent": "HikeMaker3D/1.0", "Content-Type": "application/x-www-form-urlencoded"},
                )
                with urllib.request.urlopen(req, timeout=75) as resp:
                    raw = resp.read()
                data = json.loads(raw.decode("utf-8"))
                if data.get("elements"):
                    cache_path.write_bytes(raw)
                    print(f"[OSM] Fetched {len(data['elements'])} elements", flush=True)
                    return data
            except Exception as exc:
                last_err = exc
                time.sleep(2.5 * attempt)
    raise RuntimeError(f"Overpass API failed: {last_err}")


def chain_ways(way_node_lists: list[list[int]]) -> list[list[int]]:
    """Chain unordered way node ID lists into continuous polylines."""
    remaining = [list(w) for w in way_node_lists if len(w) >= 2]
    chains: list[list[int]] = []
    while remaining:
        chain = remaining.pop(0)
        changed = True
        while changed:
            changed = False
            for i, w in enumerate(remaining):
                if w[0] == chain[-1]:
                    chain.extend(w[1:])
                    remaining.pop(i)
                    changed = True
                    break
                elif w[-1] == chain[-1]:
                    chain.extend(reversed(w[:-1]))
                    remaining.pop(i)
                    changed = True
                    break
                elif w[-1] == chain[0]:
                    chain = w[:-1] + chain
                    remaining.pop(i)
                    changed = True
                    break
                elif w[0] == chain[0]:
                    chain = list(reversed(w[1:])) + chain
                    remaining.pop(i)
                    changed = True
                    break
        chains.append(chain)
    return chains


def resample_polyline(pts: list[tuple[float, float]], target_step: float = 10.0) -> list[list[float]]:
    if len(pts) < 2:
        return []
    out: list[tuple[float, float]] = [pts[0]]
    acc = 0.0
    for i in range(1, len(pts)):
        x0, z0 = pts[i - 1]
        x1, z1 = pts[i]
        d = math.hypot(x1 - x0, z1 - z0)
        if d < 0.1:
            continue
        acc += d
        if acc >= target_step or i == len(pts) - 1:
            out.append((x1, z1))
            acc = 0.0
    return [[round(p[0], 2), round(p[1], 2)] for p in out]


def clip_polyline_to_world(pts: list[tuple[float, float]], margin: float = 120.0) -> list[list[tuple[float, float]]]:
    lim = HALF_WORLD - margin
    segs: list[list[tuple[float, float]]] = []
    cur: list[tuple[float, float]] = []
    for x, z in pts:
        if abs(x) <= lim and abs(z) <= lim:
            cur.append((x, z))
        else:
            if len(cur) >= 2:
                segs.append(cur)
            cur = []
    if len(cur) >= 2:
        segs.append(cur)
    return segs


def point_in_poly(x: float, z: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, zi = poly[i]
        xj, zj = poly[j]
        if ((zi > z) != (zj > z)) and (x < (xj - xi) * (z - zi) / ((zj - zi) or 1e-12) + xi):
            inside = not inside
        j = i
    return inside


def parse_kst_color(tags: dict[str, str]) -> str:
    osmc = tags.get("osmc:symbol", "").lower()
    colour = tags.get("colour", "").lower()
    for c in ("green", "red", "blue", "yellow"):
        if osmc.startswith(c + ":") or colour == c:
            return c
    if "zelen" in tags.get("name", "").lower():
        return "green"
    if "červen" in tags.get("name", "").lower() or "magistr" in tags.get("name", "").lower():
        return "red"
    if "žlt" in tags.get("name", "").lower():
        return "yellow"
    if "modr" in tags.get("name", "").lower():
        return "blue"
    return "green"


def simplify_poly(pts: list[tuple[float, float]], min_dist: float = 4.0) -> list[tuple[float, float]]:
    if len(pts) <= 6:
        return pts
    out = [pts[0]]
    for p in pts[1:-1]:
        if math.hypot(p[0] - out[-1][0], p[1] - out[-1][1]) >= min_dist:
            out.append(p)
    if math.hypot(pts[-1][0] - out[-1][0], pts[-1][1] - out[-1][1]) >= 1.5:
        out.append(pts[-1])
    return out


def extract_osm_features(osm: dict[str, Any], asl: array.array) -> dict[str, Any]:
    nodes: dict[int, tuple[float, float, dict[str, str]]] = {}
    ways: dict[int, dict[str, Any]] = {}
    rels: list[dict[str, Any]] = []

    for el in osm.get("elements", []):
        t = el.get("type")
        if t == "node":
            nodes[el["id"]] = (el["lat"], el["lon"], el.get("tags", {}))
        elif t == "way":
            ways[el["id"]] = el
        elif t == "relation":
            rels.append(el)

    def node_world(nid: int) -> tuple[float, float] | None:
        nd = nodes.get(nid)
        if nd is None:
            return None
        return latlon_to_world(nd[0], nd[1])

    # 1. Hiking route relations
    trails: list[dict[str, Any]] = []
    seen_way_ids: set[int] = set()
    green_main_chain: list[tuple[float, float]] = []
    yellow_vv_chain: list[tuple[float, float]] = []

    for rel in rels:
        tags = rel.get("tags", {})
        if tags.get("route") != "hiking":
            continue
        rid = rel["id"]
        name = tags.get("name", f"KST Trasa {rid}")
        color = parse_kst_color(tags)
        member_ways = []
        for m in rel.get("members", []):
            if m.get("type") == "way" and m.get("ref") in ways:
                w = ways[m["ref"]]
                nds = w.get("nodes", [])
                if len(nds) >= 2:
                    member_ways.append(nds)
                    seen_way_ids.add(m["ref"])
        if not member_ways:
            continue
        for c_idx, ch in enumerate(chain_ways(member_ways)):
            wpts = [p for nid in ch if (p := node_world(nid)) is not None]
            for s_idx, seg in enumerate(clip_polyline_to_world(wpts)):
                resamp = resample_polyline(seg, 11.0)
                if len(resamp) < 3:
                    continue
                trails.append(
                    {
                        "id": f"kst_{rid}_{c_idx}_{s_idx}",
                        "name": name,
                        "color": color,
                        "surface": "dirt",
                        "points": resamp,
                    }
                )
                # Track Velická dolina green & Východná Vysoká yellow chains for ferrata extraction
                if color == "green" and len(seg) > len(green_main_chain):
                    # Verify it passes near Sliezsky dom
                    if any(math.hypot(p[0] - 48.0, p[1] + 649.0) < 250.0 for p in seg):
                        green_main_chain = seg
                elif color == "yellow":
                    vv_x, vv_z = latlon_to_world(
                        KEY_LANDMARKS_WGS84["vychodna_vysoka"]["lat"],
                        KEY_LANDMARKS_WGS84["vychodna_vysoka"]["lon"],
                    )
                    if any(math.hypot(p[0] - vv_x, p[1] - vv_z) < 180.0 for p in seg) and len(seg) > len(yellow_vv_chain):
                        yellow_vv_chain = seg

    # 2. Asphalt service road Tatranská Polianka -> Sliezsky dom (not already tagged as dirt trail only)
    road_ways = []
    for wid, w in ways.items():
        wt = w.get("tags", {})
        hw = wt.get("highway", "")
        if hw in ("service", "track", "unclassified"):
            name_l = wt.get("name", "").lower()
            surf = wt.get("surface", "").lower()
            if "sliezsk" in name_l or surf in ("asphalt", "paved") or hw == "service":
                nds = w.get("nodes", [])
                if len(nds) >= 2:
                    # Filter to main Polianka-Sliezsky corridor
                    wpts = [p for nid in nds if (p := node_world(nid)) is not None]
                    if wpts and any(p[0] > -250 and p[0] < 2400 and p[1] > -850 and p[1] < 3100 for p in wpts):
                        road_ways.append(nds)
    for r_idx, ch in enumerate(chain_ways(road_ways)):
        wpts = [p for nid in ch if (p := node_world(nid)) is not None]
        if len(wpts) < 4:
            continue
        # Estimate total length
        tot_len = sum(math.hypot(wpts[i][0] - wpts[i - 1][0], wpts[i][1] - wpts[i - 1][1]) for i in range(1, len(wpts)))
        if tot_len < 120.0:
            continue
        for s_idx, seg in enumerate(clip_polyline_to_world(wpts)):
            resamp = resample_polyline(seg, 12.0)
            if len(resamp) >= 3:
                trails.append(
                    {
                        "id": f"road_{r_idx}_{s_idx}",
                        "name": "Cesta na Sliezsky dom",
                        "color": "asphalt",
                        "surface": "asphalt",
                        "points": resamp,
                    }
                )

    # 3. Water bodies (Velické pleso, Dlhé pleso, smaller tarns)
    vp_x, vp_z = latlon_to_world(KEY_LANDMARKS_WGS84["velicke_pleso"]["lat"], KEY_LANDMARKS_WGS84["velicke_pleso"]["lon"])
    dp_x, dp_z = latlon_to_world(KEY_LANDMARKS_WGS84["dlhe_pleso"]["lat"], KEY_LANDMARKS_WGS84["dlhe_pleso"]["lon"])

    water_bodies: list[dict[str, Any]] = []
    for wid, w in ways.items():
        wt = w.get("tags", {})
        if wt.get("natural") != "water":
            continue
        nds = w.get("nodes", [])
        if len(nds) < 4:
            continue
        if nds[0] == nds[-1]:
            nds = nds[:-1]
        poly = [p for nid in nds if (p := node_world(nid)) is not None]
        if len(poly) < 4:
            continue
        cx = sum(p[0] for p in poly) / len(poly)
        cz = sum(p[1] for p in poly) / len(poly)
        if abs(cx) > PLAY_LIMIT - 200 or abs(cz) > PLAY_LIMIT - 200:
            continue
        # Only keep tarns near Velická dolina (within ~1.2 km of Velické or Dlhé pleso, or named Velické/Dlhé/Kvetnic)
        wname = wt.get("name", "")
        d_vp = math.hypot(cx - vp_x, cz - vp_z)
        d_dp = math.hypot(cx - dp_x, cz - dp_z)
        if d_vp > 1100 and d_dp > 1100 and not any(k in wname.lower() for k in ("velick", "dlh", "kvetnic")):
            continue
        if "dlh" in wname.lower() and d_dp > 300:
            # Skip Dlhé pleso in neighboring valley if outside Velická dolina
            continue
        rad = max(math.hypot(p[0] - cx, p[1] - cz) for p in poly)
        if rad < 10.0:
            continue
        poly_s = simplify_poly(poly, 4.0)
        # Water surface elevation from rim median (robust against bank slope)
        rim_hs = sorted(sample_dem_asl(asl, p[0], p[1]) for p in poly_s)
        # Slightly below rim 25th percentile to match LiDAR flat water sheet
        wy_ellip = rim_hs[len(rim_hs) // 3]
        wy_asl = wy_ellip - GEOID_CORRECTION_M
        if "velick" in wname.lower() or d_vp < 90:
            wname = wname or "Velické pleso"
        elif "dlh" in wname.lower() or d_dp < 90:
            wname = wname or "Dlhé pleso"
        else:
            wname = wname or f"Pleso {len(water_bodies) + 1}"
        water_bodies.append(
            {
                "id": f"tarn_{wid}",
                "name": wname,
                "center": [round(cx, 2), round(cz, 2)],
                "radius": round(rad, 2),
                "water_y": round(wy_ellip - ELEVATION_OFFSET_M, 2),
                "elev_asl": round(wy_asl, 1),
                "polygon": [[round(p[0], 2), round(p[1], 2)] for p in poly_s],
            }
        )

    # Sort so largest/primary tarns come first (Velické, Dlhé, Kvetnicové)
    water_bodies.sort(key=lambda wb: wb["radius"], reverse=True)
    print(f"[OSM] Found {len(water_bodies)} tarns: {[ (w['name'], w['elev_asl'], w['radius']) for w in water_bodies[:5] ]}", flush=True)

    # Carve gentle bathymetry inside each tarn polygon (since LiDAR measures flat water surface)
    carved_px = 0
    for wb in water_bodies:
        poly = [(p[0], p[1]) for p in wb["polygon"]]
        cx, cz = wb["center"]
        rad = wb["radius"]
        wy_ellip = wb["elev_asl"] + GEOID_CORRECTION_M
        max_depth = min(4.2, max(1.6, rad * 0.045))
        ox0 = max(0, int(math.floor((cx - rad - 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        ox1 = min(DEM_SIZE - 1, int(math.ceil((cx + rad + 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        oz0 = max(0, int(math.floor((cz - rad - 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        oz1 = min(DEM_SIZE - 1, int(math.ceil((cz + rad + 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        # Compute min distance to polygon edges for smooth shore bowl
        edges = list(zip(poly, poly[1:] + poly[:1]))
        for oz in range(oz0, oz1 + 1):
            wz = -HALF_WORLD + oz * VERTEX_SPACING
            ro = oz * DEM_SIZE
            for ox in range(ox0, ox1 + 1):
                wx = -HALF_WORLD + ox * VERTEX_SPACING
                if not point_in_poly(wx, wz, poly):
                    continue
                min_d = 9999.0
                for (ax, az), (bx, bz) in edges:
                    vx, vz = bx - ax, bz - az
                    l2 = vx * vx + vz * vz
                    t = 0.0 if l2 < 1e-6 else max(0.0, min(1.0, ((wx - ax) * vx + (wz - az) * vz) / l2))
                    d = math.hypot(wx - (ax + vx * t), wz - (az + vz * t))
                    if d < min_d:
                        min_d = d
                depth_t = min(1.0, min_d / max(6.0, rad * 0.35))
                target_h = wy_ellip - max_depth * (depth_t * depth_t * (3.0 - 2.0 * depth_t)) - 0.35
                cur = asl[ro + ox]
                if target_h < cur:
                    asl[ro + ox] = target_h
                    carved_px += 1
    print(f"[DEM] Carved {carved_px} bathymetry pixels inside {len(water_bodies)} tarns", flush=True)

    # 4. Waterfall (Velický vodopád)
    wf_x, wf_z = latlon_to_world(
        KEY_LANDMARKS_WGS84["velicky_vodopad"]["lat"],
        KEY_LANDMARKS_WGS84["velicky_vodopad"]["lon"],
    )
    for nid, (lat, lon, tags) in nodes.items():
        if tags.get("waterway") == "waterfall" and "velick" in tags.get("name", "").lower():
            wf_x, wf_z = latlon_to_world(lat, lon)
            break
    wf_bot_h = sample_dem_asl(asl, wf_x, wf_z) - ELEVATION_OFFSET_M
    # Find steepest uphill lip within ~45 m north-northwest
    best_top = (wf_x - 8.0, wf_bot_h + 15.0, wf_z - 22.0)
    best_h = wf_bot_h
    for dz in range(-55, -10, 5):
        for dx in range(-30, 31, 5):
            ch = sample_dem_asl(asl, wf_x + dx, wf_z + dz) - ELEVATION_OFFSET_M
            if ch > best_h:
                best_h = ch
                best_top = (wf_x + dx, ch, wf_z + dz)
    waterfalls = [
        {
            "id": "velicky_vodopad",
            "name": "Velický vodopád",
            "top": [round(best_top[0], 2), round(best_top[1], 2), round(best_top[2], 2)],
            "bottom": [round(wf_x, 2), round(wf_bot_h, 2), round(wf_z, 2)],
            "width": 7.5,
        }
    ]

    # 5. Streams (Velický potok)
    streams = []
    for wid, w in ways.items():
        wt = w.get("tags", {})
        if wt.get("waterway") == "stream" and "velick" in wt.get("name", "").lower():
            wpts = [p for nid in w.get("nodes", []) if (p := node_world(nid)) is not None]
            for seg in clip_polyline_to_world(wpts):
                res = resample_polyline(seg, 15.0)
                if len(res) >= 3:
                    streams.append({"name": wt.get("name", "Velický potok"), "points": res})

    # 6. Guideposts
    guideposts = []
    for nid, (lat, lon, tags) in nodes.items():
        if tags.get("information") == "guidepost":
            gx, gz = latlon_to_world(lat, lon)
            if abs(gx) <= PLAY_LIMIT and abs(gz) <= PLAY_LIMIT:
                gh = sample_dem_asl(asl, gx, gz)
                guideposts.append(
                    {
                        "name": tags.get("name", "Rázcestník"),
                        "ele": tags.get("ele", f"{int(round(gh))} m"),
                        "x": round(gx, 2),
                        "z": round(gz, 2),
                    }
                )

    # 7. Ferrata / iron chains on Poľský hrebeň (from green trail in [2100..2205 m] ASL)
    ferratas: list[dict[str, Any]] = []
    ph_x, ph_z = latlon_to_world(
        KEY_LANDMARKS_WGS84["polsky_hreben"]["lat"],
        KEY_LANDMARKS_WGS84["polsky_hreben"]["lon"],
    )
    if green_main_chain:
        chain_pts: list[list[float]] = []
        for wx, wz in green_main_chain:
            h_asl = sample_dem_asl(asl, wx, wz) - GEOID_CORRECTION_M
            if 2095.0 <= h_asl <= 2205.0 and math.hypot(wx - ph_x, wz - ph_z) < 260.0:
                chain_pts.append([round(wx, 2), round(wz, 2)])
        # Ensure ascending order toward Poľský hrebeň
        if len(chain_pts) >= 2:
            if sample_dem_asl(asl, chain_pts[0][0], chain_pts[0][1]) > sample_dem_asl(asl, chain_pts[-1][0], chain_pts[-1][1]):
                chain_pts.reverse()
            # Keep clean spaced subset (~6-10m)
            spaced = resample_polyline([(p[0], p[1]) for p in chain_pts], 8.0)
            if len(spaced) >= 3:
                ferratas.append(
                    {
                        "id": "polsky_hreben_chains",
                        "name": "Poľský hrebeň — reťaze",
                        "grade": "B",
                        "style": "chains",
                        "summit_cross": False,
                        "points": spaced,
                    }
                )
    if not ferratas:
        # Fallback short chain line descending south from Poľský hrebeň
        ferratas.append(
            {
                "id": "polsky_hreben_chains",
                "name": "Poľský hrebeň — reťaze",
                "grade": "B",
                "style": "chains",
                "summit_cross": False,
                "points": [
                    [round(ph_x + 42.0, 2), round(ph_z + 105.0, 2)],
                    [round(ph_x + 28.0, 2), round(ph_z + 68.0, 2)],
                    [round(ph_x + 12.0, 2), round(ph_z + 32.0, 2)],
                    [round(ph_x, 2), round(ph_z, 2)],
                ],
            }
        )

    # 8. Curated landmarks with true DEM orthometric (ASL) elevations
    lm_coords: dict[str, tuple[float, float]] = {}
    for key, spec in KEY_LANDMARKS_WGS84.items():
        lx, lz = latlon_to_world(spec["lat"], spec["lon"])
        lm_coords[key] = (lx, lz)

    # Snap magistrala_east & magistrala_west onto the actual red trail OSM vertices
    red_pts = [p for t in trails if t["color"] == "red" for p in t["points"]]
    for mk, side_fn in (
        ("magistrala_east", lambda p: p[0] > 400 and p[0] < 1000 and p[1] > -900 and p[1] < 200),
        ("magistrala_west", lambda p: p[0] < -400 and p[0] > -1200 and p[1] > -600 and p[1] < 600),
    ):
        cands = [p for p in red_pts if side_fn(p)]
        if cands:
            target_x, target_z = lm_coords[mk]
            best = min(cands, key=lambda p: math.hypot(p[0] - target_x, p[1] - target_z))
            lm_coords[mk] = (best[0], best[1])

    landmarks = []
    for key, spec in KEY_LANDMARKS_WGS84.items():
        lx, lz = lm_coords[key]
        look_x, look_z = lm_coords[spec["look_key"]]
        h_asl = sample_dem_asl(asl, lx, lz) - GEOID_CORRECTION_M
        landmarks.append(
            {
                "id": key,
                "name": spec["name"],
                "subtitle": spec["subtitle"],
                "category": spec["category"],
                "x": round(lx, 2),
                "z": round(lz, 2),
                "elev_asl": round(h_asl, 1),
                "ele_ref": spec["ele_ref"],
                "look_at": [round(look_x, 2), round(look_z, 2)],
            }
        )

    # 9. Real buildings (Sliezsky dom mountain hotel & Tatranská Polianka trailhead)
    sd_x, sd_z = lm_coords["sliezsky_dom"]
    vp_x, vp_z = lm_coords["velicke_pleso"]
    sd_yaw = math.atan2(vp_x - sd_x, vp_z - sd_z)
    tp_x, tp_z = lm_coords["polianka"]
    tp_yaw = math.atan2(sd_x - tp_x, sd_z - tp_z)
    buildings = [
        {
            "type": "sliezsky_dom",
            "name": "Horský hotel Sliezsky dom",
            "x": round(sd_x, 2),
            "z": round(sd_z, 2),
            "yaw": round(sd_yaw, 4),
        },
        {
            "type": "trailhead",
            "name": "Tatranská Polianka",
            "x": round(tp_x, 2),
            "z": round(tp_z, 2),
            "yaw": round(tp_yaw, 4),
        },
    ]

    return {
        "trails": trails,
        "ferratas": ferratas,
        "water_bodies": water_bodies,
        "waterfalls": waterfalls,
        "streams": streams,
        "landmarks": landmarks,
        "guideposts": guideposts,
        "buildings": buildings,
    }


def main() -> int:
    # Quick projection self-check against known Sliezsky dom UTM 34N coords
    sd_e, sd_n = latlon_to_utm34n(49.1560871, 20.1571956)
    print(f"[PROJ] Sliezsky dom UTM34N = ({sd_e:.1f}, {sd_n:.1f}) [expected ~(438548.3, 5445149.4)]", flush=True)
    if abs(sd_e - 438548.3) > 2.0 or abs(sd_n - 5445149.4) > 2.0:
        print("ERROR: UTM projection mismatch!", file=sys.stderr)
        return 1

    asl, real_min, real_max = build_dem()
    osm = fetch_overpass()
    feat = extract_osm_features(osm, asl)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    world_y = array.array("f", (v - ELEVATION_OFFSET_M for v in asl))
    # Ensure little-endian float32 output
    if sys.byteorder != "little":
        world_y.byteswap()
    OUT_R32.write_bytes(world_y.tobytes())

    out_json = {
        "meta": {
            "region_name": "Velická dolina — Vysoké Tatry (1:1 DMR 5.0 + OSM)",
            "source_dem": "ÚGKK SR DMR 5.0 (CC BY 4.0)",
            "source_osm": "OpenStreetMap contributors (ODbL)",
            "crs": "EPSG:3046",
            "dem_size": DEM_SIZE,
            "vertex_spacing": VERTEX_SPACING,
            "world_size": WORLD_SIZE,
            "half_world": HALF_WORLD,
            "play_limit": PLAY_LIMIT,
            "elevation_offset_m": ELEVATION_OFFSET_M - GEOID_CORRECTION_M,
            "e0": E0,
            "n0": N0,
            "real_min_m": round(real_min - GEOID_CORRECTION_M, 1),
            "real_max_m": round(real_max - GEOID_CORRECTION_M, 1),
        },
        **feat,
    }
    OUT_JSON.write_text(json.dumps(out_json, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print("\n=== SANITY CHECK (DEM vs reference ASL) ===")
    for lm in feat["landmarks"]:
        diff = lm["elev_asl"] - lm["ele_ref"]
        print(
            f"  {lm['id']:16s} x={lm['x']:8.1f} z={lm['z']:8.1f}  "
            f"dem={lm['elev_asl']:6.1f}m  ref={lm['ele_ref']:4d}m  (delta={diff:+.1f}m)"
        )
    print(
        f"\nWrote {OUT_R32.name} ({OUT_R32.stat().st_size:,} bytes) and "
        f"{OUT_JSON.name} ({OUT_JSON.stat().st_size:,} bytes)"
    )
    print(
        f"Trails: {len(feat['trails'])}, Ferratas: {len(feat['ferratas'])}, "
        f"Tarns: {len(feat['water_bodies'])}, Guideposts: {len(feat['guideposts'])}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
