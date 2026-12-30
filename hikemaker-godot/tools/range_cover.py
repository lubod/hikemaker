"""Land cover of a map (forest, dwarf pine, meadow, rock ...) from OpenStreetMap polygons, used by build_range_map.py."""

from __future__ import annotations

import array
from typing import Any

import range_dem
import range_osm

UNKNOWN, FOREST, SCRUB, GRASS, SCREE, ROCK, FIELD, BUILT = range(8)  # RangeTerrain.Cover in the game has the same order
CELL = 2  # terrain vertices per cover cell

CLASS_OF = {
    "wood": FOREST, "forest": FOREST, "scrub": SCRUB, "heath": GRASS, "grassland": GRASS, "fell": GRASS, "tundra": GRASS, "wetland": GRASS,
    "scree": SCREE, "shingle": SCREE, "bare_rock": ROCK, "rock": ROCK, "meadow": FIELD, "grass": FIELD, "farmland": FIELD, "orchard": FIELD,
    "recreation_ground": FIELD, "farmyard": BUILT, "residential": BUILT, "commercial": BUILT, "industrial": BUILT, "retail": BUILT, "construction": BUILT,
}


def _outlines(osm: range_osm.Osm) -> list[tuple[int, list[list[int]]]]:
    out = []

    def cls(tags: dict[str, Any]) -> int:
        return CLASS_OF.get(tags.get("natural", ""), CLASS_OF.get(tags.get("landuse", ""), UNKNOWN))

    for w in osm.ways.values():
        c = cls(w.get("tags", {}))
        if c and w["nodes"][0] == w["nodes"][-1]:
            out.append((c, [w["nodes"]]))
    for r in osm.relations:
        c = cls(r["tags"])
        if c:
            # Outer and inner rings together: the even-odd rule below leaves the holes open
            out.append((c, [osm.ways[m["ref"]]["nodes"] for m in r["members"] if m["type"] == "way" and m["ref"] in osm.ways]))
    return out


def rasterize(grid: range_dem.Grid, osm: range_osm.Osm) -> bytearray:
    w, h, cell = grid.w // CELL, grid.h // CELL, grid.spacing * CELL
    shapes = []
    for c, lines in _outlines(osm):
        edges: list[tuple[float, float, float, float]] = []
        for nodes in lines:
            pts = [((e - grid.e_min) / cell - 0.5, (grid.n_max - n) / cell - 0.5) for e, n in osm.line(nodes)]
            edges += [(a[0], a[1], b[0], b[1]) for a, b in zip(pts, pts[1:]) if a[1] != b[1]]
        if edges:
            size = (max(max(e[0], e[2]) for e in edges) - min(min(e[0], e[2]) for e in edges)) * (max(max(e[1], e[3]) for e in edges) - min(min(e[1], e[3]) for e in edges))
            shapes.append((size, c, edges))
    shapes.sort(key=lambda s: -s[0])  # small areas lie on top of the large ones around them
    out = bytearray(w * h)
    for _, c, edges in shapes:
        rows: dict[int, list[float]] = {}
        for x0, y0, x1, y1 in edges:
            if y0 > y1:
                x0, y0, x1, y1 = x1, y1, x0, y0
            for y in range(max(0, -int(-y0 // 1)), min(h, -int(-y1 // 1))):
                rows.setdefault(y, []).append(x0 + (y - y0) * (x1 - x0) / (y1 - y0))
        for y, xs in rows.items():
            xs.sort()
            for a, b in zip(xs[::2], xs[1::2]):
                lo, hi = max(0, -int(-a // 1)), min(w, -int(-b // 1))
                if hi > lo:
                    out[y * w + lo : y * w + hi] = bytes((c,)) * (hi - lo)
    return out


def fill_unknown(grid: range_dem.Grid, cover: bytearray, dem: array.array, offset: float) -> float:
    """Places nobody has mapped get the cover usual for their altitude and slope; returns their share."""
    w, gw, s = grid.w // CELL, grid.w, grid.spacing
    count = 0
    for i, c in enumerate(cover):
        if c:
            continue
        count += 1
        x, z = min(i % w * CELL, gw - 3), min(i // w * CELL, grid.h - 3)
        at = z * gw + x
        asl = dem[at] - offset
        slope = max(abs(dem[at + 2] - dem[at]), abs(dem[at + 2 * gw] - dem[at])) / (2 * s)
        if asl < 900.0:
            cover[i] = FIELD
        elif asl < 1520.0:
            cover[i] = FOREST
        elif slope > 0.95:
            cover[i] = ROCK
        elif asl < 1780.0:
            cover[i] = SCRUB
        else:
            cover[i] = SCREE if slope > 0.7 or asl > 2150.0 else GRASS
    return count / len(cover)

