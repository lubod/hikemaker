#!/usr/bin/env python3
"""Builds the land of the app that is not a map of the game: land/<area>/{map.json, dem_*.bin, horizon_*.bin}.

Usage: build_land.py [--content-only] [area ...]      (--content-only keeps the heights)

Heights: ÚGKK SR DMR 5.0 (LiDAR, CC BY 4.0) in Slovakia, read by dmr_zip.py, and AWS Terrain Tiles abroad and around; in the format
of the game (hikemaker-godot/tools/range_dem.py). Marked trails and places: OpenStreetMap. The downloads stay in ~/.cache/hikemaker.
"""

from __future__ import annotations

import array
import concurrent.futures
import json
import math
import re
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "hikemaker-android" / "land"
sys.path.insert(0, str(ROOT / "hikemaker-godot" / "tools"))

import build_tatry_route as btr  # noqa: E402
import dmr_zip  # noqa: E402
import overpass  # noqa: E402
import range_dem  # noqa: E402

# South-west corner (EPSG:3046), tiles of 1024 x 1024 heights, metres between heights
# The first one has the trails of both, so that they make one network
AREAS = {
    "male_karpaty": {"title": "Malé Karpaty", "e_min": 198000.0, "n_min": 5342500.0, "tiles": (4, 4), "spacing": 10.0, "trails": ("male_karpaty", "male_karpaty_sever")},
    "male_karpaty_sever": {"title": "Malé Karpaty, sever", "e_min": 228720.0, "n_min": 5373220.0, "tiles": (4, 4), "spacing": 10.0},
}
BBOX = (48.05, 16.60, 48.95, 18.15)
LEVEL = 1  # overview of DMR 5.0 with a height every 4 metres
HALF = 10.0 / 4.0 / 2.0  # half a cell of the map in cells of the overview
GEOID = 43.9  # height of the sea level above the ellipsoid, from the summits
NAN = float("nan")
EDGE = 50.0  # metres at the edge of the map without trails
COLORS = ("red", "blue", "green", "yellow")
QUERIES = {
    "trails": 'relation["route"~"^(hiking|foot)$"]({b});out body;way(r);out body;>;out skel qt;',
    "places": """(
node["natural"="saddle"]["name"]({b});node["mountain_pass"="yes"]["name"]({b});
nwr["tourism"~"^(alpine_hut|wilderness_hut|viewpoint)$"]["name"]({b});
nwr["historic"~"^(castle|ruins|monastery)$"]["name"]({b});
nwr["man_made"="tower"]["tower:type"="observation"]["name"]({b});
node["place"~"^(village|town|suburb)$"]["name"]({b});
nwr["natural"="cave_entrance"]["name"]({b}););out center tags;""",
}


def window(at: float, count: int) -> tuple[int, list[float]]:
    """First height of an overview and the weights of those that lie within half a cell of the map from a point."""
    lo, hi = at - HALF, at + HALF
    first, last = math.floor(lo), math.ceil(hi)
    return first, [(min(hi, k + 1) - max(lo, k)) / (2 * HALF) for k in range(first, last)] if 0 <= first and last <= count else []


def _strip(job: tuple) -> bytes:
    """Heights above the ellipsoid of some rows of the map, NaN abroad."""
    e_min, n_max, spacing, width, first, last = job
    src = dmr_zip.Overview(LEVEL, range_dem.CACHE_DIR)
    c0, c1 = tile_range(e_min - spacing, e_min + width * spacing, src)
    cols = [window((e_min + c * spacing - dmr_zip.WEST) / src.step - c0 * dmr_zip.SIDE, (c1 - c0 + 1) * dmr_zip.SIDE) for c in range(width)]
    bands: dict[int, list[array.array]] = {}
    out = array.array("f")
    for r in range(first, last):
        top, wy = window((dmr_zip.NORTH - n_max + r * spacing) / src.step, src.height)
        lines = []
        for y in range(top, top + len(wy)):
            if y // dmr_zip.SIDE not in bands:
                bands = {k: v for k, v in bands.items() if k >= y // dmr_zip.SIDE - 1}
                bands[y // dmr_zip.SIDE] = src.band(y // dmr_zip.SIDE, c0, c1)
            lines.append(bands[y // dmr_zip.SIDE][y % dmr_zip.SIDE])
        mixed = [sum(v * k for v, k in zip(column, wy)) for column in zip(*lines)]
        for left, wx in cols:
            v = sum(mixed[left + i] * k for i, k in enumerate(wx))
            out.append(v if 50.0 < v < 2800.0 else NAN)
    return out.tobytes()


def tile_range(e0: float, e1: float, src: dmr_zip.Overview) -> tuple[int, int]:
    size = dmr_zip.SIDE * src.step
    return max(0, int((e0 - dmr_zip.WEST) // size)), min(src.across - 1, int((e1 - dmr_zip.WEST) // size))


def heights(grid: range_dem.Grid) -> array.array:
    """Heights above sea level of the whole grid."""
    t0 = time.monotonic()
    src = dmr_zip.Overview(LEVEL, range_dem.CACHE_DIR)
    size = dmr_zip.SIDE * src.step
    c0, c1 = tile_range(grid.e_min - grid.spacing, grid.e_min + grid.size_x, src)
    rows = range(int((dmr_zip.NORTH - grid.n_max - grid.spacing) // size), int((dmr_zip.NORTH - grid.n_min + grid.spacing) // size) + 1)
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        got = sum(len(part) for part in ex.map(lambda r: src.row(r, c0, c1), rows))
    print(f"[DEM] {len(rows)} rows of DMR 5.0, {got / 1e6:.0f} MB ({time.monotonic() - t0:.0f} s)", flush=True)
    jobs = [(grid.e_min, grid.n_max, grid.spacing, grid.w, r, min(grid.h, r + 128)) for r in range(0, grid.h, 128)]
    dem = array.array("f")
    with concurrent.futures.ProcessPoolExecutor(12) as ex:
        for part in ex.map(_strip, jobs):
            dem.frombytes(part)
    filled = range_dem.fill_abroad(grid, dem, GEOID)
    print(f"[DEM] {grid.w} x {grid.h} heights, {100.0 * filled / len(dem):.0f} % from AWS, {min(dem) - GEOID:.0f} to {max(dem) - GEOID:.0f} m ({time.monotonic() - t0:.0f} s)", flush=True)
    return dem


def trails(grid: range_dem.Grid, areas: list[range_dem.Grid]) -> list[dict]:
    """Marked trails inside the areas in the coordinates of `grid`. A way with more marks is there once with all its colours.

    The points are about 11 m apart; those where trails meet stay, so that the app can look for a way over them.
    """
    elements = overpass.fetch("male_karpaty_trails", QUERIES["trails"], BBOX)
    at = {el["id"]: btr.latlon_to_utm34n(el["lat"], el["lon"]) for el in elements if el["type"] == "node"}
    ways = {el["id"]: el for el in elements if el["type"] == "way" and el.get("nodes")}
    marks: dict[int, list[tuple[int, str, str]]] = {}
    for rel in elements:
        if rel["type"] != "relation":
            continue
        tags = rel["tags"]
        color = (tags.get("osmc:symbol") or tags.get("colour") or "").split(":")[0].lower()
        if color not in COLORS:
            continue
        name = re.sub(r"^\[.*?\]\s*", "", " ".join(tags.get("name", "").split())) or btr.COLOR_NAMES[color]
        for m in rel["members"]:
            if m["type"] == "way" and m["ref"] in ways:
                marks.setdefault(m["ref"], []).append(({"nwn": 0, "rwn": 1}.get(tags.get("network", ""), 2), color, name))
    groups: dict[tuple, list[list[int]]] = {}
    links: dict[int, set[int]] = {}
    for ref, found in marks.items():
        _, color, name = min(found)
        colors = tuple(c for c in COLORS if c in {f[1] for f in found})
        run: list[int] = []
        for node in [*ways[ref]["nodes"], None]:
            if node in at and any(EDGE < at[node][0] - a.e_min < a.size_x - EDGE and EDGE < at[node][1] - a.n_min < a.size_z - EDGE for a in areas):
                run.append(node)
                continue
            if len(run) > 1:
                groups.setdefault((name, color, colors, ways[ref].get("tags", {}).get("oneway:foot") == "yes"), []).append(run)
                for a, b in zip(run, run[1:]):
                    links.setdefault(a, set()).add(b)
                    links.setdefault(b, set()).add(a)
            run = []
    out = []
    for (name, color, colors, oneway), lists in sorted(groups.items()):
        for chain in lists if oneway else btr.chain_ways(lists):
            points: list[list[float]] = []
            for node in chain:
                x, z = grid.to_world(*at[node])
                if not points or node == chain[-1] or len(links[node]) > 2 or math.hypot(x - points[-1][0], z - points[-1][1]) >= 11.0:
                    points.append([round(x, 1), round(z, 1)])
            trail = {"name": name, "color": color, "points": points}
            if len(colors) > 1:
                trail["colors"] = list(colors)
            if oneway:
                trail["oneway"] = True
            out.append(trail)
    return out


def landmarks(grid: range_dem.Grid) -> list[dict]:
    out: list[dict] = []
    for el in overpass.fetch("male_karpaty_places", QUERIES["places"], BBOX):
        tags, at = el["tags"], el.get("center", el)
        x, z = grid.to_world(*btr.latlon_to_utm34n(at["lat"], at["lon"]))
        if abs(x) > grid.size_x / 2 - 50 or abs(z) > grid.size_z / 2 - 50:
            continue
        if tags.get("tourism") in ("alpine_hut", "wilderness_hut"):
            kind, note = "hut", "Chata" if tags["tourism"] == "alpine_hut" else "Útulňa"
        elif tags.get("natural") == "saddle" or tags.get("mountain_pass") == "yes":
            kind, note = "pass", "Sedlo"
        elif tags.get("man_made") == "tower" or tags.get("tower:type") == "observation":
            kind, note = "sight", "Rozhľadňa"
        elif tags.get("historic") in ("castle", "ruins", "monastery"):
            kind, note = "sight", {"castle": "Hrad alebo zámok", "ruins": "Zrúcanina", "monastery": "Kláštor"}[tags["historic"]]
        elif tags.get("tourism") == "viewpoint":
            kind, note = "sight", "Vyhliadka"
        elif tags.get("place"):
            kind, note = "start", {"village": "Obec", "town": "Mesto", "suburb": "Časť mesta"}[tags["place"]]
        else:
            continue
        item = {"name": " ".join((tags.get("name:sk") or tags["name"]).split()), "subtitle": note, "category": kind, "x": round(x, 1), "z": round(z, 1)}
        if not any(o["name"] == item["name"] and math.hypot(o["x"] - x, o["z"] - z) < 400.0 for o in out):
            out.append(item)
    return out


def grid_of(name: str) -> range_dem.Grid:
    cfg = AREAS[name]
    return range_dem.Grid(cfg["e_min"], cfg["n_min"], *cfg["tiles"], cfg["spacing"])


def build(name: str, content_only: bool) -> None:
    cfg, grid = AREAS[name], grid_of(name)
    out = OUT / name
    out.mkdir(parents=True, exist_ok=True)
    if content_only:
        meta = json.loads((out / "map.json").read_text(encoding="utf-8"))["meta"]
    else:
        dem = heights(grid)
        base = math.floor(min(dem)) - 1.0
        print(f"[DEM] {range_dem.write_tiles(grid, dem, base, out) / 1e6:.1f} MB")
        meta = {
            "route_id": name, "region_name": cfg["title"], "source_dem": "ÚGKK SR DMR 5.0 (CC BY 4.0), AWS Terrain Tiles", "source_osm": "OpenStreetMap contributors (ODbL)", "crs": "EPSG:3046",
            "tiles": [grid.tiles_x, grid.tiles_z], "tile_size": range_dem.TILE_N, "vertex_spacing": grid.spacing, "elevation_offset_m": 0.0, "e0": grid.e0, "n0": grid.n0,
            "height_base": round(base - GEOID, 3), "height_step": range_dem.QUANT, "horizon": range_dem.write_horizon(grid, out),
        }
    content = {"trails": trails(grid, [grid_of(a) for a in cfg.get("trails", ())]), "landmarks": landmarks(grid)}
    parts = [f'"meta": {json.dumps(meta, ensure_ascii=False)}']
    for key, items in content.items():
        parts.append(f'"{key}": [\n' + ",\n".join(json.dumps(i, ensure_ascii=False, separators=(",", ":")) for i in items) + "\n]")
    (out / "map.json").write_text("{\n" + ",\n".join(parts) + "\n}\n", encoding="utf-8")
    print(f"[OK] {name}: {len(content['trails'])} trails, {len(content['landmarks'])} places")


if __name__ == "__main__":
    only = "--content-only" in sys.argv
    for area in [a for a in sys.argv[1:] if a != "--content-only"] or AREAS:
        build(area, only)
