"""Gorges of a map: ladders, iron steps, footbridges and chains on the marked trails, and the streams beside them.

OpenStreetMap tells where the aids are, the terrain how steep they stand. The floor of a gorge is only a few metres
wide, so the lines of the trails and streams are first moved a little to where the terrain shows the floor.
Used by build_range_map.py for the maps with "gorges".
"""

from __future__ import annotations

import math
from typing import Any

import range_dem
import range_osm
from range_osm import dist

QUERY = """[out:json][timeout:170];
(
  way["waterway"~"^(river|stream)$"]({b});
);
out body;
>;
out skel qt;
"""
OFFSET = 0.5  # step of the search to the sides in metres
AIDS = ("ladder", "rungs", "steps", "planks", "suspension", "road")  # parts of a trail that do not lie on the ground
LABEL = {"ladder": "rebrík", "rungs": "kramle", "steps": "stúpačky", "planks": "lávka", "suspension": "visutá lávka", "road": "most"}
FOOTWAYS = ("path", "footway", "steps", "ladder", "via_ferrata")

Point = tuple[float, float]


def is_oneway(tags: dict[str, str]) -> bool:
    return tags.get("oneway:foot") == "yes" or (tags.get("oneway") == "yes" and tags.get("highway") in FOOTWAYS)


def aid_of(tags: dict[str, str], paved: bool) -> str:
    """What the tags of a way promise; the slope of the ground decides the rest in Gorges._aid."""
    if tags.get("highway") == "ladder" or tags.get("ladder", "no") != "no":
        return "ladder"
    if tags.get("rungs", "no") != "no" or "assisted_trail" in tags or tags.get("highway") == "via_ferrata":
        return "rungs"
    if tags.get("bridge", "no") != "no":
        return "road" if paved else "suspension" if tags["bridge"] == "suspension_bridge" else "planks"
    if tags.get("highway") == "steps" and is_oneway(tags):
        return "ladder"
    return "rope" if tags.get("safety_rope", "no") != "no" else ""


def simplify(pts: list[Point], tolerance: float) -> list[Point]:
    """Douglas-Peucker."""
    if len(pts) < 3:
        return pts
    (ax, az), (bx, bz) = pts[0], pts[-1]
    dx, dz = bx - ax, bz - az
    length = dx * dx + dz * dz
    far, at = 0.0, 0
    for i, (x, z) in enumerate(pts[1:-1], 1):
        t = max(0.0, min(1.0, ((x - ax) * dx + (z - az) * dz) / length)) if length > 0.0 else 0.0
        d = math.hypot(ax + dx * t - x, az + dz * t - z)
        if d > far:
            far, at = d, i
    if far <= tolerance:
        return [pts[0], pts[-1]]
    return simplify(pts[: at + 1], tolerance)[:-1] + simplify(pts[at:], tolerance)


def normals(pts: list[Point], reach: int = 3) -> list[Point]:
    """Unit vectors to the right of the direction of travel."""
    out = []
    for i in range(len(pts)):
        a, b = pts[max(0, i - reach)], pts[min(len(pts) - 1, i + reach)]
        d = max(1e-6, dist(a, b))
        out.append((-(b[1] - a[1]) / d, (b[0] - a[0]) / d))
    return out


def settle(costs: list[list[float]], heights: list[list[float]], fixed: set[int], turn: float, climb: float) -> list[int]:
    """The cheapest way through the rows of side positions (dynamic programming); fixed rows stay in the middle."""
    n, mid = len(costs[0]), len(costs[0]) // 2
    best = [0.0 if j == mid else 1e9 for j in range(n)] if 0 in fixed else costs[0][:]
    back: list[list[int]] = []
    for i in range(1, len(costs)):
        row, src = [], []
        for j in range(n):
            if i in fixed and j != mid:
                row.append(1e9)
                src.append(j)
                continue
            c, k = min((best[k] + turn * abs(j - k) + climb * abs(heights[i][j] - heights[i - 1][k]), k) for k in range(max(0, j - 1), min(n, j + 2)))
            row.append(c + costs[i][j])
            src.append(k)
        best = row
        back.append(src)
    j = min(range(n), key=lambda k: best[k])
    out = [j]
    for src in reversed(back):
        j = src[j]
        out.append(j)
    return out[::-1]


class Gorges:
    def __init__(self, m: Any) -> None:
        self.m = m
        self.osm = range_osm.fetch(f"{m.name}_streams", m.cfg["bbox"], range_dem.CACHE_DIR, QUERY)
        self.water = [w for w in self.osm.ways.values() if w.get("tags", {}).get("waterway") and w["tags"].get("tunnel", "no") == "no"]
        self.aids: list[dict[str, Any]] = []
        self.count: dict[str, float] = {}

    # --- trails --------------------------------------------------------------------------------------------------

    def _aid(self, kind: str, rise: float, length: float) -> str:
        grade = rise / max(0.5, length)
        if kind in ("ladder", "rungs") and rise >= 1.8 and grade >= 0.5:
            return kind
        if kind in ("ladder", "rungs"):
            return ("planks" if kind == "ladder" else "steps") if length >= 2.5 else ""
        if kind in ("planks", "suspension") and rise >= 2.0 and grade >= 0.75:
            return "ladder"
        return kind

    def trail(self, chain: list[int], edges: dict[tuple[int, int], dict[str, Any]], junction: Any) -> dict[str, Any]:
        """Points of a trail, the ranges of points that lead over an aid, and the aids themselves (in self.aids)."""
        m = self.m
        pts, kinds, tight, fixed, cross = [m.world(chain[0])], [], [], {0}, {0}
        for a, b in zip(chain, chain[1:]):
            w = edges[a, b]
            pa, pb = m.world(a), m.world(b)
            kind = aid_of(w["tags"], w["surface"] == "asphalt")
            gorge = kind != "" or is_oneway(w["tags"])
            n = max(1, round(dist(pa, pb))) if gorge else 1
            for k in range(1, n + 1):
                pts.append((pa[0] + (pb[0] - pa[0]) * k / n, pa[1] + (pb[1] - pa[1]) * k / n))
                kinds.append((kind, id(w)))
                tight.append(gorge)
            if junction(b):
                cross.add(len(pts) - 1)
            if junction(b) or not gorge:
                fixed.add(len(pts) - 1)
            if not gorge:
                fixed.add(len(pts) - 2)
        fixed.add(len(pts) - 1)
        # Every stretch inside a gorge on its own
        labels = [""] * len(kinds)
        i = 0
        while i < len(kinds):
            if not tight[i]:
                i += 1
                continue
            j = i
            while j < len(kinds) and tight[j]:
                j += 1
            part, names = self._stretch(pts[i : j + 1], kinds[i:j], {f - i for f in fixed if i <= f <= j})
            pts[i : j + 1] = part
            labels[i:j] = names
            i = j
        return self._assemble(pts, labels, tight, fixed, cross, [k[1] for k in kinds], edges, chain)

    def _stretch(self, pts: list[Point], kinds: list[tuple[str, int]], fixed: set[int]) -> tuple[list[Point], list[str]]:
        h = self.m.height
        side = self.m.cfg["gorges"]["side"]
        shifts = [k * OFFSET for k in range(-round(side / OFFSET), round(side / OFFSET) + 1)]
        nrm = normals(pts)
        rows = [[h(p[0] + n[0] * s, p[1] + n[1] * s) for s in shifts] for p, n in zip(pts, nrm)]
        mid = len(shifts) // 2
        # Bridges want the ground below their deck, trails the floor of the gorge
        deck: list[float | None] = [None] * len(pts)
        i = 0
        while i < len(kinds):
            j = i
            while j < len(kinds) and kinds[j] == kinds[i]:
                j += 1
            if kinds[i][0] in ("planks", "suspension", "road", "rungs"):
                for k in range(i, j + 1):
                    deck[k] = rows[i][mid] + (rows[j][mid] - rows[i][mid]) * (k - i) / (j - i)
            i = j
        costs = []
        for i, row in enumerate(rows):
            low = min(row)
            costs.append([(1.5 * max(0.0, v - deck[i] - 0.2) if deck[i] is not None else 0.6 * min(4.0, v - low)) + 0.12 * s * s for v, s in zip(row, shifts)])
        way = settle(costs, rows, fixed, 0.35, 0.35)
        pts = [(p[0] + n[0] * shifts[j], p[1] + n[1] * shifts[j]) for p, n, j in zip(pts, nrm, way)]
        ground = [h(*p) for p in pts]
        labels = []
        i = 0
        while i < len(kinds):
            j = i
            while j < len(kinds) and kinds[j] == kinds[i]:
                j += 1
            length = sum(dist(a, b) for a, b in zip(pts[i:j], pts[i + 1 : j + 1]))
            labels += [self._aid(kinds[i][0], abs(ground[j] - ground[i]), length)] * (j - i)
            i = j
        self._steep(ground, labels)
        return pts, labels

    @staticmethod
    def _steep(ground: list[float], labels: list[str]) -> None:
        """Steps in the rock that nobody has mapped get a ladder, and the mapped ladders reach to the end of theirs."""
        n = len(labels)
        grade = [abs(ground[min(n, i + 2)] - ground[max(0, i - 1)]) / (min(n, i + 2) - max(0, i - 1)) for i in range(n)]
        for i in range(n):
            if labels[i] in ("ladder", "rungs"):
                for step in (-1, 1):
                    k = i + step
                    while 0 <= k < n and abs(k - i) <= 5 and labels[k] in ("", "rope") and grade[k] >= 0.7:
                        k += step
                    for q in range(min(i, k - step), max(i, k - step) + 1):
                        labels[q] = labels[i]
        i = 0
        while i < n:
            j = i
            while j < n and labels[j] in ("", "rope") and grade[j] >= 0.95:
                j += 1
            if j > i and abs(ground[j] - ground[i]) >= 2.4:
                labels[i:j] = ["ladder"] * (j - i)
            i = max(j, i + 1)
        # A step of the ground between two ladders belongs to them
        i = 0
        while i < n:
            j = i
            while j < n and labels[j] == labels[i]:
                j += 1
            if labels[i] not in ("ladder", "rungs") and 0 < i and j < n and j - i <= 2 and labels[i - 1] in ("ladder", "rungs") and labels[j] in ("ladder", "rungs"):
                labels[i:j] = [labels[i - 1]] * (j - i)
            i = j

    def _assemble(self, pts, labels, tight, fixed, cross, ways, edges, chain) -> dict[str, Any]:
        tags = {id(edges[a, b]): edges[a, b]["tags"] for a, b in zip(chain, chain[1:])}
        out: list[Point] = [pts[0]]
        gaps: list[list[int]] = []
        m_step = self.m.cfg["trail_step"]
        i = 0
        while i < len(labels):
            j = i
            while j < len(labels) and labels[j] == labels[i] and tight[j] == tight[i]:
                j += 1
            part = pts[i : j + 1]
            kind = labels[i]
            length = sum(dist(a, b) for a, b in zip(part, part[1:]))
            rise = abs(self.m.height(*part[-1]) - self.m.height(*part[0]))
            if kind in ("ladder", "rungs") and math.hypot(length, rise) < 2.6:
                kind = ""
            if not tight[i]:
                line, walked = [part[0]], 0.0
                for k in range(i + 1, j + 1):
                    walked += dist(pts[k - 1], pts[k])
                    if k in cross or k == j or walked >= m_step:
                        line.append(pts[k])
                        walked = 0.0
            else:
                # Junctions and the places where the kind changes stay, the rest follows the turns
                keep = sorted({i, j} | {f for f in fixed if i <= f <= j})
                line = [part[0]]
                for a, b in zip(keep, keep[1:]):
                    line += self._shape(pts[a : b + 1], kind)[1:]
            if kind in AIDS:
                gaps.append([len(out) - 1, len(out) - 1 + len(line) - 1])
            if kind:
                self._add(kind, line, tags[ways[i]])
                self.count[kind] = self.count.get(kind, 0.0) + length
            out += line[1:]
            i = j
        # Points that fall together would make a piece without a direction
        place, clean = [], []
        for p in out:
            if clean and dist(clean[-1], p) < 0.15:
                clean[-1] = p
            else:
                clean.append(p)
            place.append(len(clean) - 1)
        gaps = [[place[a], place[b]] for a, b in gaps if place[b] > place[a]]
        merged: list[list[int]] = []
        for g in gaps:
            if merged and merged[-1][1] == g[0]:
                merged[-1][1] = g[1]
            else:
                merged.append(g)
        return {"points": clean, "gaps": merged}

    @staticmethod
    def _shape(part: list[Point], kind: str) -> list[Point]:
        if kind == "ladder":  # straight pieces
            n = max(1, math.ceil(dist(part[0], part[-1]) / 9.0))
            return [part[round(k * (len(part) - 1) / n)] for k in range(n + 1)]
        line = simplify(part, 0.30 if kind in AIDS else 0.45)
        out = [line[0]]
        for a, b in zip(line, line[1:]):  # no piece longer than 8 m, so that the trail follows the ground
            n = max(1, math.ceil(dist(a, b) / 8.0))
            out += [(a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n) for k in range(1, n + 1)]
        return out

    def _add(self, kind: str, line: list[Point], tags: dict[str, str]) -> None:
        self.aids.append({"kind": kind, "line": line, "name": tags.get("bridge:name") or tags.get("name", "")})

    # --- what the game builds --------------------------------------------------------------------------------------

    def _name(self, aid: dict[str, Any], falls: Any, streams: Any) -> str:
        line = aid["line"]
        mid = line[len(line) // 2]
        if aid["name"]:
            return aid["name"].replace("Stupačky", "Stúpačky")
        near = falls.near(mid, 60.0) or streams.near(mid, 45.0)
        return f"{near[0][1]} — {LABEL[aid['kind']]}" if near else LABEL[aid["kind"]].capitalize()

    def content(self, index: Any, found: list[dict[str, Any]]) -> dict[str, Any]:
        h = self.m.height
        falls = index([(self.m.grid.to_world(*q), n) for n, q in self._named_falls()])
        streams = index([(p, w["tags"]["name"]) for w in self.water if w["tags"].get("name") for i in w["nodes"] if (p := self._world(i))])
        ferratas, walkways, handlines = [], [], []
        for aid in self.aids:
            kind, line = aid["kind"], aid["line"]
            pts = [[round(x, 2), round(z, 2)] for x, z in line]
            side = self._wall(line)
            if kind == "rope":
                if sum(dist(a, b) for a, b in zip(line, line[1:])) >= 2.0:
                    handlines.append({"side": side, "points": pts})
                continue
            name = self._name(aid, falls, streams)
            if kind in ("ladder", "rungs"):
                if h(*line[0]) > h(*line[-1]):
                    pts.reverse()
                ferratas.append({"id": f"{kind}_{len(ferratas)}", "name": name, "grade": "A" if kind == "ladder" else "A/B", "style": kind, "summit_cross": False, "points": pts})
            else:
                walkways.append({"id": f"{kind}_{len(walkways)}", "name": name, "kind": kind, "side": side, "points": pts})
        print("[GORGES] " + ", ".join(f"{k} {v:.0f} m" for k, v in sorted(self.count.items())), flush=True)
        return {"ferratas": ferratas, "walkways": walkways, "handlines": handlines}

    def _wall(self, line: list[Point]) -> int:
        """1 when the rock stands to the right of the line, -1 to the left."""
        total = 0.0
        for p, n in zip(line, normals(line, 1)):
            total += self.m.height(p[0] + n[0] * 2.5, p[1] + n[1] * 2.5) - self.m.height(p[0] - n[0] * 2.5, p[1] - n[1] * 2.5)
        return 1 if total >= 0.0 else -1

    def _named_falls(self) -> list[tuple[str, Point]]:
        out = []
        for nid, nd in self.m.osm.nodes.items():
            tags = nd.get("tags", {})
            if tags.get("waterway") == "waterfall" and tags.get("name"):
                name = self.m.cfg["nodes"].get(nid, tags["name"])
                out.append((self.m.cfg["names"].get(name, name), self.m.osm.utm(nid)))
        return out

    # --- water -----------------------------------------------------------------------------------------------------

    def _world(self, node_id: int) -> Point | None:
        p = self.osm.utm(node_id)
        return None if p is None else self.m.grid.to_world(*p)

    def _runs(self, rivers: bool) -> list[tuple[dict[str, str], list[Point]]]:
        """Pieces of the streams inside the map, one point per metre, in the direction of the flow."""
        out = []
        for w in self.water:
            if (w["tags"]["waterway"] == "river") != rivers:
                continue
            run: list[Point] = []
            for i in [*w["nodes"], None]:
                p = self._world(i) if i is not None else None
                if p is not None and self.m.on_map(p, 30.0):
                    if run:
                        a, n = run[-1], max(1, round(dist(run[-1], p)))
                        run += [(a[0] + (p[0] - a[0]) * k / n, a[1] + (p[1] - a[1]) * k / n) for k in range(1, n + 1)]
                    else:
                        run.append(p)
                    continue
                if len(run) >= 4:
                    out.append((w["tags"], run))
                run = []
        return out

    def rivers(self) -> list[dict[str, Any]]:
        """The water level and width of the rivers from the terrain; their bed is cut into it."""
        m, g = self.m, self.m.grid
        runs = self._runs(True)
        shifts = [k * 1.0 for k in range(-14, 15)]
        shapes = []
        level_at: dict[Point, float] = {}
        for tags, pts in runs:
            nrm = normals(pts, 6)
            level, half, middle = [], [], []
            for p, n in zip(pts, nrm):
                row = [m.height(p[0] + n[0] * s, p[1] + n[1] * s) for s in shifts]
                low = min(row[10:19])
                at = min(range(10, 19), key=lambda k: (round(row[k] - low, 1), abs(k - 14)))
                left = next((at - k for k in range(at, -1, -1) if row[k] > low + 0.45), at)
                right = next((k - at for k in range(at, 29) if row[k] > low + 0.45), 28 - at)
                level.append(low)
                half.append(min(9.0, max(2.0, (left + right) * 0.5)))
                middle.append(min(3.0, max(-3.0, shifts[at] + (right - left) * 0.5)))
            level_at[tuple(round(v, 1) for v in pts[0])] = level[0]
            shapes.append((tags, pts, nrm, level, half, middle))
        out = []
        bed: dict[int, tuple[float, float]] = {}
        for tags, pts, nrm, level, half, middle in shapes:
            # Water does not flow uphill; from both ends, so that a bridge in the data does not push the level down
            down = level[:]
            for i in range(1, len(down)):
                down[i] = min(down[i], down[i - 1])
            up = level[:]
            for i in range(len(up) - 2, -1, -1):
                up[i] = max(up[i], up[i + 1])
            level = [(a + b) * 0.5 for a, b in zip(down, up)]

            def smooth(vals: list[float], reach: int = 7) -> list[float]:
                return [sum(vals[max(0, i - reach) : i + reach + 1]) / len(vals[max(0, i - reach) : i + reach + 1]) for i in range(len(vals))]

            level, half, middle = smooth(level), smooth(half), smooth(middle)
            line = [(p[0] + n[0] * s, p[1] + n[1] * s) for p, n, s in zip(pts, nrm, middle)]
            for p, y, r in zip(line, level, half):
                fx, fz = (p[0] + g.size_x * 0.5) / g.spacing, (p[1] + g.size_z * 0.5) / g.spacing
                k = int(r / g.spacing) + 1
                for rz in range(int(fz) - k, int(fz) + k + 2):
                    for cx in range(int(fx) - k, int(fx) + k + 2):
                        if 0 <= rz < g.h and 0 <= cx < g.w:
                            t = math.hypot(cx - fx, rz - fz) * g.spacing / (r + 0.6)
                            if t < 1.0 and t < bed.get(rz * g.w + cx, (9.0, 0.0))[0]:
                                bed[rz * g.w + cx] = (t, y)
            keep = sorted({*range(0, len(line), 6), len(line) - 1})
            out.append({"name": tags.get("name", ""), "kind": "river", "points": [[round(line[i][0], 2), round(line[i][1], 2), round(level[i], 2), round(half[i], 1)] for i in keep]})
        for at, (t, y) in bed.items():
            m.dem[at] = min(m.dem[at], y + m.offset - 0.25 - 0.55 * (1.0 - t * t))
        return out

    def streams(self, near_trail: Any) -> list[dict[str, Any]]:
        """Lines of the small streams along the lowest ground, beside the trail where both share the floor of a gorge."""
        m = self.m
        shifts = [k * OFFSET for k in range(-6, 7)]
        widths = m.cfg["gorges"]["streams"]
        out = []
        self.lines: list[tuple[str, list[Point]]] = []
        for tags, pts in self._runs(False):
            nrm = normals(pts)
            rows = [[m.height(p[0] + n[0] * s, p[1] + n[1] * s) for s in shifts] for p, n in zip(pts, nrm)]
            name = tags.get("name", "")
            half = widths.get(name, 0.75 if name else 0.5)
            costs = []
            for p, n, row in zip(pts, nrm, rows):
                low, close = min(row), near_trail(p) < 6.0
                costs.append([0.9 * min(4.0, v - low) + 0.03 * s * s + (1.4 * max(0.0, half + 1.0 - near_trail((p[0] + n[0] * s, p[1] + n[1] * s))) if close else 0.0) for v, s in zip(row, shifts)])
            way = settle(costs, rows, {0, len(pts) - 1}, 0.25, 0.1)
            line = [(p[0] + n[0] * shifts[j], p[1] + n[1] * shifts[j]) for p, n, j in zip(pts, nrm, way)]
            self.lines.append((name, line))
            out.append({"name": name, "kind": "stream", "width": round(half * 2.0, 1), "points": [[round(x, 2), round(z, 2)] for x, z in simplify(line, 0.35)]})
        return out

    def waterfalls(self, index: Any) -> list[dict[str, Any]]:
        """The steepest part of the stream at every named waterfall."""
        m = self.m
        at = index([(p, (k, i)) for k, (_, line) in enumerate(self.lines) for i, p in enumerate(line)])
        out: list[dict[str, Any]] = []
        for name, q in self._named_falls():
            near = at.near(m.grid.to_world(*q), 25.0)
            if not near or any(o["name"] == name and dist((o["top"][0], o["top"][2]), m.grid.to_world(*q)) < 60.0 for o in out):
                continue
            k, i = near[0][1]
            line = self.lines[k][1]
            hs = [m.height(*p) for p in line]
            best = (0.0, 0, 0)
            for a in range(max(0, i - 20), min(len(line), i + 20)):
                for b in range(a + 2, min(len(line), a + 26)):
                    drop = hs[a] - hs[b]
                    if drop - 0.7 * (b - a) > best[0]:
                        best = (drop - 0.7 * (b - a), a, b)
            _, a, b = best
            if b == 0 or hs[a] - hs[b] < 2.5:
                print(f"  [CHECK] waterfall {name}: no step in the terrain")
                continue
            (x0, z0), (x1, z1) = line[a], line[b]
            out.append({"id": f"fall_{len(out)}", "name": name, "top": [round(x0, 2), round(hs[a], 2), round(z0, 2)], "bottom": [round(x1, 2), round(hs[b], 2), round(z1, 2)], "width": 2.4})
        return out
