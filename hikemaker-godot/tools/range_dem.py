"""Elevation of a whole mountain range as 1024 x 1024 tiles (used by build_range_map.py, standard library only).

Slovakia: ÚGKK SR DMR 5.0 (1 m LiDAR, CC BY 4.0), averaged to the vertex spacing of the map.
Abroad and around the map: AWS Terrain Tiles (Terrarium), good enough for a view.
"""

from __future__ import annotations

import array
import concurrent.futures
import math
import os
import struct
import sys
import time
import urllib.request
import zlib
from pathlib import Path

import build_tatry_route as btr

TILE_N = 1024  # vertices per tile side, one Terrain3D region
SRC_SPAN = btr.TILE_SPAN  # metres per downloaded 1 m tile
SRC_MARGIN = btr.TILE_MARGIN
TERRARIUM_URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
CACHE_DIR = Path(os.environ.get("HIKEMAKER_CACHE", Path.home() / ".cache" / "hikemaker"))  # about 1.5 GB per range
NAN = float("nan")


class Grid:
    """Map rectangle in UTM 34N metres. Row 0 is the north edge, as in the game (z grows to the south)."""

    def __init__(self, e_min: float, n_min: float, tiles_x: int, tiles_z: int, spacing: float) -> None:
        self.e_min, self.n_min, self.tiles_x, self.tiles_z, self.spacing = e_min, n_min, tiles_x, tiles_z, spacing
        self.w, self.h = tiles_x * TILE_N, tiles_z * TILE_N
        self.size_x, self.size_z = self.w * spacing, self.h * spacing
        self.n_max = n_min + self.size_z
        self.e0, self.n0 = e_min + self.size_x * 0.5, n_min + self.size_z * 0.5

    def to_world(self, e: float, n: float) -> tuple[float, float]:
        return e - self.e0, self.n0 - n


def source_jobs(grid: Grid, inside) -> list[tuple[int, int]]:
    """1 m source tiles that touch the country; inside(e, n) tells whether a point lies in it."""
    jobs = []
    for iz in range(math.ceil(grid.size_z / SRC_SPAN)):
        for ix in range(math.ceil(grid.size_x / SRC_SPAN)):
            e, n = grid.e_min + ix * SRC_SPAN, grid.n_min + iz * SRC_SPAN
            if any(inside(e + a * 128.0, n + b * 128.0) for a in range(-1, 10) for b in range(-1, 10)):
                jobs.append((ix, iz))
    return jobs


def download_sources(grid: Grid, jobs: list[tuple[int, int]]) -> dict[tuple[int, int], Path]:
    btr.CACHE_DIR = CACHE_DIR
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    t0 = time.monotonic()
    out: dict[tuple[int, int], Path] = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
        for ix, iz, path in ex.map(lambda j: btr.download_tile(grid.e_min, grid.n_min, j[0], j[1], False), jobs):
            out[(ix, iz)] = path
            if len(out) % 25 == 0 or len(out) == len(jobs):
                print(f"  [DEM] {len(out)}/{len(jobs)} source tiles ({time.monotonic() - t0:.0f} s)", flush=True)
    return out


def _window(at: float, half: int) -> tuple[int, list[float]]:
    """First pixel and weights of the 1 m pixels within `half` metres of a vertex, whole or half metres from the tile's edge."""
    first = math.floor(at - half + 0.01)
    if abs(at - round(at)) < 0.01:
        return first, [0.5 / half] * (2 * half)
    return first, [0.25 / half, *[0.5 / half] * (2 * half - 1), 0.25 / half]


def _resample_source(job: tuple[str, float, float, float, float, int, int]) -> tuple[int, int, int, bytes]:
    """Vertices of one 1 m tile as (first column, first row, columns, float32 heights); each averages a square of pixels."""
    path, e_min, n_max, e_lo, n_lo, w, h = job
    s = _resample_source.spacing
    half = 2 if s >= 4.0 else 1  # a fine map keeps the narrow gorges sharp
    tif = btr.GeoTIFFFloat32(Path(path))
    rows = tif.rows()
    c0, c1 = math.ceil((e_lo - e_min) / s), min(w - 1, math.ceil((e_lo + SRC_SPAN - e_min) / s) - 1)
    r0, r1 = max(0, math.ceil((n_max - n_lo - SRC_SPAN) / s)), min(h - 1, math.ceil((n_max - n_lo) / s) - 1)
    cols = [_window(e_min + c * s - tif.origin_e, half) for c in range(c0, c1 + 1)]
    out = array.array("f")
    for r in range(r0, r1 + 1):
        top, wy = _window(tif.origin_n - (n_max - r * s), half)
        band = rows[top : top + len(wy)]
        mixed = [sum(v * k for v, k in zip(column, wy)) for column in zip(*band)]
        low, high = [min(column) for column in zip(*band)], [max(column) for column in zip(*band)]
        for left, wx in cols:
            n = len(wx)
            ok = min(low[left : left + n]) > 300.0 and max(high[left : left + n]) < 2800.0
            out.append(sum(v * k for v, k in zip(mixed[left : left + n], wx)) if ok else NAN)
    return c0, r0, c1 - c0 + 1, out.tobytes()


def _init_worker(spacing: float) -> None:
    _resample_source.spacing = spacing


def resample(grid: Grid, sources: dict[tuple[int, int], Path]) -> array.array:
    """Ellipsoidal heights of the whole grid, NaN where the country has no data."""
    dem = array.array("f", [NAN]) * (grid.w * grid.h)
    jobs = [(str(p), grid.e_min, grid.n_max, grid.e_min + ix * SRC_SPAN, grid.n_min + iz * SRC_SPAN, grid.w, grid.h) for (ix, iz), p in sources.items()]
    with concurrent.futures.ProcessPoolExecutor(max_workers=max(1, (os.cpu_count() or 2) // 2), initializer=_init_worker, initargs=(grid.spacing,)) as ex:
        for c0, r0, n, raw in ex.map(_resample_source, jobs, chunksize=4):
            vals = array.array("f")
            vals.frombytes(raw)
            for k in range(len(vals) // n):
                at = (r0 + k) * grid.w + c0
                dem[at : at + n] = vals[k * n : (k + 1) * n]
    return dem


# --- AWS Terrain Tiles -------------------------------------------------------------------------------------------


def _png_rgb(data: bytes) -> tuple[int, int, bytearray]:
    pos, idat, w, h, kind = 8, bytearray(), 0, 0, 2
    while pos < len(data):
        size, tag = struct.unpack(">I4s", data[pos : pos + 8])
        chunk = data[pos + 8 : pos + 8 + size]
        if tag == b"IHDR":
            w, h, _, kind = struct.unpack(">IIBB", chunk[:10])
        elif tag == b"IDAT":
            idat += chunk
        pos += 12 + size
    bpp = {2: 3, 6: 4}[kind]
    raw, stride, out, prev = zlib.decompress(bytes(idat)), w * bpp, bytearray(), bytearray(w * bpp)
    for y in range(h):
        f, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        prev = line
        out += line if bpp == 3 else bytes(v for i, v in enumerate(line) if i % 4 != 3)
    return w, h, out


def utm34n_to_latlon(e: float, n: float) -> tuple[float, float]:
    """Inverse of btr.latlon_to_utm34n by a few Newton steps; accurate to centimetres."""
    lat, lon = n / 111132.0, 21.0 + (e - 500000.0) / (111320.0 * math.cos(math.radians(n / 111132.0)))
    for _ in range(4):
        e1, n1 = btr.latlon_to_utm34n(lat, lon)
        lat += (n - n1) / 111200.0
        lon += (e - e1) / (111320.0 * math.cos(math.radians(lat)))
    return lat, lon


class Terrarium:
    """World elevation above sea level, about 25 m per pixel at zoom 12."""

    def __init__(self, zoom: int) -> None:
        self.zoom, self.n = zoom, 2**zoom * 256
        self._tiles: dict[tuple[int, int], array.array] = {}

    def _tile(self, tx: int, ty: int) -> array.array:
        if (tx, ty) not in self._tiles:
            path = CACHE_DIR / f"terrarium_{self.zoom}_{tx}_{ty}.png"
            if not path.exists():
                req = urllib.request.Request(TERRARIUM_URL.format(z=self.zoom, x=tx, y=ty), headers={"User-Agent": "trail-map-builder/1.0"})
                path.write_bytes(urllib.request.urlopen(req, timeout=60).read())
            _, _, rgb = _png_rgb(path.read_bytes())
            self._tiles[(tx, ty)] = array.array("f", (rgb[i] * 256.0 + rgb[i + 1] + rgb[i + 2] / 256.0 - 32768.0 for i in range(0, len(rgb), 3)))
        return self._tiles[(tx, ty)]

    def _px(self, x: int, y: int) -> float:
        return self._tile(x >> 8, y >> 8)[(y & 255) * 256 + (x & 255)]

    def pixel_pos(self, lat: float, lon: float) -> tuple[float, float]:
        y = (1.0 - math.asinh(math.tan(math.radians(lat))) / math.pi) * 0.5
        return (lon + 180.0) / 360.0 * self.n - 0.5, y * self.n - 0.5

    def at_px(self, x: float, y: float) -> float:
        xi, yi = int(x), int(y)
        fx, fy = x - xi, y - yi
        top = self._px(xi, yi) * (1 - fx) + self._px(xi + 1, yi) * fx
        return top * (1 - fy) + (self._px(xi, yi + 1) * (1 - fx) + self._px(xi + 1, yi + 1) * fx) * fy


class PixelMap:
    """Fast UTM -> Terrarium pixel lookup: exact every `step` metres, linear in between."""

    def __init__(self, src: Terrarium, e0: float, n0: float, e1: float, n1: float, step: float = 2560.0) -> None:
        self.src, self.e0, self.n0, self.step = src, e0, n0, step
        self.nx, self.ny = math.ceil((e1 - e0) / step) + 2, math.ceil((n1 - n0) / step) + 2
        self.p = [[src.pixel_pos(*utm34n_to_latlon(e0 + i * step, n0 + j * step)) for i in range(self.nx)] for j in range(self.ny)]

    def height(self, e: float, n: float) -> float:
        u, v = (e - self.e0) / self.step, (n - self.n0) / self.step
        i, j = min(self.nx - 2, max(0, int(u))), min(self.ny - 2, max(0, int(v)))
        u, v = u - i, v - j
        (ax, ay), (bx, by), (cx, cy), (dx, dy) = self.p[j][i], self.p[j][i + 1], self.p[j + 1][i], self.p[j + 1][i + 1]
        x = (ax * (1 - u) + bx * u) * (1 - v) + (cx * (1 - u) + dx * u) * v
        y = (ay * (1 - u) + by * u) * (1 - v) + (cy * (1 - u) + dy * u) * v
        return self.src.at_px(x, y)


def fill_abroad(grid: Grid, dem: array.array, geoid: float) -> int:
    """Fill the vertices without LiDAR data. The step along the seam fades out within about 600 m."""
    pix = PixelMap(Terrarium(12), grid.e_min - 200, grid.n_min - 200, grid.e_min + grid.size_x + 200, grid.n_max + 200)
    w, h, s, c = grid.w, grid.h, grid.spacing, 8  # correction cells of 8 x 8 vertices
    cw, ch = w // c + 1, h // c + 1
    known: dict[int, float] = {}
    holes: set[int] = set()
    for cz in range(ch):
        for cx in range(cw):
            x, z = min(w - 1, cx * c), min(h - 1, cz * c)
            v = dem[z * w + x]
            if v == v:
                known[cz * cw + cx] = v - geoid - pix.height(grid.e_min + x * s, grid.n_max - z * s)
            else:
                holes.add(cz * cw + cx)
    corr = [0.0] * (cw * ch)
    for k, v in known.items():
        corr[k] = v
    front = {k + d for k in known for d in (-1, 1, -cw, cw) if k + d in holes}
    fade = math.exp(-c * s / 200.0)
    done = set(known)
    while front:
        new = {}
        for k in front:
            near = [corr[k + dx + dz * cw] for dz in (-1, 0, 1) for dx in (-1, 0, 1) if (k + dx + dz * cw) in done]
            new[k] = sum(near) / len(near) * fade
        for k, v in new.items():
            corr[k] = v
        done.update(new)
        holes.difference_update(new)
        front = {k + d for k in new for d in (-1, 1, -cw, cw) if k + d in holes}
    filled = 0
    for z in range(h):
        n, row = grid.n_max - z * s, z * w
        gz, tz = z // c, (z % c) / c
        for x in range(w):
            v = dem[row + x]
            if v != v:
                gx, tx = x // c, (x % c) / c
                k = gz * cw + gx
                d = (corr[k] * (1 - tx) + corr[k + 1] * tx) * (1 - tz) + (corr[k + cw] * (1 - tx) + corr[k + cw + 1] * tx) * tz
                dem[row + x] = pix.height(grid.e_min + x * s, n) + geoid + d
                filled += 1
    return filled


def horizon(grid: Grid, zoom: int, step: float, cells_x: int, cells_z: int) -> array.array:
    """Heights above sea level on a coarse grid centred on the map, (cells_z + 1) rows of (cells_x + 1)."""
    e0, n0 = grid.e0 - cells_x * step * 0.5, grid.n0 + cells_z * step * 0.5
    pix = PixelMap(Terrarium(zoom), e0 - 500, n0 - cells_z * step - 500, e0 + cells_x * step + 500, n0 + 500, 5120.0)
    return array.array("f", (pix.height(e0 + x * step, n0 - z * step) for z in range(cells_z + 1) for x in range(cells_x + 1)))


def join_rings(near: array.array, near_cells: tuple[int, int], near_step: float, far: array.array, far_cells: tuple[int, int], far_step: float) -> None:
    """Put the outer vertices of the near ring on the edges of the far one, so that no gap shows between them."""
    k, w, fw = int(far_step / near_step), near_cells[0] + 1, far_cells[0] + 1
    ox, oz = (far_cells[0] - near_cells[0] // k) // 2, (far_cells[1] - near_cells[1] // k) // 2
    for z in range(near_cells[1] + 1):
        for x in range(w):
            if x in (0, near_cells[0]) or z in (0, near_cells[1]):
                at, tx, tz = (oz + z // k) * fw + ox + x // k, x % k / k, z % k / k
                a = far[at] * (1 - tx) + far[at + 1] * tx
                b = far[at + fw] * (1 - tx) + far[at + fw + 1] * tx
                near[z * w + x] = a * (1 - tz) + b * tz


# --- Output ------------------------------------------------------------------------------------------------------

QUANT = 0.05  # metres per step of the stored 16-bit heights


def pack_u16(values: list[int], width: int) -> bytes:
    """Differences between neighbours, low and high bytes apart, deflated. RangeTerrain.unpack in the game reads it."""
    delta = array.array("H", ((v - (values[i - 1] if i % width else (values[i - width] if i else 0))) & 0xFFFF for i, v in enumerate(values)))
    if sys.byteorder != "little":
        delta.byteswap()
    raw = delta.tobytes()
    return zlib.compress(raw[0::2] + raw[1::2], 9)


def _pack_tile(job: tuple[bytes, float]) -> bytes:
    vals = array.array("f")
    vals.frombytes(job[0])
    return pack_u16([min(65535, max(0, int((v - job[1]) / QUANT + 0.5))) for v in vals], TILE_N)


def write_horizon(grid: Grid, out_dir: Path) -> list[dict]:
    """Land around the map as two rings: 80 m cells up to 10 km from its edge, 160 m cells up to 40 km. Returns their description."""
    steps = (80.0, 160.0)
    cells = [(int((grid.size_x + 2 * reach) / step), int((grid.size_z + 2 * reach) / step)) for reach, step in zip((10240.0, 40960.0), steps)]
    vals = [horizon(grid, 11, step, *n) for step, n in zip(steps, cells)]
    join_rings(vals[0], cells[0], steps[0], vals[1], cells[1], steps[1])
    # What lies under the finer land is not stored, but for one row that the slopes along the edge need
    for ring, n, step, hole in zip(vals, cells, steps, ((grid.size_x, grid.size_z), (cells[0][0] * steps[0], cells[0][1] * steps[0]))):
        inside = [round((n[i] - hole[i] / step) / 2) for i in (0, 1)]
        for z in range(inside[1] + 2, n[1] - inside[1] - 1):
            for x in range(inside[0] + 2, n[0] - inside[0] - 1):
                ring[z * (n[0] + 1) + x] = 0.0
    rings = []
    for i, ring in enumerate(vals):
        (out_dir / f"horizon_{i}.bin").write_bytes(pack_u16([max(0, int(v * 10.0 + 0.5)) for v in ring], cells[i][0] + 1))
        rings.append({"file": f"horizon_{i}.bin", "step": steps[i], "cells": list(cells[i])})
    return rings


def write_tiles(grid: Grid, dem: array.array, base: float, out_dir: Path) -> int:
    """base is the stored zero level; returns the number of bytes written."""
    def tile(tx: int, tz: int) -> bytes:
        part = array.array("f")
        for r in range(TILE_N):
            at = (tz * TILE_N + r) * grid.w + tx * TILE_N
            part.extend(dem[at : at + TILE_N])
        return part.tobytes()

    keys = [(tx, tz) for tz in range(grid.tiles_z) for tx in range(grid.tiles_x)]
    total = 0
    with concurrent.futures.ProcessPoolExecutor(max_workers=8) as ex:
        for (tx, tz), data in zip(keys, ex.map(_pack_tile, ((tile(*k), base) for k in keys))):
            (out_dir / f"dem_{tx}_{tz}.bin").write_bytes(data)
            total += len(data)
    return total
