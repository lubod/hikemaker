#!/usr/bin/env python3
"""Builds app/src/main/assets/places.tsv: the names the app writes over the camera picture.

Usage: build_places.py

Summits come from OpenStreetMap for the whole land the height data reach to, up to 40 km around the maps.
Passes, huts, tarns and sights come from the maps of the game (hikemaker-godot/assets/terrain/<map>/map.json)
and from the land that only the app has (land/<area>/map.json, made by build_land.py).
Each place is put on the highest point of the terrain beside it, so that its own summit does not hide it in the app.

Columns: category, name, easting, northing (EPSG:3046), height above sea level of the terrain, height to show (may be empty),
kilometres to the nearest higher summit (only summits; says how important one is), note (may be empty).
"""

from __future__ import annotations

import array
import json
import math
import re
import sys
import time
import urllib.parse
import urllib.request
import zlib
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TERRAIN = ROOT / "hikemaker-godot" / "assets" / "terrain"
OUT = ROOT / "hikemaker-android" / "app" / "src" / "main" / "assets" / "places.tsv"
CACHE = Path.home() / ".cache" / "hikemaker"
APP_LAND = ROOT / "hikemaker-android" / "land"
sys.path.insert(0, str(ROOT / "hikemaker-godot" / "tools"))

import build_tatry_route as btr  # noqa: E402

MAPS = ("slovensky_raj", "tatry", "nizke_tatry", "male_karpaty", "male_karpaty_sever")  # the finest one first
BBOXES = {"overpass_android_peaks.json": (48.4, 18.5, 49.75, 21.2), "overpass_male_karpaty_peaks.json": (47.55, 16.15, 49.25, 18.75)}
TILE_N = 1024
QUERY = """[out:json][timeout:170];
node["natural"~"^(peak|volcano)$"]["name"]({b});
out body;
"""


def unpack(path: Path, width: int, count: int, base: float, step: float) -> array.array:
    """Inverse of pack_u16 in hikemaker-godot/tools/range_dem.py."""
    raw = zlib.decompress(path.read_bytes())
    out = array.array("f", bytes(4 * count))
    first = 0
    for row in range(0, count, width):
        v = first = (first + raw[row] + raw[count + row] * 256) & 0xFFFF
        out[row] = base + v * step
        for i in range(row + 1, row + width):
            v = (v + raw[i] + raw[count + i] * 256) & 0xFFFF
            out[i] = base + v * step
    return out


class Area:
    def __init__(self, name: str) -> None:
        self.dir = next(d / name for d in (TERRAIN, APP_LAND) if (d / name).is_dir())
        self.data = json.loads((self.dir / "map.json").read_text(encoding="utf-8"))
        self.meta = self.data["meta"]
        self.step = self.meta["vertex_spacing"]
        self.size = [t * TILE_N * self.step for t in self.meta["tiles"]]
        self.rings = [
            (r["step"], r["cells"], unpack(self.dir / r["file"], r["cells"][0] + 1, (r["cells"][0] + 1) * (r["cells"][1] + 1), 0.0, 0.1))
            for r in self.meta["horizon"]
        ]

    @lru_cache(maxsize=40)
    def tile(self, x: int, z: int) -> array.array:
        return unpack(self.dir / f"dem_{x}_{z}.bin", TILE_N, TILE_N * TILE_N, self.meta["height_base"] + self.meta["elevation_offset_m"], self.meta["height_step"])

    def local(self, e: float, n: float) -> tuple[float, float]:
        return e - self.meta["e0"], self.meta["n0"] - n

    def on_map(self, x: float, z: float) -> bool:
        return abs(x) < self.size[0] / 2 - self.step and abs(z) < self.size[1] / 2 - self.step

    def fine(self, c: int, r: int) -> float:
        return self.tile(c // TILE_N, r // TILE_N)[r % TILE_N * TILE_N + c % TILE_N]


def summit(areas: list[Area], e: float, n: float, peak: bool) -> tuple[float, float, float] | None:
    """The highest terrain beside a place (for a summit) or the terrain under it, as easting, northing and height; None without data."""
    for a in areas:
        x, z = a.local(e, n)
        if a.on_map(x, z):
            reach = 40.0 if peak else 0.0
            return highest(a.fine, a.step, (round(a.size[0] / a.step), round(a.size[1] / a.step)), a, x, z, reach, a.size)
    for i in range(2):
        for a in areas:
            x, z = a.local(e, n)
            step, cells, vals = a.rings[i]
            size = [cells[0] * step, cells[1] * step]
            if abs(x) < size[0] / 2 - 3 * step and abs(z) < size[1] / 2 - 3 * step:
                return highest(lambda c, r: vals[r * (cells[0] + 1) + c], step, (cells[0] + 1, cells[1] + 1), a, x, z, step * 1.5 if peak else 0.0, size)
    return None


def highest(height, step: float, count: tuple[int, int], a: Area, x: float, z: float, reach: float, size: list[float]) -> tuple[float, float, float]:
    c0, r0, k = round((x + size[0] / 2) / step), round((z + size[1] / 2) / step), int(reach / step)
    best = (-1e9, c0, r0)
    for r in range(max(0, r0 - k), min(count[1] - 1, r0 + k) + 1):
        for c in range(max(0, c0 - k), min(count[0] - 1, c0 + k) + 1):
            if math.hypot(c - c0, r - r0) * step <= reach + 0.1:
                best = max(best, (height(c, r), c, r))
    return a.meta["e0"] + best[1] * step - size[0] / 2, a.meta["n0"] - best[2] * step + size[1] / 2, best[0]


def download(file: str) -> list[dict]:
    cache = CACHE / file
    if not cache.exists():
        body = urllib.parse.urlencode({"data": QUERY.format(b=",".join(map(str, BBOXES[file])))}).encode()
        for attempt in range(6):
            url = btr.OVERPASS_URLS[attempt % len(btr.OVERPASS_URLS)]
            try:
                raw = urllib.request.urlopen(urllib.request.Request(url, data=body, headers={"User-Agent": "trail-map-builder/1.0"}), timeout=190).read()
                if json.loads(raw).get("remark") or not json.loads(raw)["elements"]:
                    raise ValueError("incomplete answer")
                CACHE.mkdir(parents=True, exist_ok=True)
                cache.write_bytes(raw)
                break
            except Exception as exc:
                print(f"[OSM] {url}: {exc}", flush=True)
                time.sleep(5 * (attempt + 1))
        else:
            raise RuntimeError("Overpass failed")
    return json.loads(cache.read_text(encoding="utf-8"))["elements"]


def metres(text: str | None) -> float | None:
    try:
        v = float(str(text).replace(",", ".").replace("m", "").strip())
    except ValueError:
        return None
    return v if 90.0 < v < 2700.0 else None


def clean(text: str) -> str:
    return " ".join(text.split())


def remark(text: str) -> str:
    """The note of a place without its height, which the app writes itself; empty when only the kind of place is left."""
    text = re.sub(r"\s*\(\d+ m n\. ?m\.\)$", "", clean(text))
    return "" if text in ("Vrchol", "Sedlo", "Chata", "Pleso", "Jazero", "Vodopád", "Nádrž") else text


def main() -> int:
    areas = [Area(m) for m in MAPS]
    peaks: list[dict] = []
    others: list[dict] = []
    for a in areas:
        for lm in a.data["landmarks"]:
            e, n = a.meta["e0"] + lm["x"], a.meta["n0"] - lm["z"]
            item = {"cat": lm["category"], "name": clean(lm["name"]), "e": e, "n": n, "ele": lm.get("ele_ref"), "note": remark(lm.get("subtitle", ""))}
            same = [o for o in peaks + others if o["name"] == item["name"] and math.hypot(o["e"] - e, o["n"] - n) < 400.0]
            if not same:
                (peaks if item["cat"] == "peak" else others).append(item)
    from_maps = len(peaks)
    near: dict[tuple[int, int], list[dict]] = {}
    for p in peaks:
        near.setdefault((int(p["e"] // 200), int(p["n"] // 200)), []).append(p)
    for el in {el["id"]: el for file in BBOXES for el in download(file)}.values():
        tags = el["tags"]
        e, n = btr.latlon_to_utm34n(el["lat"], el["lon"])
        item = {"cat": "peak", "name": clean(tags.get("name:sk") or tags["name"]), "e": e, "n": n, "ele": metres(tags.get("ele")), "note": ""}
        cell = (int(e // 200), int(n // 200))
        beside = [o for dx in (-1, 0, 1) for dz in (-1, 0, 1) for o in near.get((cell[0] + dx, cell[1] + dz), []) if math.hypot(o["e"] - e, o["n"] - n) < (200.0 if o["name"] == item["name"] else 25.0)]
        if beside:
            continue
        peaks.append(item)
        near.setdefault(cell, []).append(item)
    rows: list[dict] = []
    for p in sorted(peaks + others, key=lambda o: (round(o["e"] / 5120), o["n"])):
        at = summit(areas, p["e"], p["n"], p["cat"] == "peak")
        if at is None or at[2] < 50.0:
            continue
        p["e"], p["n"], p["asl"] = at
        rows.append(p)
    tops = [r for r in rows if r["cat"] == "peak"]
    for r in tops:
        r["high"] = r["ele"] or r["asl"]
    tops.sort(key=lambda r: -r["high"])
    for i, r in enumerate(tops):
        r["alone"] = min((math.hypot(r["e"] - o["e"], r["n"] - o["n"]) for o in tops[:i] if o["high"] > r["high"]), default=100000.0) / 1000.0
    rows = tops + sorted((r for r in rows if r["cat"] != "peak"), key=lambda r: (r["cat"], r["name"]))
    lines = []
    for r in rows:
        shown = "" if r["ele"] is None else f"{float(r['ele']):.0f}"
        alone = f"{r['alone']:.2f}" if r["cat"] == "peak" else ""
        lines.append("\t".join((r["cat"], r["name"], f"{r['e']:.0f}", f"{r['n']:.0f}", f"{r['asl']:.0f}", shown, alone, r["note"])))
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    off = [abs(r["asl"] - r["ele"]) for r in tops if r["ele"]]
    print(f"[PLACES] {len(tops)} summits ({from_maps} from the maps of the game), {len(rows) - len(tops)} other places, {OUT.stat().st_size // 1024} KB")
    print(f"[PLACES] terrain and the written height of a summit: median difference {sorted(off)[len(off) // 2]:.1f} m, over 40 m: {sum(o > 40 for o in off)} of {len(off)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
