#!/usr/bin/env python3
"""Builds the land of the app that is not a map of the game: land/<area>/{map.json, dem_*.bin, horizon_*.bin}.

Usage: build_land.py [area ...]

Heights: AWS Terrain Tiles (about 25 m), in the format of the game (hikemaker-godot/tools/range_dem.py). Marked trails and places: OpenStreetMap. The downloads stay in ~/.cache/hikemaker.
"""

from __future__ import annotations

import array
import concurrent.futures
import json
import math
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "hikemaker-android" / "land"
sys.path.insert(0, str(ROOT / "hikemaker-godot" / "tools"))

import build_tatry_route as btr  # noqa: E402
import range_dem  # noqa: E402

# South-west corner (EPSG:3046), tiles of 1024 x 1024 heights, metres between heights
AREAS = {
    "male_karpaty": {"title": "Malé Karpaty", "e_min": 198000.0, "n_min": 5342500.0, "tiles": (4, 4), "spacing": 10.0},
}
BBOX = (48.05, 16.60, 48.95, 18.15)
COLORS = ("red", "blue", "green", "yellow")
QUERIES = {
    "trails": '[out:json][timeout:170];relation["route"~"^(hiking|foot)$"]({b});out body;way(r);out body;>;out skel qt;',
    "places": """[out:json][timeout:170];(
node["natural"="saddle"]["name"]({b});node["mountain_pass"="yes"]["name"]({b});
nwr["tourism"~"^(alpine_hut|wilderness_hut|viewpoint)$"]["name"]({b});
nwr["historic"~"^(castle|ruins|monastery)$"]["name"]({b});
nwr["man_made"="tower"]["tower:type"="observation"]["name"]({b});
node["place"~"^(village|town|suburb)$"]["name"]({b});
nwr["natural"="cave_entrance"]["name"]({b}););out center tags;""",
    "peaks": '[out:json][timeout:170];node["natural"="peak"]["name"]({b});out body;',
}


def fetch(name: str) -> list[dict]:
    path = range_dem.CACHE_DIR / f"overpass_male_karpaty_{name}.json"
    for attempt in range(6):
        if path.exists():
            break
        url = btr.OVERPASS_URLS[attempt % len(btr.OVERPASS_URLS)]
        body = urllib.parse.urlencode({"data": QUERIES[name].format(b=",".join(map(str, BBOX)))}).encode()
        try:
            raw = urllib.request.urlopen(urllib.request.Request(url, data=body, headers={"User-Agent": "trail-map-builder/1.0"}), timeout=190).read()
            if json.loads(raw).get("remark") or not json.loads(raw)["elements"]:
                raise ValueError("incomplete answer")
            path.write_bytes(raw)
        except Exception as exc:
            print(f"[OSM] {url}: {exc}", flush=True)
            time.sleep(5 * (attempt + 1))
    return json.loads(path.read_text(encoding="utf-8"))["elements"]


def _strip(job: tuple) -> bytes:
    e_min, n_max, spacing, width, first, last = job
    pix = range_dem.PixelMap(range_dem.Terrarium(13), e_min - 200, n_max - last * spacing - 200, e_min + width * spacing + 200, n_max - first * spacing + 200)
    return array.array("f", (pix.height(e_min + c * spacing, n_max - r * spacing) for r in range(first, last) for c in range(width))).tobytes()


def heights(grid: range_dem.Grid) -> array.array:
    """Heights above sea level of the whole grid."""
    lat0, lon0 = range_dem.utm34n_to_latlon(grid.e_min - 400, grid.n_min - 400)
    lat1, lon1 = range_dem.utm34n_to_latlon(grid.e_min + grid.size_x + 400, grid.n_max + 400)
    world = range_dem.Terrarium(13)
    # The grid is turned a little against the meridians, so one more tile on each side
    (x0, y1), (x1, y0) = world.pixel_pos(lat0, lon0), world.pixel_pos(lat1, lon1)
    wanted = [(x, y) for x in range(int(x0) // 256 - 1, int(x1) // 256 + 2) for y in range(int(y0) // 256 - 1, int(y1) // 256 + 2)]
    t0 = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(8) as ex:
        list(ex.map(lambda t: save_tile(*t), wanted))
    print(f"[DEM] {len(wanted)} tiles ({time.monotonic() - t0:.0f} s)", flush=True)
    jobs = [(grid.e_min, grid.n_max, grid.spacing, grid.w, r, min(grid.h, r + 128)) for r in range(0, grid.h, 128)]
    dem = array.array("f")
    with concurrent.futures.ProcessPoolExecutor(12) as ex:
        for part in ex.map(_strip, jobs):
            dem.frombytes(part)
    print(f"[DEM] {grid.w} x {grid.h} heights, {min(dem):.0f} to {max(dem):.0f} m ({time.monotonic() - t0:.0f} s)", flush=True)
    return dem


def save_tile(x: int, y: int) -> None:
    path = range_dem.CACHE_DIR / f"terrarium_13_{x}_{y}.png"
    if not path.exists():
        req = urllib.request.Request(range_dem.TERRARIUM_URL.format(z=13, x=x, y=y), headers={"User-Agent": "trail-map-builder/1.0"})
        raw = urllib.request.urlopen(req, timeout=60).read()
        path.with_suffix(".tmp").write_bytes(raw)
        path.with_suffix(".tmp").replace(path)


def trails(grid: range_dem.Grid) -> list[dict]:
    """Marked trails on the map, one line per trail and connected part; a way with more marks belongs to the most important one."""
    elements = fetch("trails")
    nodes = {el["id"]: (el["lat"], el["lon"]) for el in elements if el["type"] == "node"}
    ways = {el["id"]: el["nodes"] for el in elements if el["type"] == "way" and el.get("nodes")}
    best: dict[int, tuple[int, str, str]] = {}
    for rel in elements:
        if rel["type"] != "relation":
            continue
        tags = rel["tags"]
        color = (tags.get("osmc:symbol") or tags.get("colour") or "").split(":")[0].lower()
        if color not in COLORS:
            continue
        name = re.sub(r"^\[.*?\]\s*", "", " ".join(tags.get("name", "").split())) or btr.COLOR_NAMES[color]
        rank = ({"nwn": 0, "rwn": 1}.get(tags.get("network", ""), 2), color, name)
        for m in rel["members"]:
            if m["type"] == "way" and m["ref"] in ways:
                best[m["ref"]] = min(best.get(m["ref"], (9, "", "")), rank)
    groups: dict[tuple[str, str], list[list[int]]] = {}
    for ref, (_, color, name) in best.items():
        groups.setdefault((name, color), []).append(ways[ref])
    out = []
    for (name, color), lists in sorted(groups.items()):
        for chain in btr.chain_ways(lists):
            part: list[list[float]] = []
            for node in [*chain, None]:
                x, z = grid.to_world(*btr.latlon_to_utm34n(*nodes[node])) if node in nodes else (math.inf, math.inf)
                if abs(x) < grid.size_x / 2 and abs(z) < grid.size_z / 2:
                    if not part or node == chain[-1] or math.hypot(x - part[-1][0], z - part[-1][1]) >= 11.0:
                        part.append([round(x, 1), round(z, 1)])
                    continue
                if len(part) > 1:
                    out.append({"name": name, "color": color, "points": part})
                part = []
    return out


def landmarks(grid: range_dem.Grid) -> list[dict]:
    out: list[dict] = []
    for el in fetch("places"):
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


def build(name: str) -> None:
    cfg = AREAS[name]
    grid = range_dem.Grid(cfg["e_min"], cfg["n_min"], *cfg["tiles"], cfg["spacing"])
    out = OUT / name
    out.mkdir(parents=True, exist_ok=True)
    dem = heights(grid)
    base = math.floor(min(dem)) - 1.0
    size = range_dem.write_tiles(grid, dem, base, out)
    meta = {
        "route_id": name, "region_name": cfg["title"], "source_dem": "AWS Terrain Tiles", "source_osm": "OpenStreetMap contributors (ODbL)", "crs": "EPSG:3046",
        "tiles": [grid.tiles_x, grid.tiles_z], "tile_size": range_dem.TILE_N, "vertex_spacing": grid.spacing, "elevation_offset_m": 0.0, "e0": grid.e0, "n0": grid.n0,
        "height_base": base, "height_step": range_dem.QUANT, "horizon": range_dem.write_horizon(grid, out),
    }
    content = {"trails": trails(grid), "landmarks": landmarks(grid)}
    parts = [f'"meta": {json.dumps(meta, ensure_ascii=False)}']
    for key, items in content.items():
        parts.append(f'"{key}": [\n' + ",\n".join(json.dumps(i, ensure_ascii=False, separators=(",", ":")) for i in items) + "\n]")
    (out / "map.json").write_text("{\n" + ",\n".join(parts) + "\n}\n", encoding="utf-8")
    print(f"[OK] {name}: {size / 1e6:.1f} MB of heights, {len(content['trails'])} trails, {len(content['landmarks'])} places")


if __name__ == "__main__":
    for area in sys.argv[1:] or AREAS:
        build(area)
