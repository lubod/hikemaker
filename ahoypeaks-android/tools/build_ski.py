#!/usr/bin/env python3
"""Builds app/src/main/assets/map/ski.dat: lifts and pistes of ski resorts as a network that leads over both.

Usage: build_ski.py        (after build_map.py, it needs the same heights)

Everything comes from OpenStreetMap. Pistes lead down, lifts up; short ways on foot join what lies side by side at the stations.
What is open today no public source says, the app asks the skier.
"""

from __future__ import annotations

import collections
import math
import struct

from build_places import Area

import build_map
import overpass
import build_tatry_route as btr

OUT = build_map.OUT / "ski.dat"
# The station where a day usually begins and the highest one; names of stations that are one place
RESORTS = [{
    "id": "jasna", "name": "Jasná", "area": "nizke_tatry", "bbox": (48.905, 19.555, 49.005, 19.645), "base": "Biela Púť", "top": "Chopok",
    "page": "https://www.jasna.sk/", "alias": {"Chopok sever": "Chopok", "Chopok juh": "Chopok"},
}]
QUERY = """(wr["piste:type"]({b});way["aerialway"]({b});way["railway"="funicular"]({b});node["aerialway"="station"]({b}););out geom;"""
LEVELS = {"novice": 0, "easy": 1, "intermediate": 2, "advanced": 3, "expert": 3}
LIFT, WALK = 4, 5  # kinds of edges behind the levels, Ski in the app has the same numbers
KINDS = {  # kind in the app, metres per second and minutes of waiting
    "gondola": (0, 5.0, 3), "cable_car": (0, 7.0, 5), "mixed_lift": (0, 5.0, 3), "funicular": (1, 4.0, 3), "chair_lift": (2, 2.4, 3),
    "platter": (3, 3.0, 2), "t-bar": (3, 3.0, 2), "j-bar": (3, 3.0, 2), "drag_lift": (3, 3.0, 2), "rope_tow": (4, 1.5, 1), "magic_carpet": (4, 0.7, 1),
}
SPEED = {0: 3.0, 1: 5.0, 2: 6.0, 3: 5.0, WALK: 1.0}  # metres per second with the usual stops
AT_STATION = 80.0  # metres between a station and the pistes that belong to it
BETWEEN = 150.0  # and between two stations where people change


class Line:
    def __init__(self, level: int, label: str, points: list, both: bool, speed: float) -> None:
        self.level, self.label, self.points, self.both, self.speed = level, label, points, both, speed


def label(*parts) -> str:
    return "\t".join("" if p is None else str(p) for p in parts)


def clock(text: str) -> tuple[int, int] | tuple[None, None]:
    """The first hours of the day in opening_hours, in minutes."""
    found = build_map.re.search(r"(\d\d):(\d\d)-(\d\d):(\d\d)", text)
    return (int(found[1]) * 60 + int(found[2]), int(found[3]) * 60 + int(found[4])) if found else (None, None)


def inside(p: tuple, ring: list) -> bool:
    odd = False
    for (ax, ay), (bx, by) in zip(ring, ring[1:]):
        if (ay > p[1]) != (by > p[1]) and p[0] < (bx - ax) * (p[1] - ay) / (by - ay) + ax:
            odd = not odd
    return odd


def nearest(p: tuple, line: list) -> tuple[float, int, tuple]:
    """Metres to a line, the number of its part and the point there."""
    best = (math.inf, 0, line[0])
    for i, (a, b) in enumerate(zip(line, line[1:])):
        dx, dy = b[0] - a[0], b[1] - a[1]
        size = dx * dx + dy * dy
        t = 0.0 if size == 0 else max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / size))
        q = (a[0] + t * dx, a[1] + t * dy)
        best = min(best, (math.dist(p, q), i, q))
    return best


def joint(line: list, p: tuple) -> tuple[float, tuple]:
    """Gives the line a point where it is nearest to p."""
    d, i, q = nearest(p, line)
    near = min((line[i], line[i + 1]), key=lambda v: math.dist(v, q))
    if math.dist(near, q) < 4:
        return math.dist(p, near), near
    line.insert(i + 1, q)
    return d, q


def resort(r: dict) -> dict:
    areas = [Area(r["area"])]
    high = lambda p: build_map.height(areas, *p)
    elements = overpass.fetch(f"ski_{r['id']}", QUERY, r["bbox"])
    utm = lambda points: [tuple(round(v, 2) for v in btr.latlon_to_utm34n(p["lat"], p["lon"])) for p in points]
    ways = [(e["tags"], utm(e["geometry"])) for e in elements if e["type"] == "way" and "geometry" in e]

    # --- surfaces, they also know the names of the lines in them
    surfaces, names = [], {}
    for e in elements:
        t = e.get("tags", {})
        if t.get("piste:type") != "downhill" or t.get("piste:difficulty") not in LEVELS:
            continue
        ref = t.get("piste:ref") or t.get("ref")
        name = t.get("piste:name") or t.get("name")
        if ref and name:
            names.setdefault(ref, collections.Counter())[" – ".join(s.strip() for s in name.replace(" - ", " – ").split(" – "))] += 1
        if e["type"] == "way" and e["geometry"][0] == e["geometry"][-1]:
            rings = [utm(e["geometry"])]
        elif e["type"] == "relation":
            parts = [[(p["lat"], p["lon"]) for p in m["geometry"]] for m in e["members"] if m["type"] == "way" and m["role"] != "inner" and m.get("geometry")]
            rings = [[btr.latlon_to_utm34n(*p) for p in ring] for ring in build_map.close(parts)]
        else:
            continue
        surfaces += [(LEVELS[t["piste:difficulty"]], ref, ring) for ring in rings]
    names = {ref: found.most_common(1)[0][0] for ref, found in names.items()}

    # --- lifts
    lines, ends = [], []
    stations = [(e["tags"]["name"], utm([e])[0]) for e in elements if e["type"] == "node" and "name" in e["tags"]]
    for t, p in ways:
        kind = KINDS.get("funicular" if t.get("railway") == "funicular" else t.get("aerialway", ""))
        if kind is None or min(nearest(q, line)[0] for q in (p[0], p[-1]) for s, line in ways if s.get("piste:type") == "downhill") > BETWEEN:
            continue
        if high(p[0]) > high(p[-1]):
            p = p[::-1]
        length = sum(math.dist(a, b) for a, b in zip(p, p[1:]))
        speed = 5.0 if kind[0] == 2 and (t.get("aerialway:bubble") == "yes" or int(t.get("aerialway:occupancy", 0)) >= 6) else kind[1]
        ride = float(t["aerialway:duration"]) if "aerialway:duration" in t else length / speed / 60
        both = kind[0] < 2  # a cabin takes people down too
        text = label("L", t.get("ref"), (t.get("name") or "").replace(" - ", " – "), kind[0], *clock(t.get("opening_hours", "")))
        lines.append(Line(LIFT, text, p, both, length / (ride + kind[2]) / 60))
        ends += [(p[0], kind[0], length), (p[-1], kind[0], length)]

    # --- pistes
    pistes = []
    for t, p in ways:
        if t.get("piste:type") != "downhill" or p[0] == p[-1]:
            continue
        ref = t.get("piste:ref") or t.get("ref")
        level = LEVELS.get(t.get("piste:difficulty"))
        middle = p[len(p) // 2] if len(p) > 2 else ((p[0][0] + p[1][0]) / 2, (p[0][1] + p[1][1]) / 2)
        if ref is None:
            ref = next((s[1] for s in surfaces if s[1] and (level is None or s[0] == level) and inside(middle, s[2])), None)
        drop = high(p[0]) - high(p[-1])
        if drop < 0:
            p = p[::-1]
        pistes.append([level, ref, names.get(ref) or (t.get("piste:name") or t.get("name") or "").replace(" - ", " – ") or None, p, abs(drop) < 3 and t.get("oneway") != "yes"])
    # A piece without a level leads to a piste, so it has the level of that
    for s in pistes:
        if s[0] is None:
            s[0] = next((o[0] for o in pistes if o[0] is not None and s[3][-1] in o[3]), 1)
    # One number has one level: short pieces that join pistes are often drawn as easier ones
    length = lambda p: sum(math.dist(a, b) for a, b in zip(p, p[1:]))
    share = collections.defaultdict(collections.Counter)
    for level, ref, _, p, _ in pistes:
        share[ref][level] += length(p)

    # --- ways on foot, before the lines are cut
    walks, joints = [], set()

    def walk(a: tuple, b: tuple) -> None:
        joints.update((a, b))
        if math.dist(a, b) > 0.5:
            walks.append((a, b))

    for p, kind, _ in ends:
        near = sorted((nearest(p, s[3])[0], i) for i, s in enumerate(pistes))
        seen = collections.Counter()
        for d, i in near:
            if d > AT_STATION or sum(seen.values()) >= 6:
                break
            if seen[pistes[i][1]] < 2:
                seen[pistes[i][1]] += 1
                walk(p, joint(pistes[i][3], p)[1])
    for i, (p, kind, _) in enumerate(ends):
        for q, other, _ in ends[:i]:
            if 0.5 < math.dist(p, q) < BETWEEN:
                walk(p, q)
    # Where a piste ends beside another one
    starts = collections.Counter(s[3][0] for s in pistes)
    for s in pistes:
        end = s[3][-1]
        if end in joints or any(end in o[3] for o in pistes if o is not s):
            continue
        d, i = min((nearest(end, o[3])[0], i) for i, o in enumerate(pistes) if o is not s)
        if d < 45:
            walk(end, joint(pistes[i][3], end)[1])
    for level, ref, name, p, both in pistes:
        lines.append(Line(level, label("P", ref, name, share[ref].most_common(1)[0][0] if ref else level), p, both, SPEED[level]))
    lines += [Line(WALK, "", [a, b], True, SPEED[WALK]) for a, b in dict.fromkeys(walks)]

    # --- the stations
    found = {}
    for p, kind, size in sorted(ends, key=lambda s: (s[1], -s[2])):
        if kind == 4:
            continue
        d, name = min((math.dist(p, q), n) for n, q in stations)
        name = r["alias"].get(name, name)
        if d < 60 and all(n != name or math.dist(p, q) > 400 for n, q in found):
            found[name, p] = None
    return {"lines": lines, "surfaces": surfaces, "stations": list(found), "high": high, "areas": areas}


def cut(made: dict, names: dict, nodes: dict, edges: list) -> None:
    """Edges between the places where lines meet, as build_map.network makes them."""
    uses = collections.Counter(p for s in made["lines"] for p in s.points)
    ends = {p for s in made["lines"] for p in (s.points[0], s.points[-1])}
    for s in made["lines"]:
        start = 0
        for i in range(1, len(s.points)):
            if i < len(s.points) - 1 and uses[s.points[i]] < 2 and s.points[i] not in ends:
                continue
            part = s.points[start : i + 1]
            start = i
            if s.level < LIFT:
                part = build_map.dense(part, 15.0)
                heights = build_map.smooth(part, [made["high"](p) for p in part])
            else:  # a cabin hangs between its stations
                a, b = made["high"](part[0]), made["high"](part[-1])
                at = [0.0]
                for p, q in zip(part, part[1:]):
                    at.append(at[-1] + math.dist(p, q))
                heights = [a + (b - a) * d / max(at[-1], 0.1) for d in at]
            ids = [nodes.setdefault(p, len(nodes)) for p in (part[0], part[-1])]
            edges.append((names.setdefault(s.label, len(names)), s.level, 1 << s.level, int(not s.both), max(1, round(s.speed * 10)), *ids,
                          [(round(e * 10), round(n * 10), round(h * 10), 0) for (e, n), h in zip(part, heights)]))


def check(r: dict, made: dict, names: dict, nodes: dict, edges: list) -> None:
    """Says which lifts and pistes nobody can get to from the base, and where the skier cannot go on."""
    text = list(names)
    out, back = collections.defaultdict(list), collections.defaultdict(list)
    for name, level, _, oneway, speed, a, b, points in edges:
        out[a].append((b, level)), back[b].append((a, level))
        if not oneway:
            out[b].append((a, level)), back[a].append((b, level))
    base = next(p for n, p in made["stations"] if n == r["base"])
    begin = nodes[base]

    def reach(links: dict, hardest: int) -> set:
        seen, todo = {begin}, [begin]
        while todo:
            for v, level in links[todo.pop()]:
                if v not in seen and (level <= hardest or level >= LIFT):
                    seen.add(v), todo.append(v)
        return seen

    for hardest, word in ((1, "blue"), (2, "red"), (3, "black")):
        there, home = reach(out, hardest), reach(back, hardest)
        lost = collections.Counter()
        for name, level, _, _, _, a, b, points in edges:
            if level <= hardest or level == LIFT:
                metres = sum(math.dist(p[:2], q[:2]) for p, q in zip(points, points[1:])) / 10
                if a not in there:
                    lost["no way to " + " ".join(text[name].split("\t")[:3])] += metres
                elif b not in home:
                    lost["no way back from " + " ".join(text[name].split("\t")[:3])] += metres
        print(f"[{r['name']}] {word}: " + ("everything joined" if not lost else "; ".join(f"{k} {v:.0f} m" for k, v in lost.most_common())))
    sums = collections.Counter()
    for e in edges:
        sums[e[1]] += sum(math.dist(p[:2], q[:2]) for p, q in zip(e[7], e[7][1:])) / 10000
    print(f"[{r['name']}] km by level: " + ", ".join(f"{k}: {sums[k]:.1f}" for k in sorted(sums)) + f"; {len(edges)} edges, {len(made['surfaces'])} surfaces, stations: " + ", ".join(n for n, _ in made["stations"]))
    print(f"[{r['name']}] runs: " + "; ".join(sorted(" ".join(n.split("\t")[1:4]) for n in names if n)))


def main() -> int:
    names, nodes, edges, posts, surfaces, heads = {"": 0}, {}, [], [], [], []
    for r in RESORTS:
        made = resort(r)
        cut(made, names, nodes, edges)
        check(r, made, names, nodes, edges)
        first = len(posts)
        posts += [(n, round(p[0]), round(p[1])) for n, p in made["stations"]]
        surfaces += made["surfaces"]
        es, ns = [p[0] for s in made["lines"] for p in s.points], [p[1] for s in made["lines"] for p in s.points]
        heads.append("\t".join(map(str, (r["id"], r["name"], r["base"], r["top"], r["page"], first, len(posts), *(round(v) for v in (min(es), min(ns), max(es), max(ns)))))))
    network = build_map.pack(names, {}, nodes, edges, posts)
    head = "\n".join(heads).encode()
    out = bytearray(struct.pack(">i", len(network)) + network + struct.pack(">H", len(head)) + head + struct.pack(">i", len(surfaces)))
    for level, _, ring in surfaces:
        line = [(round(e), round(n)) for e, n in build_map.simplify(ring[: len(ring) // 2 + 1], 1.5)[:-1] + build_map.simplify(ring[len(ring) // 2 :], 1.5)]
        out += struct.pack(">BHii", level, len(line), *line[0]) + b"".join(struct.pack(">hh", q[0] - p[0], q[1] - p[1]) for p, q in zip(line, line[1:]))
    OUT.write_bytes(out)
    print(f"[SKI] {len(out) // 1024} KB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
