#!/usr/bin/env python3
"""Builds app/src/main/assets/map/: what the map of the app shows and what it looks for a way over.

Usage: build_map.py [network] [lines] [cover]      (all of them without arguments)

network.dat  marked trails cut at the places where they meet, with the height of every point, one-way parts, seasonal closures, chains and ladders; names of guideposts
lines.dat    roads, tracks, paths, streams, railways, lifts and shores of lakes
<area>.dat   land cover by 10 m, and heights and cover by 40 m for the map seen from afar

The trails come from map.json of the areas (see build_places.py), everything else from OpenStreetMap. All numbers are big-endian as Java reads them.
"""

from __future__ import annotations

import array
import collections
import concurrent.futures
import json
import math
import re
import struct
import sys
import zlib
from pathlib import Path

from build_places import MAPS, TILE_N, Area

import overpass
import build_tatry_route as btr
import range_cover
import range_dem
import range_gorge
import range_osm

OUT = Path(__file__).resolve().parents[1] / "app" / "src" / "main" / "assets" / "map"
COLORS = ("red", "blue", "green", "yellow")
MARKS = {"chains": 1, "rungs": 2, "ladder": 3}
SLOWER = {"demanding_mountain_hiking": 130, "alpine_hiking": 150, "demanding_alpine_hiking": 170}  # per cent, as on the signs in the game

LINES = """(way["highway"~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|track|path|footway|bridleway|steps|cycleway|pedestrian)$"]["footway"!~"^(sidewalk|crossing)$"]["service"!~"."]({b});
way["waterway"~"^(river|stream|canal)$"]({b});way["railway"~"^(rail|narrow_gauge|funicular|tram|light_rail)$"]["service"!~"."]({b});
way["aerialway"~"^(cable_car|gondola|chair_lift|mixed_lift)$"]({b}););out tags geom;"""
WATERS = 'wr["natural"="water"]({b});out geom;'
POSTS = 'node["information"="guidepost"]["name"]({b});out;'
ROAD, MINOR, TRACK, PATH, RIVER, STREAM, RAIL, LIFT, SHORE = range(9)  # MapLines in the app has the same order
CLASS_OF = {
    "motorway": ROAD, "trunk": ROAD, "primary": ROAD, "secondary": ROAD, "tertiary": ROAD,
    "unclassified": MINOR, "residential": MINOR, "living_street": MINOR, "service": MINOR, "pedestrian": MINOR,
    "track": TRACK, "path": PATH, "footway": PATH, "bridleway": PATH, "steps": PATH, "cycleway": PATH,
    "river": RIVER, "canal": RIVER, "stream": STREAM, "rail": RAIL, "narrow_gauge": RAIL, "funicular": LIFT, "tram": RAIL, "light_rail": RAIL,
    "cable_car": LIFT, "gondola": LIFT, "chair_lift": LIFT, "mixed_lift": LIFT,
}


def bbox(a: Area) -> tuple[float, float, float, float]:
    e0, n0, (w, h) = a.meta["e0"], a.meta["n0"], a.size
    c = [range_dem.utm34n_to_latlon(e0 + i * w / 2, n0 + j * h / 2) for i in (-1, 1) for j in (-1, 1)]
    return min(p[0] for p in c), min(p[1] for p in c), max(p[0] for p in c), max(p[1] for p in c)


def utm(points: list[dict]) -> list[tuple[float, float]]:
    return [btr.latlon_to_utm34n(p["lat"], p["lon"]) for p in points]


# --- network -----------------------------------------------------------------------------------------------------


class Near:
    """Points found by a grid of squares."""

    def __init__(self, reach: float) -> None:
        self.reach, self.cells = reach, collections.defaultdict(list)

    def add(self, x: float, y: float, value) -> None:
        self.cells[int(x // self.reach), int(y // self.reach)].append((x, y, value))

    def find(self, x: float, y: float):
        cx, cy = int(x // self.reach), int(y // self.reach)
        found = [(math.hypot(px - x, py - y), v) for i in (-1, 0, 1) for j in (-1, 0, 1) for px, py, v in self.cells.get((cx + i, cy + j), ())]
        best = min(found, key=lambda f: f[0], default=(math.inf, None))
        return best[1] if best[0] <= self.reach else None


def dense(line: list, step: float) -> list[tuple[float, float]]:
    out = [tuple(line[0])]
    for a, b in zip(line, line[1:]):
        n = max(1, math.ceil(math.dist(a, b) / step))
        out += [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(1, n + 1)]
    return out


def height(areas: list[Area], e: float, n: float) -> float:
    for a in areas:
        x, z = a.local(e, n)
        if a.on_map(x, z):
            u, v = (x + a.size[0] / 2) / a.step, (z + a.size[1] / 2) / a.step
            c, r = int(u), int(v)
            u, v = u - c, v - r
            return (a.fine(c, r) * (1 - u) + a.fine(c + 1, r) * u) * (1 - v) + (a.fine(c, r + 1) * (1 - u) + a.fine(c + 1, r + 1) * u) * v
    raise ValueError(f"no height at {e:.0f} {n:.0f}")


def smooth(points: list, heights: list[float], reach: float = 20.0) -> list[float]:
    """Mean height within `reach` metres along the trail: its line in the map lies some metres beside the trail on the slope."""
    at = [0.0]
    for a, b in zip(points, points[1:]):
        at.append(at[-1] + math.dist(a, b))
    out = []
    for i, s in enumerate(at):
        total = weight = 0.0
        own = min(reach, s, at[-1] - s)  # the ends stay, other trails continue from there
        for way in (range(i, -1, -1), range(i + 1, len(at))):
            for k in way:
                if abs(at[k] - s) > own:
                    break
                w = 1.0 - 0.9 * abs(at[k] - s) / reach
                total, weight = total + heights[k] * w, weight + w
        out.append(total / weight)
    return out


MONTHS = {m: i + 1 for i, m in enumerate("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split())}
CLOSED = re.compile(r"no @ \(?([A-Z][a-z]{2}) (\d{1,2}) ?- ?([A-Z][a-z]{2}) (\d{1,2})\)?")


def closure(tags: dict[str, str]) -> tuple[int, int] | None:
    """First and last closed day of the year as month * 100 + day."""
    if tags.get("foot") == "no":
        return 101, 1231
    for key in ("foot:conditional", "access:conditional"):
        found = CLOSED.fullmatch(tags.get(key, "").strip())
        if found:
            a, b, c, d = found.groups()
            return MONTHS[a] * 100 + int(b), MONTHS[c] * 100 + int(d)
    return None


def even(values: list, lengths: list[float], least: float = 15.0) -> list:
    """Takes away changes shorter than `least` metres, which are only errors of the nearest way at a crossing."""
    runs = []
    for v, d in zip(values, lengths):
        if runs and runs[-1][0] == v:
            runs[-1][1] += d
            runs[-1][2] += 1
        else:
            runs.append([v, d, 1])
    out = []
    for i, (v, d, count) in enumerate(runs):
        if d < least and len(runs) > 1:
            v = out[-1] if out else runs[1][0]
        out += [v] * count
    return out


def pack(names, periods, nodes, edges, posts) -> bytearray:
    """A network as the class Network of the app reads it."""
    out = bytearray(struct.pack(">i", len(names)))

    def text(s: str) -> bytes:
        raw = s.encode()
        return struct.pack(">H", len(raw)) + raw

    for name in names:
        out += text(name)
    assert len(periods) < 64
    out += struct.pack(">i", len(periods)) + b"".join(struct.pack(">HH", *p) for p in periods)
    out += struct.pack(">ii", len(nodes), len(edges))
    for name, color, mask, oneway, slower, a, b, points in edges:
        out += struct.pack(">HBBBBiiHii", name, color, mask, oneway, slower, a, b, len(points), points[0][0], points[0][1])
        # Heights and marks stand apart from the positions, they pack better so
        out += b"".join(struct.pack(">hh", q[0] - p[0], q[1] - p[1]) for p, q in zip(points, points[1:]))
        out += b"".join(struct.pack(">H", p[2]) for p in points) + bytes(p[3] for p in points)
    out += struct.pack(">i", len(posts))
    for name, e, n in posts:
        out += text(name) + struct.pack(">ii", e, n)
    return out


def network(areas: list[Area]) -> None:
    edges, names, nodes, posts, periods = [], {}, {}, {}, {}
    shut = oneways = 0.0
    length = 0.0
    for a in areas:
        trails = a.data["trails"]
        if not trails:
            continue
        slow, aid, ways = Near(12.0), Near(8.0), Near(12.0)
        for el in overpass.fetch(f"map_{a.dir.name}_lines", LINES, bbox(a)):
            factor = SLOWER.get(el["tags"].get("sac_scale", ""))
            if factor and "highway" in el["tags"]:
                for e, n in dense(utm(el["geometry"]), 8.0):
                    slow.add(*a.local(e, n), factor)
            if "highway" in el["tags"]:
                # Every way is here, so that the rules of one are not given to another beside it
                line = [a.local(e, n) for e, n in dense(utm(el["geometry"]), 6.0)]
                rule = closure(el["tags"]), range_gorge.is_oneway(el["tags"])
                for p, q in zip(line, line[1:]):
                    ways.add((p[0] + q[0]) / 2, (p[1] + q[1]) / 2, (*rule, q[0] - p[0], q[1] - p[1]))
        for f in a.data.get("ferratas", ()):
            for x, z in dense(f["points"], 4.0):
                aid.add(x, z, MARKS.get(f["style"], 1))
        # A node is where trails meet or end
        uses = collections.Counter(tuple(p) for t in trails for p in t["points"])
        ends = {tuple(t["points"][i]) for t in trails for i in (0, -1)}
        for t in trails:
            points = [tuple(p) for p in t["points"]]
            world = [(a.meta["e0"] + x, a.meta["n0"] - z) for x, z in points]
            high = smooth(points, [height(areas, *p) for p in world])
            steps = [math.dist(p, q) for p, q in zip(points, points[1:])]
            closed, direction = [], []  # of every step; 1 is one way along the trail, -1 against it
            for p, q in zip(points, points[1:]):
                way = ways.find((p[0] + q[0]) / 2, (p[1] + q[1]) / 2) or (None, False, 0.0, 0.0)
                closed.append(way[0])
                direction.append(0 if not way[1] else 1 if way[2] * (q[0] - p[0]) + way[3] * (q[1] - p[1]) > 0 else -1)
            closed = even(closed, steps)
            direction = [1] * len(steps) if t.get("oneway") else even(direction, steps, 60.0)
            shut += sum(d for d, c in zip(steps, closed) if c)
            oneways += sum(d for d, c in zip(steps, direction) if c)

            def mark(k: int) -> int:
                period = closed[min(k, len(steps) - 1)] or closed[max(k - 1, 0)]
                return (aid.find(*points[k]) or 0) + (0 if period is None else periods.setdefault(period, len(periods) + 1) << 2)

            start = 0
            for i in range(1, len(points)):
                if i < len(points) - 1 and uses[points[i]] < 2 and points[i] not in ends and direction[i - 1] == direction[i]:
                    continue
                part = range(start, i + 1) if direction[start] >= 0 else range(i, start - 1, -1)
                found = sorted(slow.find(*points[k]) or 100 for k in part)
                mask = sum(1 << COLORS.index(c) for c in t.get("colors", [t["color"]]))
                ids = [nodes.setdefault((a.dir.name, points[k]), len(nodes)) for k in (part[0], part[-1])]
                edges.append((names.setdefault(t["name"], len(names)), COLORS.index(t["color"]), mask, int(direction[start] != 0), found[len(found) // 2], *ids,
                              [(round(world[k][0] * 10), round(world[k][1] * 10), round(high[k] * 10), mark(k)) for k in part]))
                length += sum(math.dist(points[k], points[k + 1]) for k in range(start, i))
                start = i
    for a in areas:
        for el in overpass.fetch(f"map_{a.dir.name}_posts", POSTS, bbox(a)):
            e, n = btr.latlon_to_utm34n(el["lat"], el["lon"])
            posts[" ".join(el["tags"]["name"].split()), round(e), round(n)] = None
    out = pack(names, periods, nodes, edges, posts)
    (OUT / "network.dat").write_bytes(out)
    print(f"[NETWORK] {length / 1000:.0f} km, {len(edges)} edges, {sum(len(e[7]) for e in edges)} points, {len(nodes)} nodes, {len(posts)} guideposts, {len(out) // 1024} KB; one way {oneways / 1000:.0f} km, closed for a part of the year {shut / 1000:.0f} km: {list(periods)}", flush=True)


# --- lines -------------------------------------------------------------------------------------------------------


def simplify(points: list[tuple[float, float]], slack: float) -> list[tuple[float, float]]:
    """Douglas-Peucker: leaves out the points that lie within `slack` metres of the line of the others."""
    keep, stack = {0, len(points) - 1}, [(0, len(points) - 1)]
    while stack:
        a, b = stack.pop()
        (ax, ay), (bx, by) = points[a], points[b]
        dx, dy = bx - ax, by - ay
        size, worst, at = dx * dx + dy * dy, slack * slack, 0
        for i in range(a + 1, b):
            px, py = points[i][0] - ax, points[i][1] - ay
            t = 0.0 if size == 0.0 else max(0.0, min(1.0, (px * dx + py * dy) / size))
            d = (px - t * dx) ** 2 + (py - t * dy) ** 2
            if d > worst:
                worst, at = d, i
        if at:
            keep.add(at)
            stack += [(a, at), (at, b)]
    return [points[i] for i in sorted(keep)]


def lines_of(name: str) -> dict[tuple, tuple[int, list[tuple[float, float]]]]:
    a = Area(name)
    out = {}
    for el in overpass.fetch(f"map_{name}_lines", LINES, bbox(a)):
        kind = next(CLASS_OF[el["tags"][k]] for k in ("highway", "waterway", "railway", "aerialway") if el["tags"].get(k) in CLASS_OF)
        if el["tags"].get("tunnel") in ("culvert", "yes") and kind in (RIVER, STREAM):
            continue
        out["way", el["id"]] = kind, simplify(utm(el["geometry"]), 3.0)
    for el in overpass.fetch(f"map_{name}_waters", WATERS, bbox(a)):
        rings = [el["geometry"]] if el["type"] == "way" else [m["geometry"] for m in el["members"] if m["type"] == "way" and m["role"] != "inner" and m.get("geometry")]
        for i, ring in enumerate(close([[(p["lat"], p["lon"]) for p in r] for r in rings])):
            shore = simplify([btr.latlon_to_utm34n(*p) for p in ring[: len(ring) // 2 + 1]], 2.0)[:-1] + simplify([btr.latlon_to_utm34n(*p) for p in ring[len(ring) // 2 :]], 2.0)
            if len(shore) > 3:
                out[el["type"], el["id"], i] = SHORE, shore
    return out


def close(parts: list[list]) -> list[list]:
    """Joins pieces of shores to closed rings."""
    rings, parts = [], [p for p in parts if len(p) > 1]
    while parts:
        ring = parts.pop()
        while ring[0] != ring[-1]:
            i = next((i for i, p in enumerate(parts) if ring[-1] in (p[0], p[-1])), None)
            if i is None:
                break
            p = parts.pop(i)
            ring = ring + (p[1:] if p[0] == ring[-1] else p[-2::-1])
        if ring[0] == ring[-1]:
            rings.append(ring)
    return rings


def lines(areas: list[Area]) -> None:
    found = {}
    with concurrent.futures.ProcessPoolExecutor(5) as ex:
        for part in ex.map(lines_of, [a.dir.name for a in areas]):
            found.update(part)
    out, count, points = bytearray(), 0, 0
    for kind, line in sorted(found.values(), key=lambda v: v[0]):
        line = [(round(e), round(n)) for e, n in (line if kind == SHORE else dense_enough(line))]
        for i in range(0, len(line) - 1, 60000):
            part = line[i : i + 60001]
            out += struct.pack(">BHii", kind, len(part), *part[0]) + b"".join(struct.pack(">hh", q[0] - p[0], q[1] - p[1]) for p, q in zip(part, part[1:]))
            count, points = count + 1, points + len(part)
    (OUT / "lines.dat").write_bytes(struct.pack(">ii", count, points) + out)
    print(f"[LINES] {count} lines, {points} points, {len(out) // 1024} KB, packed {len(zlib.compress(bytes(out))) // 1024} KB", flush=True)


def dense_enough(line: list[tuple[float, float]]) -> list[tuple[float, float]]:
    return dense(line, 30000.0)  # steps are stored in 16 bits


# --- cover and overview ------------------------------------------------------------------------------------------

BLOCK = 256  # cells of a packed block


def blocks(data: bytes, w: int, h: int) -> bytes:
    """Squares of 256 x 256 cells packed one by one, with their positions first, so that the app unpacks only what it shows."""
    packed = []
    for z in range(0, h, BLOCK):
        for x in range(0, w, BLOCK):
            rows = [data[r * w + x : r * w + min(w, x + BLOCK)].ljust(BLOCK, b"\0") for r in range(z, min(h, z + BLOCK))]
            packed.append(zlib.compress(b"".join(rows).ljust(BLOCK * BLOCK, b"\0"), 9))
    ends, end = [], 0
    for p in packed:
        end += len(p)
        ends.append(end)
    return struct.pack(">iii", w, h, len(packed)) + struct.pack(f">{len(ends)}i", *ends) + b"".join(packed)


def cover_of(name: str) -> str:
    a = Area(name)
    w, h = (round(s / 10.0) for s in a.size)
    if (a.dir / "cover.bin").exists():  # the game has it by two heights of its terrain
        raw = zlib.decompress((a.dir / "cover.bin").read_bytes())
        k = round(10.0 / (2 * a.step))
        cells = raw if k == 1 else b"".join(raw[r * k * w * k : (r * k + 1) * w * k][::k] for r in range(h))
    else:
        grid = range_dem.Grid(a.meta["e0"] - a.size[0] / 2, a.meta["n0"] - a.size[1] / 2, w // 512, h // 512, 5.0)
        found = range_osm.fetch(f"{name}_cover", bbox(a), range_dem.CACHE_DIR, range_osm.COVER_QUERY)
        cells = bytes(c or range_cover.FIELD for c in range_cover.rasterize(grid, found))
    assert len(cells) == w * h
    # Seen from afar: a height and the most usual cover of every 40 m
    k, t = round(40.0 / a.step), a.meta["tiles"]
    ow, oh = w // 4, h // 4
    high = array.array("H", bytes(2 * ow * oh))
    for tz in range(t[1]):
        for tx in range(t[0]):
            tile, n = a.tile(tx, tz), TILE_N // k
            for r in range(n):
                for c in range(n):
                    high[(tz * n + r) * ow + tx * n + c] = round(tile[r * k * TILE_N + c * k] * 10)
    rough = bytes(collections.Counter(cells[(r * 4 + i) * w + c * 4 + j] for i in (0, 2) for j in (0, 2)).most_common(1)[0][0] for r in range(oh) for c in range(ow))
    overview = zlib.compress(rough, 9)
    heights = range_dem.pack_u16(list(high), ow)
    (OUT / f"{name}.dat").write_bytes(struct.pack(">iiii", ow, oh, len(heights), len(overview)) + heights + overview + blocks(cells, w, h))
    return f"[COVER] {name}: {(OUT / f'{name}.dat').stat().st_size // 1024} KB, heights {len(heights) // 1024} KB, forest {100 * cells.count(range_cover.FOREST) // len(cells)} %"


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    wanted = sys.argv[1:] or ["network", "lines", "cover"]
    areas = [Area(m) for m in MAPS]
    if "network" in wanted:
        network(areas)
    if "lines" in wanted:
        lines(areas)
    if "cover" in wanted:
        with concurrent.futures.ProcessPoolExecutor(5) as ex:
            for text in ex.map(cover_of, MAPS):
                print(text, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
