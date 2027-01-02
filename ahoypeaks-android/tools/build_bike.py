#!/usr/bin/env python3
"""Builds app/src/main/assets/map/bike.dat: roads, tracks and marked cycle routes as a network for the bike.

Usage: build_bike.py        (after build_map.py, it needs the same ways and heights)

Everything comes from OpenStreetMap. Where a bike may go follows from two Slovak laws:
  326/2005 § 31   on forest land only forest roads and marked routes, so a path counts only when its tags or a cycle route allow the bike
  543/2002 § 14   from the third level of protection (national parks, reserves) only public roads and marked cycle routes; the forest roads
                  that the parks have opened to bikes are cycle routes without a number in OpenStreetMap
A ban on a sign that nobody has put into the map is not known here; the app says so.
"""

from __future__ import annotations

import collections
import concurrent.futures
import heapq
import math
import struct
import zlib

from build_places import MAPS, Area

import build_map
import overpass
import build_tatry_route as btr

OUT = build_map.OUT / "bike.dat"
ROUTES = 'relation["route"~"^(bicycle|mtb)$"]({b});out body;'
PARKS = 'wr["boundary"~"^(national_park|protected_area)$"]({b});out geom;'

# What the edge shows: the four colours of marks, a cycle route without one of them, or the kind of the way. Bike in the app has the same numbers
OTHER, ROAD, TRACK, PATH, CYCLEWAY = 4, 5, 6, 7, 8
KIND = {
    "primary": ROAD, "secondary": ROAD, "tertiary": ROAD, "unclassified": ROAD, "residential": ROAD, "living_street": ROAD, "service": ROAD, "pedestrian": ROAD,
    "track": TRACK, "path": PATH, "footway": PATH, "bridleway": PATH, "steps": PATH, "cycleway": CYCLEWAY,
}
TRAFFIC = {"primary": 3, "secondary": 2, "tertiary": 1}
ALLOWED = ("yes", "designated", "permissive")
SMOOTH, FIRM, ROUGH, TRAIL = range(4)  # asphalt, good forest roads, stones and roots, paths for mountain bikes
SPEED = {SMOOTH: 50, FIRM: 40, ROUGH: 28, TRAIL: 20}  # decimetres per second on the level, with the usual stops
SURFACE = {
    **dict.fromkeys("asphalt paved concrete concrete:plates concrete:lanes paving_stones chipseal metal wood".split(), SMOOTH),
    **dict.fromkeys("compacted fine_gravel gravel pebblestone unpaved sett cobblestone unhewn_cobblestone grass_paver".split(), FIRM),
    **dict.fromkeys("ground dirt earth grass mud sand rock rocks stone stones roots woodchips dirt/sand ground;grass".split(), ROUGH),
}
GRADE = {"grade1": SMOOTH, "grade2": FIRM, "grade3": FIRM, "grade4": ROUGH, "grade5": ROUGH}
SHAPE = {"bad": FIRM, "very_bad": ROUGH, "horrible": ROUGH, "very_horrible": TRAIL}


def rough(tags: dict[str, str], kind: int, marked: bool) -> int:
    surface = SURFACE.get(tags.get("surface", ""))
    grade = GRADE.get(tags.get("tracktype", ""))
    if kind == TRACK:
        # People write "ground" also on good forest roads, the grade says more
        level = min(grade, surface) if None not in (grade, surface) else next((v for v in (grade, surface) if v is not None), ROUGH)
    elif kind == PATH:
        scale = tags.get("mtb:scale", "")[:1]
        level = surface if surface in (SMOOTH, FIRM) else ROUGH if scale in ("0", "1") or marked and not scale else TRAIL
    else:
        level = surface if surface is not None else SMOOTH
    return max(level, SHAPE.get(tags.get("smoothness", ""), SMOOTH))


def closure(tags: dict[str, str]) -> tuple[int, int] | None:
    return build_map.closure({"foot:conditional": tags.get("bicycle:conditional", tags.get("vehicle:conditional", "")), "access:conditional": tags.get("access:conditional", "")})


def may(tags: dict[str, str], marked: bool) -> bool:
    """Whether a bike may go there outside of national parks and reserves."""
    bike, way = tags.get("bicycle", ""), tags["highway"]
    if way not in KIND or bike in ("no", "private", "use_sidepath") or tags.get("motorroad") == "yes" or tags.get("smoothness") == "impassable" or tags.get("mtb:scale", "")[:1] in ("4", "5", "6"):
        return False
    if marked or bike in ALLOWED:
        return True
    if "no" in (tags.get("access"), tags.get("vehicle")) or "private" in (tags.get("access"), tags.get("vehicle")):
        return False
    return KIND[way] != PATH


def strictly(tags: dict[str, str], marked: bool) -> bool:
    """The same inside of them."""
    return marked or tags.get("bicycle") == "designated" or tags["highway"] in ("primary", "secondary", "tertiary", "unclassified", "residential", "living_street")


class Zone:
    """An area with its edges sorted by latitude, so that a point is tried only against a few of them."""

    BAND = 0.002

    def __init__(self, rings: list[list[tuple[float, float]]]) -> None:
        self.bands = collections.defaultdict(list)
        every = [p for r in rings for p in r]
        self.box = min(p[0] for p in every), min(p[1] for p in every), max(p[0] for p in every), max(p[1] for p in every)
        for ring in rings:
            for a, b in zip(ring, ring[1:]):
                for k in range(int(min(a[0], b[0]) / self.BAND), int(max(a[0], b[0]) / self.BAND) + 1):
                    self.bands[k].append((a, b))

    def has(self, lat: float, lon: float) -> bool:
        if not (self.box[0] <= lat <= self.box[2] and self.box[1] <= lon <= self.box[3]):
            return False
        odd = False
        for (ay, ax), (by, bx) in self.bands.get(int(lat / self.BAND), ()):
            if (ay > lat) != (by > lat) and lon < (bx - ax) * (lat - ay) / (by - ay) + ax:
                odd = not odd
        return odd


def zones(name: str, box: tuple) -> list[Zone]:
    """National parks and reserves without their buffers."""
    found = []
    for el in overpass.fetch(f"bike_parks_{name}", PARKS, box):
        t = el["tags"]
        title = f"{t.get('protection_title', '')} {t.get('name', '')}".lower()
        if t["boundary"] != "national_park" and t.get("protect_class") not in ("1", "1a", "1b") or "ochranné pásmo" in title:
            continue
        parts = [el["geometry"]] if el["type"] == "way" else [m["geometry"] for m in el["members"] if m["type"] == "way" and m.get("geometry")]
        rings = build_map.close([[(p["lat"], p["lon"]) for p in part if p] for part in parts])
        if rings:
            found.append(Zone(rings))
    return found


def routes_of(name: str, box: tuple) -> list[dict]:
    return [r for r in overpass.fetch(f"bike_routes_{name}", ROUTES, box) if r["tags"].get("state") != "proposed"]


def ways_of(name: str) -> list[tuple]:
    """Id, what it is like and its pieces a bike may go on: lists of (lat, lon)."""
    a = Area(name)
    box = build_map.bbox(a)
    marked = {m["ref"] for r in routes_of(name, box) for m in r["members"] if m["type"] == "way"}
    strict, out = zones(name, box), []
    for el in overpass.fetch(f"map_{name}_lines", build_map.LINES, box):
        t = el["tags"]
        if "highway" not in t or not may(t, el["id"] in marked):
            continue
        points = [(p["lat"], p["lon"]) for p in el["geometry"]]
        if t.get("tunnel") == "yes" and el["id"] not in marked and sum(math.dist(p, q) for p, q in zip(points, points[1:])) * 1e5 > 300:
            continue
        free = strictly(t, el["id"] in marked)
        near = [] if free else [z for z in strict if max(p[0] for p in points) >= z.box[0] and min(p[0] for p in points) <= z.box[2] and max(p[1] for p in points) >= z.box[1] and min(p[1] for p in points) <= z.box[3]]
        on = [a.on_map(*a.local(*btr.latlon_to_utm34n(*p))) for p in points]
        pieces, piece = [], []
        for i in range(len(points) - 1):
            good = on[i] and on[i + 1] and not any(z.has((points[i][0] + points[i + 1][0]) / 2, (points[i][1] + points[i + 1][1]) / 2) for z in near)
            if good:
                piece = piece or [points[i]]
                piece.append(points[i + 1])
            if piece and not good:
                pieces.append(piece)
                piece = []
        if piece:
            pieces.append(piece)
        kind = KIND[t["highway"]]
        against = t.get("oneway") == "-1"
        oneway = (t.get("oneway") in ("yes", "-1") or t.get("junction") == "roundabout") and t.get("oneway:bicycle") != "no" and not t.get("cycleway", "").startswith("opposite")
        level = rough(t, kind, el["id"] in marked)
        speed = 10 if t["highway"] == "steps" or t.get("bicycle") == "dismount" else SPEED[level]
        look = kind, level, TRAFFIC.get(t["highway"], 0), oneway, speed, closure(t)
        out += [(el["id"], look, p[::-1] if against else p) for p in pieces]
    return out


class Edge:
    __slots__ = ("a", "b", "look", "points", "length")

    def __init__(self, look: tuple, points: list) -> None:
        self.look, self.points, self.a, self.b = look, points, points[0], points[-1]
        self.length = sum(metres(p, q) for p, q in zip(points, points[1:]))


def metres(p: tuple, q: tuple) -> float:
    return math.hypot((p[0] - q[0]) * 111200.0, (p[1] - q[1]) * 111200.0 * math.cos(math.radians(p[0])))


def prune(edges: list[Edge]) -> list[Edge]:
    """Without short blind streets and tracks, and without pieces that lead nowhere."""
    for _ in range(8):
        uses = collections.Counter(n for e in edges for n in (e.a, e.b))
        kept = [e for e in edges if e.look[0] or e.length > (400 if e.look[1] in (ROAD, CYCLEWAY) else 200) or uses[e.a] > 1 and uses[e.b] > 1]
        if len(kept) == len(edges):
            break
        edges = kept
    links = collections.defaultdict(list)
    for e in edges:
        links[e.a].append(e)
        links[e.b].append(e)
    seen, out = set(), []
    for start in links:
        if start in seen:
            continue
        seen.add(start)
        todo, part = [start], {}
        while todo:
            for e in links[todo.pop()]:
                part[id(e)] = e
                for n in (e.a, e.b):
                    if n not in seen:
                        seen.add(n)
                        todo.append(n)
        if sum(e.length for e in part.values()) > 6000:
            out += part.values()
    return out


def join(edges: list[Edge]) -> list[Edge]:
    """Makes one edge of two where nothing else meets and nothing changes."""
    links = collections.defaultdict(set)
    for e in edges:
        links[e.a].add(e)
        links[e.b].add(e)
    alive = set(edges)
    for node in list(links):
        if len(links[node]) != 2:
            continue
        x, y = links[node]
        if x.look != y.look or node in (x.a == x.b and x.a, y.a == y.b and y.a):
            continue
        if x.a == node and y.b == node:
            x, y = y, x
        if x.b != node or y.a != node:
            if x.look[4]:  # one way, and the other one against it
                continue
            first = x.points if x.b == node else x.points[::-1]
            second = y.points if y.a == node else y.points[::-1]
        else:
            first, second = x.points, y.points
        new = Edge(x.look, first + second[1:])
        alive -= {x, y}
        alive.add(new)
        for n in {x.a, x.b, y.a, y.b}:
            links[n] -= {x, y}
        for n in (new.a, new.b):
            links[n].add(new)
    return [e for e in alive]


def quickest(links: dict, start: tuple, used: set) -> tuple[dict, dict]:
    """Metres from a node to the others and the edge that leads to each; what was used already seems five times longer."""
    far, by, queue = {start: 0.0}, {}, [(0.0, start)]
    while queue:
        d, node = heapq.heappop(queue)
        if d > far[node]:
            continue
        for e in links[node]:
            other = e.b if e.a == node else e.a
            new = d + e.length * (5 if e in used else 1)
            if new < far.get(other, math.inf):
                far[other], by[other] = new, e
                heapq.heappush(queue, (new, other))
    return far, by


def along(links: dict, start: tuple, goal: tuple, used: set) -> list[tuple[tuple, float]]:
    """The nodes of the shortest way over the edges of a cycle route, each with the metres from the one before."""
    _, by = quickest(links, start, used)
    out, node = [], goal
    while node != start:
        e = by[node]
        used.add(e)
        out.append((node, e.length))
        node = e.a if e.b == node else e.b
    return [(start, 0.0), *out[::-1]]


def whole(edges: list[Edge]) -> tuple[list[tuple[tuple, float]], float]:
    """The nodes from one end of a cycle route to the other, or around it, and what part of the route they have."""
    links = collections.defaultdict(list)
    for e in edges:
        links[e.a].append(e)
        links[e.b].append(e)
    part = {}
    for start in list(links):
        if start not in part:
            part |= dict.fromkeys(quickest(links, start, set())[0], start)
    # Pieces may be missing in the map, the app finds the way over them
    ends = [n for n in links if len(links[n]) == 1]
    for d, p, q in sorted((metres(p, q), p, q) for i, p in enumerate(ends) for q in ends[i + 1 :] if metres(p, q) < 2500):
        if part[p] != part[q]:
            gap = Edge((), [p, q])
            links[p].append(gap)
            links[q].append(gap)
            old, new = part[q], part[p]
            part = {n: new if v == old else v for n, v in part.items()}
    sizes = collections.Counter()
    for n in links:
        sizes[part[n]] += sum(e.length for e in links[n])
    start = max(sizes, key=sizes.get)
    # The ends are where the way between them is the longest
    far, _ = quickest(links, start, set())
    leaves = [n for n in far if len(links[n]) == 1]
    if leaves:
        start = max(leaves, key=far.get)
        far, _ = quickest(links, start, set())
    goal = max((n for n in leaves if n != start), key=far.get, default=None) if len(leaves) > 1 else None
    used: set = set()
    if goal is not None and metres(start, goal) > 0.15 * far[goal]:
        line = along(links, start, goal, used)
    else:
        middle = max(far, key=far.get)
        line = along(links, start, middle, used)
        there = sum(e.length for e in used)
        back = along(links, middle, start, used)
        # Not when it would only come back the same way
        if sum(e.length for e in used) > 1.5 * there:
            line += back[1:]
    return line, sum(e.length for e in used if e.look) / sum(e.length for e in edges)


def guides(line: list[tuple[tuple, float]]) -> list[tuple]:
    """Some of the nodes, about a kilometre and a half apart, with both ends."""
    out, since = [line[0][0]], 0.0
    for node, d in line[1:]:
        since += d
        if since > 1200:
            out.append(node)
            since = 0.0
    if since > 0:
        out[len(out) - 1 if since < 600 and len(out) > 1 else len(out) :] = [line[-1][0]]
    return out


def leg(roads: dict, own: set, start: tuple, goal: tuple) -> tuple[float, float]:
    """Metres from one point of a cycle route to the next one as the app will lead there, and how many of them are on the route. One-way roads count."""
    best, queue = {start: 0.0}, [(0.0, start, 0.0, 0.0)]
    while queue:
        d, node, length, on = heapq.heappop(queue)
        if node == goal:
            return length, on
        if d > best[node]:
            continue
        for other, e in roads[node]:
            mine = e in own
            new = d + e.length * (0.3 if mine else 1.0)
            if new < best.get(other, 9000.0):
                best[other] = new
                heapq.heappush(queue, (new, other, length + e.length, on + e.length * mine))
    return math.inf, 0.0


def ridden(roads: dict, edges: list[Edge], points: list[tuple]) -> tuple[float, float, list[tuple]]:
    """Leaves out the points that would only mean a detour; returns what the way costs, how much of it is on the route, and the points that are left."""
    own, around = set(edges), points[0] == points[-1]
    spare = 0 if around else min(2, (len(points) - 2) // 3)  # so many points may go at each end
    # Of every point the best way to it: cost, metres, metres on the route, the point before it
    best = [(0.0 if i == 0 else i * 1500.0 if i <= spare else math.inf, 0.0, 0.0, -1) for i in range(len(points))]
    for j in range(1, len(points)):
        for i in range(j - 1, max(-1, j - 5), -1):
            if best[i][0] < math.inf:
                length, on = leg(roads, own, points[i], points[j])
                new = best[i][0] + length + (j - i - 1) * 1500.0, best[i][1] + length, best[i][2] + on, i
                best[j] = min(best[j], new)
                if i == j - 1 and length < 2500:
                    break
    last = len(points) - 1
    end = min(range(last - spare, last + 1), key=lambda i: best[i][0] + (last - i) * 1500.0)
    cost, length, on, _ = best[end]
    kept = []
    while end >= 0 and len(kept) <= len(points):
        kept.append(points[end])
        end = best[end][3]
    return cost, on / length if 0 < length < math.inf else 0.0, kept[::-1]


_areas: list[Area] = []


def level_all(edges: list[list[tuple[float, float]]]) -> list[list[tuple[int, int, int]]]:
    """Positions and heights in decimetres; only the points that change something."""
    if not _areas:
        _areas.extend(Area(m) for m in MAPS)
    out = []
    for points in edges:
        line = build_map.dense([btr.latlon_to_utm34n(*p) for p in points], 12.0)
        high = build_map.smooth(line, [build_map.height(_areas, *p) for p in line], 40.0)
        keep, stack = {0, len(line) - 1}, [(0, len(line) - 1)]
        while stack:
            a, b = stack.pop()
            dx, dy, dh = line[b][0] - line[a][0], line[b][1] - line[a][1], high[b] - high[a]
            size, worst, at = dx * dx + dy * dy, 1.0, 0
            for i in range(a + 1, b):
                px, py = line[i][0] - line[a][0], line[i][1] - line[a][1]
                t = 0.0 if size == 0.0 else max(0.0, min(1.0, (px * dx + py * dy) / size))
                d = ((px - t * dx) ** 2 + (py - t * dy) ** 2) / 9.0 + (high[i] - high[a] - t * dh) ** 2 / 2.25
                if d > worst:
                    worst, at = d, i
            if not at and size > 2.5e6:
                at = (a + b) // 2  # steps are stored in 16 bits
            if at:
                keep.add(at)
                stack += [(a, at), (at, b)]
        out.append([(round(line[i][0] * 10), round(line[i][1] * 10), round(high[i] * 10)) for i in sorted(keep)])
    return out


def main() -> int:
    ways, relations = {}, {}
    with concurrent.futures.ProcessPoolExecutor(5) as ex:
        for name, found in zip(MAPS, ex.map(ways_of, MAPS)):
            for number, look, points in found:
                ways.setdefault((number, points[0], points[-1]), (number, look, points))
            for r in routes_of(name, build_map.bbox(Area(name))):
                relations[r["id"]] = r
            print(f"[BIKE] {name}: {len(found)} ways", flush=True)

    # --- cycle routes; several relations with the same number and colour are parts of one
    routes, of_way = {}, collections.defaultdict(set)
    rank = {"icn": 0, "ncn": 1, "rcn": 2, "lcn": 3}
    for r in sorted(relations.values(), key=lambda r: (rank.get(r["tags"].get("network", ""), 4), r["id"])):
        t = r["tags"]
        color = t.get("colour") or t.get("osmc:symbol", "").split(":")[0]
        color = build_map.COLORS.index(color) if color in build_map.COLORS else OTHER
        ref, name, about = (" ".join(t.get(k, "").replace("\t", " ").split()) for k in ("ref", "name", "description"))
        if not ref and not name:
            continue
        if len(ref) > 8 and not ref[0].isdigit():  # a name in the wrong place
            ref, name = "", ref if name in ref else name
        key = (ref, color, name if not ref else "")
        kept = routes.setdefault(key, {"number": len(routes), "ref": ref, "color": color, "name": "", "about": "", "metres": 0.0})
        kept["name"], kept["about"] = kept["name"] or (name if name != ref else ""), kept["about"] or about.replace(" - ", " – ")
        for m in r["members"]:
            if m["type"] == "way":
                of_way[m["ref"]].add(kept["number"])
    table = sorted(routes.values(), key=lambda r: r["number"])

    # --- a node is where pieces meet or end
    pieces = [(n, look, p) for n, look, p in ways.values()]
    uses = collections.Counter()
    for _, _, points in pieces:
        uses.update(points[1:-1])
        uses.update({points[0]: 2, points[-1]: 2})
    edges = []
    for number, look, points in pieces:
        # The ones with a colour first, then the longer network
        names = tuple(sorted(of_way.get(number, ()), key=lambda i: (table[i]["color"] == OTHER, i)))
        start = 0
        for i in range(1, len(points)):
            if i == len(points) - 1 or uses[points[i]] > 1:
                edges.append(Edge((names, *look), points[start : i + 1]))
                start = i
    raw = len(edges), sum(e.length for e in edges)
    edges = join(join(prune(edges)))
    # Only the cycle routes with something on our maps, numbered without gaps
    left = {i for e in edges for i in e.look[0]}
    table = [r for r in table if r["number"] in left]
    new = {r["number"]: i for i, r in enumerate(table)}
    for r in table:
        r["number"] = new[r["number"]]
    for e in edges:
        e.look = tuple(new[i] for i in e.look[0]), *e.look[1:]
    edges.sort(key=lambda e: (e.a, e.b, e.length))
    part = 400
    with concurrent.futures.ProcessPoolExecutor(12) as ex:
        lines = [l for found in ex.map(level_all, [[e.points for e in edges[i : i + part]] for i in range(0, len(edges), part)]) for l in found]

    names, nodes, periods, packed = {}, {}, {}, []
    sums = collections.Counter()
    for e, line in zip(edges, lines):
        on, kind, level, traffic, oneway, speed, shut = e.look
        for i in on:
            table[i]["metres"] += e.length
        mark = 0 if shut is None else periods.setdefault(shut, len(periods) + 1) << 2
        color = table[on[0]]["color"] if on else kind
        name = names.setdefault(",".join(map(str, on)), len(names))
        packed.append((name, color, level | traffic << 2 | (kind - ROAD) << 4, int(oneway), speed, nodes.setdefault(e.a, len(nodes)), nodes.setdefault(e.b, len(nodes)), [(*p, mark) for p in line]))
        sums["marked" if on else "unmarked"] += e.length
        sums[f"level {level}"] += e.length
        sums[f"kind {kind}"] += e.length
    net = build_map.pack(names, periods, nodes, packed, [])
    parts = collections.defaultdict(list)
    for e in edges:
        for i in e.look[0]:
            parts[i].append(e)
    roads = collections.defaultdict(list)
    for e in edges:
        roads[e.a].append((e.b, e))
        if not e.look[4]:
            roads[e.b].append((e.a, e))
    good = 0
    for r in table:
        r["line"], own = "", parts[r["number"]]
        line, share = whole(own) if r["metres"] > 1000 else ([], 0.0)
        # One that branches, or that our maps have only in pieces, has no way through
        if share < 0.6:
            continue
        points = guides(line)
        cost, on, kept = min((ridden(roads, own, p) for p in (points, points[::-1])), key=lambda v: v[0])
        if len(kept) > 1 and (on > 0.9 or on > 0.75 and cost < 1.3 * r["metres"] + 500):
            r["line"] = ";".join("%d,%d" % tuple(round(v) for v in btr.latlon_to_utm34n(*p)) for p in kept)
            good += 1
        else:
            print(f"[BIKE]   no way through {r['ref']} {r['name']}: {share:.0%} of {r['metres'] / 1000:.1f} km, {cost / 1000:.1f} km, {on:.0%} on it")
    print(f"[BIKE] {good} routes have a way from one end to the other")
    head = "\n".join("\t".join(map(str, (r["ref"], r["color"], r["name"], r["about"], round(r["metres"]), r["line"]))) for r in table).encode()
    data = struct.pack(">i", len(net)) + net + struct.pack(">i", len(head)) + head
    OUT.write_bytes(data)
    print(f"[BIKE] {raw[0]} pieces with {raw[1] / 1000:.0f} km, kept {len(edges)} edges, {sum(map(len, lines))} points, {len(nodes)} nodes, {len(table)} routes, {len(data) // 1024} KB, packed {len(zlib.compress(data, 9)) // 1024} KB")
    print("[BIKE]", {k: round(v / 1000) for k, v in sorted(sums.items())}, "km; closed for a part of the year:", list(periods), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
