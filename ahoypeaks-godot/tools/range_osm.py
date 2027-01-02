"""OpenStreetMap side of build_range_map.py: download, national border and the hiking network."""

from __future__ import annotations

import json
import math
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

import build_tatry_route as btr

USER_AGENT = "trail-map-builder/1.0"
QUERY = """[out:json][timeout:170];
(
  relation["route"="hiking"]({b});
  way["highway"~"^(service|track|unclassified|path|footway|steps|via_ferrata|primary|secondary|tertiary)$"]({b});
  way["natural"="water"]({b});
  relation["natural"="water"]({b});
  node["waterway"="waterfall"]({b});
  nwr["tourism"~"^(alpine_hut|wilderness_hut|hotel|chalet)$"]["name"]({b});
  node["natural"~"^(peak|saddle)$"]({b});
  node["mountain_pass"="yes"]({b});
  node["information"="guidepost"]({b});
  node["place"~"^(village|hamlet|suburb|town|locality|isolated_dwelling)$"]["name"]({b});
  node["railway"~"^(station|halt|tram_stop)$"]["name"]({b});
  way["boundary"="administrative"]["admin_level"="2"]({b});
);
out body;
>;
out skel qt;
"""

# Lifts and masts, asked for separately so that the older downloads stay valid
LIFT_QUERY = """[out:json][timeout:170];
(
  way["aerialway"~"^(cable_car|gondola|mixed_lift|chair_lift)$"]({b});
  nwr["aerialway"="station"]({b});
  way["railway"="funicular"]({b});
  nwr["man_made"~"^(mast|communications_tower|tower)$"]({b});
  nwr["natural"="cave_entrance"]["name"]({b});
);
out body;
>;
out skel qt;
"""

COVER_QUERY = """[out:json][timeout:170];
(
  wr["natural"~"^(wood|scrub|heath|grassland|fell|tundra|bare_rock|scree|shingle|rock|wetland)$"]({b});
  wr["landuse"~"^(forest|meadow|grass|farmland|farmyard|orchard|residential|commercial|industrial|retail|recreation_ground|construction)$"]({b});
);
out body;
>;
out skel qt;
"""


class Osm:
    def __init__(self, data: dict[str, Any]) -> None:
        self.nodes: dict[int, dict[str, Any]] = {}
        self.ways: dict[int, dict[str, Any]] = {}
        self.relations: list[dict[str, Any]] = []
        for el in data["elements"]:
            # Overpass lists a tagged element again without tags when another one uses it; keep the tagged copy
            if el["type"] == "node":
                if el["id"] not in self.nodes or el.get("tags"):
                    self.nodes[el["id"]] = el
            elif el["type"] == "way":
                if el["id"] not in self.ways or el.get("tags"):
                    self.ways[el["id"]] = el
            else:
                self.relations.append(el)
        self._utm: dict[int, tuple[float, float]] = {}

    def utm(self, node_id: int) -> tuple[float, float] | None:
        """UTM 34N position of a node, None when the node is not in the download."""
        if node_id not in self._utm:
            nd = self.nodes.get(node_id)
            if nd is None:
                return None
            self._utm[node_id] = btr.latlon_to_utm34n(nd["lat"], nd["lon"])
        return self._utm[node_id]

    def line(self, node_ids: list[int]) -> list[tuple[float, float]]:
        return [p for i in node_ids if (p := self.utm(i)) is not None]


def fetch(name: str, bbox: tuple[float, float, float, float], cache_dir: Path, query: str = QUERY) -> Osm:
    path = cache_dir / f"overpass_range_{name}.json"
    if path.exists():
        print(f"[OSM] Cached {path}", flush=True)
        return Osm(json.loads(path.read_text(encoding="utf-8")))
    body = urllib.parse.urlencode({"data": query.format(b=",".join(str(v) for v in bbox))}).encode()
    error: Exception | None = None
    for attempt in range(1, 4):
        for url in btr.OVERPASS_URLS:
            try:
                req = urllib.request.Request(url, data=body, headers={"User-Agent": USER_AGENT})
                raw = urllib.request.urlopen(req, timeout=190).read()
                data = json.loads(raw)
                if data.get("remark") or not data.get("elements"):
                    raise ValueError(f"incomplete answer: {data.get('remark')}")
                path.write_bytes(raw)
                print(f"[OSM] {len(data['elements'])} elements", flush=True)
                return Osm(data)
            except Exception as exc:  # try the other server, then wait and repeat
                error = exc
        time.sleep(5 * attempt)
    raise RuntimeError(f"Overpass failed: {error}")


class Country:
    """The part of the map on the Slovak side: everything south of the northern border line."""

    def __init__(self, osm: Osm, n_top: float) -> None:
        ways = [w["nodes"] for w in osm.ways.values() if w.get("tags", {}).get("admin_level") == "2" and w["tags"].get("boundary") == "administrative"]
        self.border: list[tuple[float, float]] = []
        if ways:
            chain = max(btr.chain_ways(ways), key=len)
            self.border = osm.line(chain)
            if self.border[0][0] > self.border[-1][0]:
                self.border.reverse()
        if self.border:
            # An end of the border that leaves the map over its top edge (n_top) has only Slovakia beside it
            far = 200000.0
            (e_w, n_w), (e_e, n_e) = self.border[0], self.border[-1]
            west = [(e_w - far, n_w + far), (e_w, n_w + far)] if n_w > n_top else [(e_w - far, n_w)]
            east = [(e_e, n_e + far), (e_e + far, n_e + far)] if n_e > n_top else [(e_e + far, n_e)]
            self._poly = [(e_w - far, n_w - far), *west, *self.border, *east, (e_e + far, n_w - far)]
            # Edges by 256 m bands of northing, so that a test does not walk the whole border
            self._bands: dict[int, list[tuple[float, float, float, float]]] = {}
            for (x0, y0), (x1, y1) in zip(self._poly, self._poly[1:] + self._poly[:1]):
                if y0 != y1:
                    for k in range(int(min(y0, y1) // 256), int(max(y0, y1) // 256) + 1):
                        self._bands.setdefault(k, []).append((x0, y0, x1, y1))

    def inside(self, e: float, n: float) -> bool:
        if not self.border:
            return True
        hit = False
        for x0, y0, x1, y1 in self._bands.get(int(n // 256), ()):
            if (y0 > n) != (y1 > n) and e < (x1 - x0) * (n - y0) / (y1 - y0) + x0:
                hit = not hit
        return hit


def dist(a: tuple[float, float], b: tuple[float, float]) -> float:
    return math.hypot(a[0] - b[0], a[1] - b[1])
