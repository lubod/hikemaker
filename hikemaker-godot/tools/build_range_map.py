#!/usr/bin/env python3
"""Build a real 1:1 map of a whole mountain range from open data (standard library only).

Sources: ÚGKK SR DMR 5.0 (CC BY 4.0) and AWS Terrain Tiles for the elevation, OpenStreetMap (ODbL) for the rest.
Everything on the map comes from the data by itself. RANGES below only holds the extent, the famous summits
without a marked trail, and corrections.

Usage: build_range_map.py [tatry | nizke_tatry | slovensky_raj] [--content-only]
--content-only keeps the terrain files and rebuilds just map.json.

Output in assets/terrain/<range>/: map.json, dem_<x>_<z>.bin (1024 x 1024 heights each), horizon_<ring>.bin, cover.bin
"""

from __future__ import annotations

import argparse
import array
import heapq
import json
import math
import re
import sys
import time
import unicodedata
import zlib
from pathlib import Path
from typing import Any

import build_tatry_route as btr
import range_cover
import range_dem
import range_gorge
import range_osm
from range_osm import dist

COLORS = ("red", "blue", "green", "yellow")
ASL_BASE = 920.0  # height above sea level of world y = 0
EDGE = 150.0  # metres at the edge of the map without content
PAVED = {"asphalt", "paved", "concrete", "concrete:plates", "paving_stones", "sett"}

RANGES: dict[str, dict[str, Any]] = {
    "tatry": {
        "region_name": "Západné a Vysoké Tatry (1:1)",
        "bbox": (49.085, 19.53, 49.300, 20.400),
        "e_min": 394500.0,
        "n_min": 5439000.0,
        "tiles": (12, 4),
        "spacing": 5.0,
        "geoid": 40.5,
        "default_spawn": "sliezsky_dom",
        "summits": (
            "Gerlachovský štít", "Lomnický štít", "Ľadový štít", "Pyšný štít", "Kežmarský štít", "Vysoká", "Končistá", "Baranie rohy",
            "Bradavica", "Gánok", "Javorový štít", "Čierny štít", "Prostredný hrot", "Široká", "Satan", "Hrubý vrch", "Furkotský štít",
            "Ždiarska vidla", "Havran", "Muráň", "Bujačí vrch", "Kolový štít", "Ostrý štít", "Svišťový štít", "Batizovský štít",
        ),
        # Tourist huts that OpenStreetMap lists as hotels
        "huts": ("Sliezsky dom",),
        "hut_styles": {
            "Rainerova chata": "rainer", "Zamkovského chata": "zamkovskeho", "Téryho chata": "teryho",
            "Zbojnícka chata": "zbojnicka", "Bilíkova chata": "hrebienok",
        },
        # Ids of the former tatry_full map, so that discovered places stay discovered
        "ids": {
            "Tatranská Polianka": "polianka", "Zamkovského chata": "zamkovskeho", "Rainerova chata": "rainerova_chata",
            "Gerlachovský štít": "gerlach", "Kvetnica": "kvetnica",
        },
        "names": {
            "Tatranská polianka": "Tatranská Polianka", "Horský hotel Popradské pleso": "Chata pri Popradskom plese", "Pod Ostrvou": "Sedlo pod Ostrvou",
            "Vysoké Tatry": "",  # the town as a whole, its parts are there on their own
            "sedlo Váha": "Sedlo Váha", "Plesnivec": "Chata Plesnivec", "Horský hotel Sliezsky dom": "Sliezsky dom",
        },
        "subtitles": {
            "Gerlachovský štít": "Najvyšší vrchol Slovenska", "Lomnický štít": "Druhý najvyšší štít Slovenska", "Kriváň": "Národný vrchol Slovenska",
            "Rysy": "Najvyšší vrchol so značenou trasou", "Rainerova chata": "Najstaršia chata vo Vysokých Tatrách",
            "Chata pod Rysmi": "Najvyššie položená chata na Slovensku", "Téryho chata": "Chata pri Piatich Spišských plesách",
            "Priečne sedlo": "Sedlo s reťazami medzi Studenými dolinami", "Veľké Hincovo pleso": "Najväčšie a najhlbšie pleso slovenských Tatier",
            "Východná Vysoká": "Vyhliadkový štít nad Poľským hrebeňom", "Sliezsky dom": "Horský hotel pri Velickom plese",
        },
        "buildings": [
            {"type": "sliezsky_dom", "name": "Horský hotel Sliezsky dom", "lat": 49.1559778, "lon": 20.1565107, "yaw": -1.42},
        ],
    },
    "nizke_tatry": {
        "region_name": "Nízke Tatry (1:1)",
        "bbox": (48.800, 19.180, 49.070, 20.265),
        "e_min": 368000.0,
        "n_min": 5408600.0,
        "tiles": (15, 5),
        "spacing": 5.0,
        "geoid": 43.9,
        "default_spawn": "chopok",
        "summits": (),
        "huts": ("Kosodrevina", "Rotunda", "Horská chata Smrekovica"),
        "shelters": ("Ramža (útulňa)", "Hiadeľské sedlo"),
        "caves": ("Demänovská jaskyňa Slobody", "Demänovská ľadová jaskyňa", "Bystrianska jaskyňa"),
        "lifts": True,
        "hut_styles": {},
        "ids": {
            "Chata M. R. Štefánika": "stefanikova_chata", "Kamenná chata pod Chopkom": "kamenna_chata", "Útulňa Ďurková": "durkova", "Útulňa Andrejcová": "andrejcova",
            "Útulňa Ramža": "ramza",
        },
        "names": {
            "Chata generála Milana Rastislava Štefánika": "Chata M. R. Štefánika", "Chata pod Kráľovou Hoľou": "Chata pod Kráľovou hoľou",
            "Útulňa Ďurková pod Chabencom": "Útulňa Ďurková", "Ramža (útulňa)": "Útulňa Ramža", "Demänovská jaskyňa Slobody": "Demänovská jaskyňa slobody",
            "Závadka nad Hronom obec": "Závadka nad Hronom", "Závadka nad Hronom zastávka": "", "Telgárt penzión": "", "Hotel Rotunda": "Rotunda na Chopku",
            "sedlo Teplice": "Sedlo Teplice", "sedlo Zámostskej hole": "Sedlo Zámostskej hole", "sedlo Latiborskej hole": "Sedlo Latiborskej hole",
            "pod Vtáčnikom": "Pod Vtáčnikom", "pod Kohútom": "Pod Kohútom", "Hasičská nádrž": "", "Nápustný objekt - Bauková": "", "Sedlo": "",
            "Hnusnô I.": "", "Hnusnô II.": "", "Ostredok - južný vrchol": "",
        },
        "subtitles": {
            "Ďumbier": "Najvyšší vrchol Nízkych Tatier", "Chopok": "Vrchol na hlavnom hrebeni, lanovky z oboch strán",
            "Kráľova hoľa": "Vrchol s vysielačom, pod ním prameň Hrona", "Kamenná chata pod Chopkom": "Chata na hrebeni pod vrcholom Chopku",
            "Chata M. R. Štefánika": "Chata pod Ďumbierom", "Demänovská jaskyňa slobody": "Sprístupnená jaskyňa",
            "Demänovská ľadová jaskyňa": "Sprístupnená jaskyňa", "Bystrianska jaskyňa": "Sprístupnená jaskyňa",
        },
        "buildings": [
            {"type": "transmitter", "name": "Vysielač Kráľova hoľa", "osm_way": 881453540, "height": 137},
        ],
    },
    "slovensky_raj": {
        "region_name": "Slovenský raj (1:1)",
        "bbox": (48.840, 20.215, 49.010, 20.565),
        "e_min": 446500.0,
        "n_min": 5410700.0,
        "tiles": (8, 6),
        "spacing": 2.5,  # the floors of the gorges are only 5 to 10 m wide
        "geoid": 42.7,
        "default_spawn": "podlesok",
        "trail_step": 6.0,
        # How far the line of a trail may move to the floor of the gorge, and half of the width of the bigger streams
        "gorges": {"side": 2.5, "streams": {"Suchá Belá": 0.8, "Veľká Biela voda": 1.7, "Biela voda": 1.5, "Sokolí potok": 1.1, "Biely potok": 1.1, "Lesnica": 1.2}},
        "summits": (),
        "huts": ("Geravy",),
        "lifts": True,
        "hut_styles": {},
        "ids": {"Suchá Belá, dolný koniec": "sucha_bela", "Veľký Sokol, dolný koniec": "velky_sokol", "Kyseľ, dolný koniec": "kysel", "Piecky, dolný koniec": "piecky"},
        # Guideposts that are a place on their own: name, category
        "posts": {
            "Podlesok, parkovisko": ("Podlesok", "start"), "Podlesok, ATC": ("Suchá Belá, dolný koniec", "start"), "Suchá Belá, záver": ("Suchá Belá, horný koniec", "sight"),
            "Píla, Piecky": ("Piecky, dolný koniec", "start"), "Piecky, vrch": ("Piecky, horný koniec", "sight"), "Sokol, hor.": ("Veľký Sokol, dolný koniec", "start"),
            "Kyseľ, ústie": ("Kyseľ, dolný koniec", "sight"), "Sokolia dolina, ústie": ("Sokolia dolina, dolný koniec", "sight"),
            "Sokolia Dolina, záver": ("Sokolia dolina, horný koniec", "sight"), "Kláštorská roklina, ústie": ("Kláštorská roklina, dolný koniec", "sight"),
            "Zejmarská roklina, ústie": ("Zejmarská roklina, dolný koniec", "start"), "Hrdlo Hornádu": ("Hrdlo Hornádu", "sight"), "Letanovský mlyn": ("Letanovský mlyn", "start"),
            "Čingov, centrum": ("Čingov", "start"), "Tomášovský výhľad": ("Tomášovský výhľad", "sight"), "Kláštorisko, chata": ("Kláštorisko", "hut"),
            "Stratenský kaňon": ("Stratenský kaňon", "sight"), "Dobšinská ľadová jaskyňa": ("Dobšinská ľadová jaskyňa", "sight"), "Sovia skala": ("Sovia skala", "sight"),
            "Gačovská skala": ("Gačovská skala", "peak"), "Klauzy": ("Klauzy", "sight"),
        },
        # Waterfalls of the same name in different gorges
        "nodes": {
            1635510057: "Machový vodopád (Kláštorská roklina)", 11453134037: "Machový vodopád (Kyseľ)", 2781305886: "Veľký vodopád (Piecky)",
            5997903057: "Veľký vodopád (Veľký Sokol)", 9851063511: "Malý vodopád (Veľký Sokol)", 11453134038: "Malý vodopád (Kyseľ)",
        },
        "names": {"Dobšinská Ľadová Jaskyňa": "", "Mlynky zastávka": "", "Sedlo Čertova Hlava": "Sedlo Čertova hlava", "Nálepkove vodopády": "Nálepkove vodopády (Zejmarská roklina)"},
        "subtitles": {
            "Suchá Belá, dolný koniec": "Najnavštevovanejšia roklina, vstup len zdola", "Suchá Belá, horný koniec": "Koniec rokliny, zostup cez Kláštorisko",
            "Piecky, dolný koniec": "Vstup do rokliny Piecky", "Veľký Sokol, dolný koniec": "Vstup do najdlhšej rokliny", "Kyseľ, dolný koniec": "Vstup do rokliny Kyseľ",
            "Sokolia dolina, dolný koniec": "Vstup k Závojovému vodopádu", "Závojový vodopád": "Najvyšší vodopád Slovenského raja",
            "Kláštorská roklina, dolný koniec": "Vstup do Kláštorskej rokliny", "Zejmarská roklina, dolný koniec": "Vstup do Zejmarskej rokliny",
            "Hrdlo Hornádu": "Začiatok Prielomu Hornádu", "Letanovský mlyn": "Mostík na konci Prielomu Hornádu", "Tomášovský výhľad": "Skalná vyhliadka nad údolím Hornádu",
            "Kláštorisko": "Chata pri ruinách kartuziánskeho kláštora", "Dobšinská ľadová jaskyňa": "Pamiatka svetového dedičstva UNESCO", "Stratenský kaňon": "Kaňon Hnilca",
            "Podlesok": "Východisko do Suchej Belej a Prielomu Hornádu", "Čingov": "Východisko na východe Slovenského raja", "Geravy": "Náhorná planina, sedačková lanovka z Dediniek",
        },
        "buildings": [],
    },
}

CATEGORY_LABEL = {"hut": "Chata", "peak": "Vrchol", "pass": "Sedlo", "water": "Pleso", "fall": "Vodopád", "start": "Východisko túr", "sight": "Zaujímavosť", "shelter": "Útulňa"}
HUT_SIZE = {"hrebienok": (20.8, 14.2), "rainer": (13.3, 10.7), "utulna": (9.8, 8.6)}  # with the plinth, see BuildingSystem.place_alpine_chata
ICE = re.compile(r"\b(ľad|lad|ľadopád|ľadopad)\b", re.I)


def slug(name: str) -> str:
    text = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "_", text).strip("_")


def walk_minutes(length: float, up: float, down: float, tags: dict[str, str]) -> float:
    """An estimate of the walking time on the yellow signs, slower on ground that is hard to walk."""
    slower = {"demanding_mountain_hiking": 1.3, "alpine_hiking": 1.5, "demanding_alpine_hiking": 1.7}.get(tags.get("sac_scale", ""), 1.0)
    return (length / 78.0 + up / 10.5 + down / 28.0) * slower


class Index:
    """Nearest point lookup on a 100 m grid."""

    def __init__(self, items: list[tuple[tuple[float, float], Any]]) -> None:
        self.cells: dict[tuple[int, int], list[tuple[tuple[float, float], Any]]] = {}
        for p, v in items:
            self.cells.setdefault((int(p[0] // 100), int(p[1] // 100)), []).append((p, v))

    def near(self, p: tuple[float, float], radius: float) -> list[tuple[float, Any]]:
        k, cx, cy = int(radius // 100) + 1, int(p[0] // 100), int(p[1] // 100)
        found = [(dist(p, q), v) for x in range(cx - k, cx + k + 1) for y in range(cy - k, cy + k + 1) for q, v in self.cells.get((x, y), ())]
        return sorted((f for f in found if f[0] <= radius), key=lambda f: f[0])


class RangeMap:
    def __init__(self, name: str, content_only: bool) -> None:
        self.name, self.cfg = name, RANGES[name]
        c = self.cfg
        self.grid = range_dem.Grid(c["e_min"], c["n_min"], *c["tiles"], c["spacing"])
        self.offset = ASL_BASE + c["geoid"]
        self.out = btr.OUT_DIR / name
        self.out.mkdir(parents=True, exist_ok=True)
        range_dem.CACHE_DIR.mkdir(parents=True, exist_ok=True)
        self.osm = range_osm.fetch(name, c["bbox"], range_dem.CACHE_DIR)
        self.lift_osm = range_osm.fetch(f"{name}_lifts", c["bbox"], range_dem.CACHE_DIR, range_osm.LIFT_QUERY) if c.get("lifts") else None
        self.country = range_osm.Country(self.osm, self.grid.n_max)
        self.gorges = range_gorge.Gorges(self) if "gorges" in c else None
        self.dem = self._elevation(content_only)

    # --- elevation ---------------------------------------------------------------------------------------------

    def _elevation(self, content_only: bool) -> array.array:
        cache = range_dem.CACHE_DIR / f"{self.name}_filled.f32"
        dem = array.array("f")
        if content_only and cache.exists():
            dem.frombytes(cache.read_bytes())
            return dem
        t0 = time.monotonic()
        jobs = range_dem.source_jobs(self.grid, self.country.inside)
        dem = range_dem.resample(self.grid, range_dem.download_sources(self.grid, jobs))
        print(f"[DEM] Resampled to {self.grid.w} x {self.grid.h} ({time.monotonic() - t0:.0f} s)", flush=True)
        filled = range_dem.fill_abroad(self.grid, dem, self.cfg["geoid"])
        print(f"[DEM] {100.0 * filled / len(dem):.1f} % filled from the coarse data ({time.monotonic() - t0:.0f} s)", flush=True)
        cache.write_bytes(dem.tobytes())
        return dem

    def height(self, x: float, z: float) -> float:
        """World height; the same two triangles as in TerrainSystem.get_terrain_height."""
        g = self.grid
        fx = min(max((x + g.size_x * 0.5) / g.spacing, 0.0), g.w - 1.001)
        fz = min(max((z + g.size_z * 0.5) / g.spacing, 0.0), g.h - 1.001)
        c, r = int(fx), int(fz)
        tx, tz, at = fx - c, fz - r, r * g.w + c
        h00, h11 = self.dem[at], self.dem[at + g.w + 1]
        if tx >= tz:
            h10 = self.dem[at + 1]
            return h00 + (h10 - h00) * tx + (h11 - h10) * tz - self.offset
        h01 = self.dem[at + g.w]
        return h00 + (h01 - h00) * tz + (h11 - h01) * tx - self.offset

    def asl(self, p: tuple[float, float]) -> float:
        return self.height(*p) + ASL_BASE

    def world(self, node_id: int) -> tuple[float, float] | None:
        p = self.osm.utm(node_id)
        return None if p is None else self.grid.to_world(*p)

    def on_map(self, p: tuple[float, float], margin: float = EDGE) -> bool:
        return abs(p[0]) < self.grid.size_x * 0.5 - margin and abs(p[1]) < self.grid.size_z * 0.5 - margin

    def at_home(self, p: tuple[float, float], slack: float = 0.0) -> bool:
        e, n = p[0] + self.grid.e0, self.grid.n0 - p[1]
        return self.country.inside(e, n) or (slack > 0.0 and any(self.country.inside(e + a, n + b) for a, b in ((slack, 0), (-slack, 0), (0, slack), (0, -slack))))

    # --- hiking network ------------------------------------------------------------------------------------------

    def build_network(self) -> None:
        """Marked ways inside the country; a way shared by several routes is kept once with all its colours."""
        ways: dict[int, dict[str, Any]] = {}
        for rel in self.osm.relations:
            tags = rel.get("tags", {})
            if tags.get("route") != "hiking":
                continue
            color = (tags.get("osmc:symbol") or tags.get("colour") or "").split(":")[0].lower()
            if color not in COLORS:
                color = ""  # long-distance route without its own marking on Slovak trails
            rank = {"nwn": 0, "rwn": 1}.get(tags.get("network", ""), 2) if color else 9
            name = (tags.get("name") or tags.get("description") or "").replace(" - ", " – ").strip()
            for m in rel["members"]:
                if m["type"] == "way" and m["ref"] in self.osm.ways:
                    w = ways.setdefault(m["ref"], {"colors": set(), "names": []})
                    if color:
                        w["colors"].add(color)
                        w["names"].append((rank, color, name or btr.COLOR_NAMES[color]))
        self.ways: list[dict[str, Any]] = []
        for wid, w in ways.items():
            if not w["colors"]:
                continue
            tags = self.osm.ways[wid].get("tags", {})
            run: list[int] = []
            nodes = self.osm.ways[wid]["nodes"]
            for i, nid in enumerate([*nodes, None]):
                p = self.world(nid) if nid is not None else None
                if p is not None and self.on_map(p) and self.at_home(p, 40.0):
                    run.append(nid)
                    if i < len(nodes) - 1:
                        continue
                if len(run) >= 2:
                    colors = [c for c in COLORS if c in w["colors"]]
                    paved = tags.get("surface") in PAVED or ("surface" not in tags and tags.get("highway") in ("primary", "secondary", "tertiary"))
                    name = min(n for n in w["names"] if n[1] == min(w["names"])[1])[2]
                    self.ways.append({"nodes": run, "colors": colors, "color": min(w["names"])[1], "name": name, "surface": "asphalt" if paved else "dirt", "tags": tags})
                run = []
        self.links: dict[int, list[tuple[int, float, float, float, str]]] = {}
        self.length = 0.0
        against = 1e5  # minutes; nobody is sent down a gorge that may be walked only upwards
        for w in self.ways:
            for a, b in zip(w["nodes"], w["nodes"][1:]):
                pa, pb = self.world(a), self.world(b)
                d = dist(pa, pb)
                rise = self.height(*pb) - self.height(*pa)
                self.length += d
                for s, t, r in ((a, b, rise), (b, a, -rise)):
                    extra = against if s == b and self.gorges and range_gorge.is_oneway(w["tags"]) else 0.0
                    self.links.setdefault(s, []).append((t, walk_minutes(d, max(0.0, r), max(0.0, -r), w["tags"]) + extra, d, r, w["color"]))
        self.net = Index([(self.world(n), n) for n in self.links])
        print(f"[OSM] {self.length / 1000.0:.1f} km of marked trails in {len(self.ways)} ways", flush=True)

    def trails(self) -> list[dict[str, Any]]:
        groups: dict[tuple, list[list[int]]] = {}
        edges: dict[tuple[int, int], dict[str, Any]] = {}
        for w in self.ways:
            oneway = self.gorges is not None and range_gorge.is_oneway(w["tags"])
            groups.setdefault((w["name"], w["color"], tuple(w["colors"]), w["surface"], oneway), []).append(w["nodes"])
            for a, b in zip(w["nodes"], w["nodes"][1:]):
                edges[a, b] = edges[b, a] = w
        out = []
        for (name, color, colors, surface, oneway), lists in sorted(groups.items()):
            forward = {e for nodes in lists for e in zip(nodes, nodes[1:])}
            for chain in btr.chain_ways(lists):
                if oneway:
                    along = sum(e in forward for e in zip(chain, chain[1:]))
                    if along * 2 < len(chain) - 1:
                        chain, along = chain[::-1], len(chain) - 1 - along
                    if along < len(chain) - 1:
                        print(f"  [CHECK] {name}: directions of the one-way parts do not agree")
                shape = self.gorges.trail(chain, edges, lambda n: len(self.links[n]) > 2) if self.gorges else {"points": self.thin(chain), "gaps": []}
                pts = [[round(p[0], 2), round(p[1], 2)] for p in shape["points"]]
                if len(pts) >= 2:
                    t = {"id": f"t{len(out)}", "name": name, "color": color, "surface": surface, "points": pts}
                    if len(colors) > 1:
                        t["colors"] = list(colors)
                    if oneway:
                        t["oneway"] = True
                    if shape["gaps"]:
                        t["gaps"] = shape["gaps"]  # ranges of points that lead over ladders and footbridges
                    out.append(t)
        return out

    def thin(self, chain: list[int], step: float = 11.0) -> list[list[float]]:
        """The points of a trail about `step` metres apart; junctions stay, so that trails meet in the same point."""
        out, walked = [self.world(chain[0])], 0.0
        for a, b in zip(chain, chain[1:]):
            p = self.world(b)
            walked += dist(self.world(a), p)
            if walked >= step or b == chain[-1] or len(self.links[b]) > 2:
                if dist(out[-1], p) > 0.3:
                    out.append(p)
                walked = 0.0
        return [[round(p[0], 2), round(p[1], 2)] for p in out]

    def travel(self, start: int, limit: float = 600.0) -> tuple[dict[int, float], dict[int, int]]:
        """Minutes to every node of the network and the previous node on the way."""
        best, prev, heap = {start: 0.0}, {}, [(0.0, start)]
        while heap:
            t, n = heapq.heappop(heap)
            if t > best[n] or t > limit:
                continue
            for m, dt, _, _, _ in self.links[n]:
                if t + dt < best.get(m, 1e9):
                    best[m], prev[m] = t + dt, n
                    heapq.heappush(heap, (t + dt, m))
        return best, prev

    # --- water ---------------------------------------------------------------------------------------------------

    def tarns(self) -> list[dict[str, Any]]:
        shapes = [(w["tags"], w["nodes"], w["id"]) for w in self.osm.ways.values() if w.get("tags", {}).get("natural") == "water"]
        for rel in self.osm.relations:
            if rel["tags"].get("natural") == "water":
                outer = [self.osm.ways[m["ref"]]["nodes"] for m in rel["members"] if m["type"] == "way" and m.get("role") != "inner" and m["ref"] in self.osm.ways]
                if outer:
                    shapes.append((rel["tags"], max(btr.chain_ways(outer), key=len), rel["id"]))
        found = []
        for tags, nodes, oid in shapes:
            poly = [p for n in (nodes[:-1] if nodes[0] == nodes[-1] else nodes) if (p := self.world(n)) is not None]
            if len(poly) < 4 or not all(self.on_map(p) for p in poly) or tags.get("water") in ("river", "stream", "wastewater", "basin", "pool"):
                continue
            cx, cz = sum(p[0] for p in poly) / len(poly), sum(p[1] for p in poly) / len(poly)
            radius = max(math.hypot(p[0] - cx, p[1] - cz) for p in poly)
            if radius < (14.0 if self.at_home((cx, cz)) else 60.0):
                continue
            poly = btr.simplify_poly(poly, 4.0)
            rim = sorted(self.height(*p) for p in poly)
            area = abs(sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(poly, poly[1:] + poly[:1]))) * 0.5
            if self.gorges and not tags.get("name") and area < 0.17 * math.pi * radius * radius and rim[len(rim) * 9 // 10] - rim[len(rim) // 10] > 1.5:
                continue  # the bed of a stream, drawn as its line
            level = rim[len(rim) // 3]
            if self.gorges:
                if tags.get("intermittent") == "yes":
                    continue
                # The laser measured the water itself; the banks of a reservoir are higher
                step = max(2.5, radius / 40.0)
                spots = [(cx + i * step, cz + j * step) for i in range(-40, 41) for j in range(-40, 41)]
                inside = sorted(self.height(*p) for p in spots if math.hypot(p[0] - cx, p[1] - cz) < radius and btr.point_in_poly(p[0], p[1], poly))
                if inside:
                    level = min(level, inside[len(inside) // 2])
            found.append({
                "id": f"tarn_{oid}", "name": self.cfg["names"].get(tags.get("name", ""), tags.get("name", "")), "center": [round(cx, 2), round(cz, 2)],
                "radius": round(radius, 2), "water_y": round(level, 2), "elev_asl": round(level + ASL_BASE, 1),
                "polygon": [[round(p[0], 2), round(p[1], 2)] for p in poly],
            })
        found.sort(key=lambda t: -t["radius"])
        return found

    def carve(self, tarns: list[dict[str, Any]]) -> None:
        g = self.grid
        for t in tarns:
            poly = t["polygon"]
            (cx, cz), rad = t["center"], t["radius"]
            level, depth = t["water_y"] + self.offset, min(4.2, max(1.6, rad * 0.045))
            edges = list(zip(poly, poly[1:] + poly[:1]))
            for r in range(int((cz - rad + g.size_z * 0.5) / g.spacing), int((cz + rad + g.size_z * 0.5) / g.spacing) + 2):
                z = r * g.spacing - g.size_z * 0.5
                for c in range(int((cx - rad + g.size_x * 0.5) / g.spacing), int((cx + rad + g.size_x * 0.5) / g.spacing) + 2):
                    x = c * g.spacing - g.size_x * 0.5
                    if not btr.point_in_poly(x, z, poly):
                        continue
                    k = min(1.0, self._shore((x, z), edges) / max(6.0, rad * 0.35))
                    self.dem[r * g.w + c] = min(self.dem[r * g.w + c], level - depth * k * k * (3.0 - 2.0 * k) - 0.35)

    @staticmethod
    def _shore(p: tuple[float, float], edges: list[tuple[Any, Any]]) -> float:
        near = 1e9
        for (ax, az), (bx, bz) in edges:
            vx, vz = bx - ax, bz - az
            k = max(0.0, min(1.0, ((p[0] - ax) * vx + (p[1] - az) * vz) / max(1e-6, vx * vx + vz * vz)))
            near = min(near, math.hypot(p[0] - ax - vx * k, p[1] - az - vz * k))
        return near

    def raise_dams(self, tarns: list[dict[str, Any]]) -> None:
        """The laser data has no dam walls, so a trail along one would lead through the water."""
        g = self.grid
        for w in self.ways:
            if w["tags"].get("bridge", "no") != "no":
                continue
            pts = [self.world(n) for n in w["nodes"]]
            for a, b in zip(pts, pts[1:]):
                n = max(1, math.ceil(dist(a, b) / g.spacing))
                for k in range(n + 1):
                    x, z = a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n
                    for t in tarns:
                        poly = t["polygon"]
                        if math.hypot(x - t["center"][0], z - t["center"][1]) > t["radius"] + 15.0:
                            continue
                        # Also the crest beside the water, but not a trail below the dam
                        if not btr.point_in_poly(x, z, poly) and (self.height(x, z) < t["water_y"] - 3.0 or self._shore((x, z), list(zip(poly, poly[1:] + poly[:1]))) > 15.0):
                            continue
                        c, r = round((x + g.size_x * 0.5) / g.spacing), round((z + g.size_z * 0.5) / g.spacing)
                        for i in range((r - 1) * g.w, (r + 2) * g.w, g.w):
                            for j in range(i + c - 1, i + c + 2):
                                self.dem[j] = max(self.dem[j], t["water_y"] + self.offset + 0.7)

    # --- places --------------------------------------------------------------------------------------------------

    def _named(self, test) -> list[tuple[str, tuple[float, float], dict[str, str]]]:
        out = []
        for el in [*self.osm.nodes.values(), *self.osm.ways.values()]:
            tags = el.get("tags")
            if not tags or not test(tags):
                continue
            pts = [self.world(el["id"])] if el["type"] == "node" else [p for n in el["nodes"] if (p := self.world(n)) is not None]
            if not pts:
                continue
            p = (sum(q[0] for q in pts) / len(pts), sum(q[1] for q in pts) / len(pts))
            if self.on_map(p, EDGE + 20.0) and self.at_home(p, 40.0):
                name = self.cfg.get("nodes", {}).get(el["id"], tags.get("name", ""))
                if " / " in name:  # border places carry both names; keep the Slovak one
                    name = tags.get("name:sk") or min(name.split(" / "), key=lambda n: sum(ch in "łńśźżąęćŁŚŹŻ" or n[i : i + 2] in ("rz", "cz", "sz") for i, ch in enumerate(n)))
                out.append((self.cfg["names"].get(name, name), p, tags))
        return out

    def lakeside(self, tarn: dict[str, Any]) -> tuple[float, float]:
        """The flattest dry spot 8 m from the shore."""
        c, poly = tarn["center"], tarn["polygon"]
        spots = []
        for x, z in poly:
            d = max(1.0, dist(c, (x, z)))
            p = (x + (x - c[0]) / d * 8.0, z + (z - c[1]) / d * 8.0)
            if not btr.point_in_poly(p[0], p[1], poly):
                spots.append((abs(self.height(*p) - tarn["water_y"] - 0.5), p))
        return min(spots)[1]

    def places(self, tarns: list[dict[str, Any]]) -> list[dict[str, Any]]:
        cfg = self.cfg
        self.posts = [(n, p, t) for n, p, t in self._named(lambda t: t.get("information") == "guidepost") if self.net.near(p, 30.0)]
        found: list[dict[str, Any]] = []

        def add(name: str, p: tuple[float, float], cat: str, ele: str | None, reach: float) -> None:
            if not name or any(f["name"] == name and dist(f["pos"], p) < 1500.0 for f in found):
                return
            near = self.net.near(p, reach)
            found.append({"name": name, "pos": p, "cat": cat, "ele": ele, "node": near[0][1] if near else None})

        huts = self._named(lambda t: t.get("tourism") == "alpine_hut" or (t.get("tourism") in ("hotel", "chalet") and any(h in t.get("name", "") for h in cfg["huts"])))
        for name, p, tags in huts:
            add(name, p, "hut", tags.get("ele"), 250.0)
        for name, p, tags in self.posts:
            if name in cfg.get("posts", ()):
                title, cat = cfg["posts"][name]
                add(title, p if cat == "hut" else self.world(self.net.near(p, 30.0)[0][1]), cat, tags.get("ele"), 60.0)
        # Simple shelters without a keeper, only the ones beside a marked trail and in a usable state
        self.shelters = {name for name, _, _ in huts if "tulňa" in name}
        for name, p, tags in self._named(lambda t: t.get("tourism") == "wilderness_hut" and ("tulňa" in t["name"] or t["name"] in cfg.get("shelters", ()))):
            if "dezol" not in name and self.net.near(p, 250.0):
                name = name if "tulňa" in name else f"Útulňa {name}"
                self.shelters.add(name)
                add(name, p, "hut", tags.get("ele"), 250.0)
        for name, p, tags in self._named(lambda t: t.get("natural") == "peak"):
            if name in cfg["summits"] or self.net.near(p, 40.0):
                add(name, p, "peak", tags.get("ele"), 40.0)
        for name, p, tags in self._named(lambda t: t.get("natural") == "saddle" or t.get("mountain_pass") == "yes"):
            if self.net.near(p, 40.0):
                add(name, p, "pass", tags.get("ele"), 40.0)
        for t in tarns:
            c = tuple(t["center"])
            if t["name"] and self.at_home(c) and (t["radius"] >= 60.0 or self.net.near(c, t["radius"] + 60.0)):
                shore = self.net.near(c, t["radius"] + 60.0)
                if self.gorges and shore and abs(self.height(*self.world(shore[0][1])) - t["water_y"]) > 25.0:  # a trail on the hill above a long lake
                    shore = sorted(shore, key=lambda s: abs(self.height(*self.world(s[1])) - t["water_y"]) * 10.0 + s[0])
                add(t["name"], self.world(shore[0][1]) if shore else self.lakeside(t), "water", str(t["elev_asl"]), 5.0)
        for name, p, tags in self._named(lambda t: t.get("waterway") == "waterfall"):
            near = self.net.near(p, 200.0)
            if name and near and not ICE.search(name) and ("odopád" in name or near[0][0] < 40.0):
                add(name, self.world(near[0][1]), "fall", tags.get("ele"), 5.0)
        # A settlement is reached at its guidepost; without one at the nearest trail
        for name, p, tags in self._named(lambda t: t.get("place") in ("village", "hamlet", "suburb", "town") or t.get("railway") in ("station", "halt")):
            post = min((q for n, q, _ in self.posts if n == name), key=lambda q: dist(p, q), default=None)
            near = self.net.near(post or p, 400.0)
            if near:
                add(name, self.world(near[0][1]), "start", None, 5.0)
        for name, p, tags in self.lift_osm_named("cave_entrance"):
            if tags["name"] in cfg.get("caves", ()):
                near = self.net.near(p, 400.0)
                add(name, self.world(near[0][1]) if near else p, "sight", tags.get("ele"), 5.0)
        ids: set[str] = set()
        for f in found:
            base = cfg["ids"].get(f["name"], slug(f["name"]))
            f["id"] = next(i for i in (base, *(f"{base}_{k}" for k in range(2, 99))) if i not in ids)
            ids.add(f["id"])
        return found

    def landmarks(self, found: list[dict[str, Any]], tarns: list[dict[str, Any]]) -> list[dict[str, Any]]:
        out = []
        views = [f for f in found if f["cat"] in ("peak", "hut", "water")]
        for f in found:
            p = f["pos"]
            ele = float(f["ele"]) if f["ele"] and re.fullmatch(r"\d+(\.\d+)?", f["ele"]) else self.asl(p)
            if abs(ele - self.asl(p)) > 50.0:
                print(f"  [CHECK] {f['name']}: map {ele:.0f} m is wrong, using terrain {self.asl(p):.0f} m")
                ele = self.asl(p)
            near = [v for v in views if 150.0 < dist(v["pos"], p) < 3000.0]
            look = next((t["center"] for t in tarns if t["name"] == f["name"] and f["cat"] == "water"), None)
            if look is None or dist(look, p) < 5.0:
                look = min(near, key=lambda v: dist(v["pos"], p))["pos"] if near else (p[0], p[1] - 200.0)
            kind = "shelter" if f["name"] in self.shelters else f["cat"]
            label = self.cfg["subtitles"].get(f["name"], "Vodná plocha" if f["cat"] == "water" and ele < 1100.0 else CATEGORY_LABEL[kind])
            out.append({
                "id": f["id"], "name": f["name"], "subtitle": f"{label} ({ele:.0f} m n.m.)", "category": "water" if f["cat"] == "fall" else f["cat"],
                "x": round(p[0], 2), "z": round(p[1], 2), "elev_asl": round(self.asl(p), 1), "ele_ref": round(ele), "look_at": [round(look[0], 2), round(look[1], 2)],
            })
        return out

    def signposts(self, found: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """A signpost at every guidepost of OpenStreetMap; the arrows follow the marked trails from there."""
        weight = {"hut": 3, "pass": 3, "peak": 3, "start": 2, "water": 1, "fall": 1, "sight": 1}
        goals: dict[int, dict[str, Any]] = {}
        for f in sorted(found, key=lambda f: weight[f["cat"]]):
            if f["node"] is not None:
                goals[f["node"]] = f
        posts: list[dict[str, Any]] = []
        for name, p, tags in self.posts:
            node = self.net.near(p, 30.0)[0][1]
            if re.search(r"\d+[.,:]?\d*\s*(h|km|min|hod)\b", name):
                name = ""
            twin = next((q for q in posts if dist(q["pos"], p) < 45.0), None)
            if twin is None:
                posts.append({"name": name, "pos": p, "node": node, "ele": tags.get("ele", "")})
            elif name and not twin["name"]:
                twin.update(name=name, ele=tags.get("ele", ""))
        out = []
        for post in posts:
            best, prev = self.travel(post["node"])
            branches: dict[int, list[tuple[float, int, dict[str, Any], int]]] = {}
            for node, goal in goals.items():
                t = best.get(node)
                if t is None or t < 4.0 or t > 600.0 or goal["name"] == post["name"]:
                    continue
                path = [node]
                while path[-1] != post["node"]:
                    path.append(prev[path[-1]])
                if any(n in goals and goals[n]["name"] == goal["name"] for n in path[1:-1]):
                    continue
                branches.setdefault(path[-2], []).append((t, node, goal, path[max(0, len(path) - 6)]))
            arrows = []
            for first, options in branches.items():
                options.sort(key=lambda o: o[0])
                near = min(options, key=lambda o: o[0] / weight[o[2]["cat"]])
                far = min((o for o in options if o[0] > near[0] * 1.5 and weight[o[2]["cat"]] >= 2), key=lambda o: abs(o[0] - 150.0), default=None)
                color = next(l[4] for l in self.links[post["node"]] if l[0] == first)
                for t, _, goal, ahead in [near] + ([far] if far else []):
                    m = max(5, int(t / 5.0 + 0.5) * 5)
                    q = self.world(ahead)
                    arrows.append((t, {"text": f"{goal['name']} {m // 60}h {m % 60:02d}'", "color": color, "target": [round(q[0], 2), round(q[1], 2)]}))
            if not arrows:
                continue
            arrows.sort(key=lambda a: a[0])
            # Beside the trail, so that nobody walks through the post
            q = self.world(self.links[post["node"]][0][0])
            here = self.world(post["node"])
            d = max(0.1, dist(here, q))
            x, z = here[0] - (q[1] - here[1]) / d * 2.6, here[1] + (q[0] - here[0]) / d * 2.6
            ele = post["ele"].split(".")[0] if re.fullmatch(r"\d+(\.\d+)?", post["ele"]) else f"{self.asl(here):.0f}"
            title = f"{post['name']} • {ele} m" if post["name"] else f"{ele} m n.m."
            out.append({"title": title, "x": round(x, 2), "z": round(z, 2), "yaw": 0.25, "arrows": [a[1] for a in arrows[:6]]})
        return out

    def chains(self, found: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """Secured parts of the marked trails."""
        secured = [w for w in self.ways if any(w["tags"].get(k, "no") != "no" for k in ("safety_rope", "ladder", "rungs", "assisted_trail", "via_ferrata_scale")) or w["tags"].get("highway") == "via_ferrata"]
        named = Index([(f["pos"], f) for f in found if f["cat"] in ("pass", "peak", "hut")])
        out: list[dict[str, Any]] = []
        for chain in btr.chain_ways([w["nodes"] for w in secured]):
            pts = [self.world(n) for n in chain]
            if self.height(*pts[0]) > self.height(*pts[-1]):
                pts.reverse()
            line = btr.resample_polyline(pts, 8.0)
            if len(line) < 3:
                continue
            tags = next(w["tags"] for w in secured if chain[0] in w["nodes"] or chain[1] in w["nodes"])
            near = min((n for p in (pts[0], pts[-1], pts[len(pts) // 2]) for n in named.near(p, 1200.0)[:1]), key=lambda n: n[0], default=None)
            place = near[1]["name"] if near else "Zaistený úsek"
            alpine = "alpine" in tags.get("sac_scale", "")
            out.append({"id": f"chains_{slug(place)}_{len(out)}", "name": f"{place} — reťaze", "grade": "B/C" if tags.get("ladder") or tags.get("rungs") else ("B" if alpine else "A/B"), "style": "chains", "summit_cross": False, "points": line})
        return out

    def waterfalls(self, found: list[dict[str, Any]]) -> list[dict[str, Any]]:
        out = []
        for name, p, tags in self._named(lambda t: t.get("waterway") == "waterfall"):
            if any(f["cat"] == "fall" and f["name"] == name for f in found) and not any(o["name"] == name for o in out):
                top, bottom = [0.0] * 3, [0.0] * 3
                for reach in (14.0, 20.0, 27.0):  # small ones need a longer line to show in the terrain
                    lines = []
                    for deg in range(0, 360, 10):
                        dx, dz = math.cos(math.radians(deg)) * reach, math.sin(math.radians(deg)) * reach
                        ends = [(p[0] - dx, p[1] - dz), (p[0] + dx, p[1] + dz)]
                        lines.append([[round(x, 2), round(self.height(x, z), 2), round(z, 2)] for x, z in ends])
                    top, bottom = max(lines, key=lambda ln: ln[0][1] - ln[1][1])
                    if top[1] - bottom[1] > 7.0:
                        break
                if top[1] - bottom[1] < 5.5:
                    continue
                out.append({"id": slug(name), "name": name, "top": top, "bottom": bottom, "width": 9.0})
        return out

    def buildings(self, found: list[dict[str, Any]]) -> list[dict[str, Any]]:
        out = []
        for b in self.cfg["buildings"]:
            if "osm_way" in b:
                shape = [self.grid.to_world(*p) for p in self.lift_osm.line(self.lift_osm.ways[b["osm_way"]]["nodes"][:-1])]
                x, z = sum(p[0] for p in shape) / len(shape), sum(p[1] for p in shape) / len(shape)
            else:
                x, z = self.grid.to_world(*btr.latlon_to_utm34n(b["lat"], b["lon"]))
            if b["type"] == "transmitter":
                x, z = self.beside_trails(x, z, 0.0, 25.0, 12.0)
            out.append({"type": b["type"], "name": b["name"], "x": round(x, 2), "z": round(z, 2), "yaw": b.get("yaw", 0.0)} | ({"height": b["height"]} if "height" in b else {}))
        for f in found:
            x, z = f["pos"]
            if any(math.hypot(x - o["x"], z - o["z"]) < 60.0 for o in out):
                continue
            if f["cat"] == "hut":
                # The front looks down the slope
                gx, gz = self.height(x + 25, z) - self.height(x - 25, z), self.height(x, z + 25) - self.height(x, z - 25)
                yaw = math.atan2(-gx, -gz)
                style = self.cfg["hut_styles"].get(f["name"], "utulna" if f["name"] in self.shelters else "chata")
                x, z = self.beside_trails(x, z, yaw, *HUT_SIZE.get(style, (17.4, 12.8)))
                out.append({"type": "chata", "name": f["name"], "x": round(x, 2), "z": round(z, 2), "yaw": round(yaw, 4),
                            "style": style, "elev": int(float(f["ele"])) if f["ele"] else round(self.asl(f["pos"]))})
            elif f["cat"] == "start":
                # The arch stands beside the trails, its posts would be in the way of the ones that cross it
                spots = [(x + math.cos(a * math.pi / 8.0) * r, z + math.sin(a * math.pi / 8.0) * r) for r in (6.0, 8.0, 11.0, 15.0) for a in range(16)]
                spot = next((s for s in spots if self.trail_distance(s) > 4.6), None)
                if spot is not None:
                    out.append({"type": "trailhead", "name": f["name"], "x": round(spot[0], 2), "z": round(spot[1], 2), "yaw": round(math.atan2(x - spot[0], z - spot[1]), 4)})
        return out

    def beside_trails(self, x: float, z: float, yaw: float, wide: float, deep: float) -> tuple[float, float]:
        """The nearest place where a building of this size does not stand in a trail."""
        c, s = math.cos(yaw), math.sin(yaw)
        base = [(wide * a / 8.0, deep * b / 6.0) for a in range(-4, 5) for b in range(-3, 4)]
        spots = [(x, z), *((x + math.cos(k * math.pi / 8.0) * r, z + math.sin(k * math.pi / 8.0) * r) for r in range(2, 25, 2) for k in range(16))]
        for px, pz in spots:
            if all(self.trail_distance((px + a * c + b * s, pz - a * s + b * c)) > 1.8 for a, b in base):
                return px, pz
        print(f"  [CHECK] building at {x:.0f}, {z:.0f} stands in a trail")
        return x, z

    def lift_osm_named(self, natural: str) -> list[tuple[str, tuple[float, float], dict[str, str]]]:
        if self.lift_osm is None:
            return []
        out = []
        for el in self.lift_osm.nodes.values():
            tags = el.get("tags", {})
            if tags.get("natural") == natural and "name" in tags:
                p = self.grid.to_world(*self.lift_osm.utm(el["id"]))
                if self.on_map(p, EDGE + 20.0):
                    out.append((self.cfg["names"].get(tags["name"], tags["name"]), p, tags))
        return out

    def lifts(self) -> list[dict[str, Any]]:
        """Cable cars and chair lifts; the inner nodes of their ways are the towers."""
        out = []
        for w in self.lift_osm.ways.values() if self.lift_osm else ():
            tags = w.get("tags", {})
            kind = {"cable_car": "gondola", "gondola": "gondola", "mixed_lift": "gondola", "chair_lift": "chair"}.get(tags.get("aerialway", ""))
            pts = [self.grid.to_world(*p) for p in self.lift_osm.line(w["nodes"])]
            if not kind or not all(self.on_map(p, EDGE + 40.0) for p in pts) or sum(dist(a, b) for a, b in zip(pts, pts[1:])) < 250.0:
                continue
            if self.height(*pts[0]) > self.height(*pts[-1]):
                pts.reverse()
            line = [pts[0]]
            for a, p, b in zip(pts, pts[1:], pts[2:]):
                # A tower does not stand in a trail, move it along the line; keep it away from its neighbours
                d = max(0.1, dist(a, b))
                spots = [(p[0] + (b[0] - a[0]) / d * k, p[1] + (b[1] - a[1]) / d * k) for k in (0, 3, -3, 6, -6, 9, -9)]
                spot = next((s for s in spots if self.trail_distance(s) > 3.0), None)
                if spot and dist(line[-1], spot) > 28.0 and dist(spot, pts[-1]) > 28.0:
                    line.append(spot)
            line.append(pts[-1])
            seats = re.findall(r"\d+", tags.get("aerialway:occupancy", ""))
            out.append({"name": tags.get("name", "Lanovka"), "kind": kind, "seats": int(seats[-1]) if seats else 4, "points": [[round(x, 2), round(z, 2)] for x, z in line]})
        return out

    def index_drawn(self, trails: list[dict]) -> None:
        """Pieces of at most 40 m, so that one end of the nearest one is always close."""
        pieces = []
        for t in trails:
            for a, b in zip(t["points"], t["points"][1:]):
                n = max(1, math.ceil(dist(a, b) / 40.0))
                cut = [(a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n) for k in range(n + 1)]
                pieces += [(c, (c, d)) for c, d in zip(cut, cut[1:])]
        self.drawn = Index(pieces)

    def trail_distance(self, p: tuple[float, float]) -> float:
        """Metres to the nearest trail as the game draws it, right up to about 30."""
        best = 60.0
        for _, (a, b) in self.drawn.near(p, 60.0):
            dx, dz = b[0] - a[0], b[1] - a[1]
            t = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dz) / max(1e-6, dx * dx + dz * dz)))
            best = min(best, math.hypot(a[0] + dx * t - p[0], a[1] + dz * t - p[1]))
        return best

    # --- output --------------------------------------------------------------------------------------------------

    def build(self, content_only: bool) -> None:
        g, cfg = self.grid, self.cfg
        self.build_network()
        tarns = self.tarns()
        self.carve(tarns)
        found = self.places(tarns)
        rivers = self.gorges.rivers() if self.gorges else []
        if self.gorges:
            self.raise_dams(tarns)  # after the river beds, for a river leads through its dam
        trails = self.trails()
        self.index_drawn(trails)
        gorge = self.gorges.content(Index, found) if self.gorges else {"ferratas": self.chains(found)}
        if self.gorges:
            gorge["streams"] = rivers + self.gorges.streams(self.trail_distance)
        content = {
            "trails": trails, **gorge, "water_bodies": tarns, "waterfalls": self.gorges.waterfalls(Index) if self.gorges else self.waterfalls(found),
            "landmarks": self.landmarks(found, tarns), "signposts": self.signposts(found), "buildings": self.buildings(found),
        }
        if self.lift_osm:
            content["lifts"] = self.lifts()
        meta = {
            "route_id": self.name, "region_name": cfg["region_name"], "default_spawn": cfg["default_spawn"],
            "source_dem": "ÚGKK SR DMR 5.0 (CC BY 4.0), AWS Terrain Tiles", "source_osm": "OpenStreetMap contributors (ODbL)", "crs": "EPSG:3046",
            "tiles": [g.tiles_x, g.tiles_z], "tile_size": range_dem.TILE_N, "vertex_spacing": g.spacing, "elevation_offset_m": ASL_BASE,
            "e0": g.e0, "n0": g.n0, "trail_km": round(self.length / 1000.0, 1),
        }
        cover = range_cover.rasterize(g, range_osm.fetch(f"{self.name}_cover", cfg["bbox"], range_dem.CACHE_DIR, range_osm.COVER_QUERY))
        guessed = range_cover.fill_unknown(g, cover, self.dem, self.offset - ASL_BASE)
        (self.out / "cover.bin").write_bytes(zlib.compress(bytes(cover), 9))
        print(f"[COVER] {100.0 * guessed:.1f} % of the area is not mapped, its cover follows the altitude", flush=True)
        old = json.loads((self.out / "map.json").read_text(encoding="utf-8"))["meta"] if content_only else {}
        if content_only:
            meta.update({k: old[k] for k in ("height_base", "height_step", "horizon", "real_min_m", "real_max_m")})
        else:
            low, high = min(self.dem), max(self.dem)
            base = math.floor(low) - 1.0
            size = range_dem.write_tiles(g, self.dem, base, self.out)
            # Two rings of land around the map: 160 m cells up to 10 km from its edge, 640 m cells up to 40 km
            cells = [(int((g.size_x + 2 * reach) / step), int((g.size_z + 2 * reach) / step)) for reach, step in ((10240.0, 160.0), (40960.0, 640.0))]
            near, far = range_dem.horizon(g, 11, 160.0, *cells[0]), range_dem.horizon(g, 10, 640.0, *cells[1])
            range_dem.join_rings(near, cells[0], 160.0, far, cells[1], 640.0)
            rings = []
            for i, (vals, step) in enumerate(((near, 160.0), (far, 640.0))):
                (self.out / f"horizon_{i}.bin").write_bytes(range_dem.pack_u16([max(0, int(v * 10.0 + 0.5)) for v in vals], cells[i][0] + 1))
                rings.append({"file": f"horizon_{i}.bin", "step": step, "cells": list(cells[i])})
            meta.update({"height_base": round(base - self.offset, 3), "height_step": range_dem.QUANT, "horizon": rings,
                         "real_min_m": round(low - cfg["geoid"], 1), "real_max_m": round(high - cfg["geoid"], 1)})
            print(f"[DEM] {size / 1e6:.1f} MB in {g.tiles_x * g.tiles_z} tiles", flush=True)
        # One item per line keeps the file small and its changes readable
        parts = [f'"meta": {json.dumps(meta, ensure_ascii=False)}']
        for key, items in content.items():
            parts.append(f'"{key}": [\n' + ",\n".join(json.dumps(i, ensure_ascii=False, separators=(",", ":")) for i in items) + "\n]")
        (self.out / "map.json").write_text("{\n" + ",\n".join(parts) + "\n}\n", encoding="utf-8")
        for lm in content["landmarks"]:
            if abs(lm["elev_asl"] - lm["ele_ref"]) > 30.0:
                print(f"  [CHECK] {lm['name']}: terrain {lm['elev_asl']} m, map {lm['ele_ref']} m")
        print(f"[OK] {self.name}: " + ", ".join(f"{len(v)} {k}" for k, v in content.items()))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("range", nargs="?", choices=sorted(RANGES), default="tatry")
    ap.add_argument("--content-only", action="store_true")
    args = ap.parse_args()
    RangeMap(args.range, args.content_only).build(args.content_only)
    return 0


if __name__ == "__main__":
    sys.exit(main())
