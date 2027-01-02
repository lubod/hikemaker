#!/usr/bin/env python3
"""Builds app/src/main/assets/walk/: what the walk in 3D needs from the models and textures of the game.

trees.webp    pictures of trees, dwarf pines and grass, drawn here from the branches of the game
*.jpg         the ground
hiker.dat     the walking person: the mesh, its bones in every phase of the step

Needs ffmpeg and EGL with OpenGL ES 3 (Mesa draws also without a graphics card). Everything used is CC0, see the
ATTRIBUTION.md files in ahoypeaks-godot/assets.
"""
from __future__ import annotations

import ctypes as c
import json
import math
import random
import struct
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / "ahoypeaks-godot" / "assets"
OUT = ROOT / "ahoypeaks-android" / "app" / "src" / "main" / "assets" / "walk"
GROUNDS = ("meadow", "forest", "cobble", "rock", "dirt")
CELL = 256
FINER = 4  # every picture is drawn larger and made smaller
FRAMES = 16
CLOTHES = {"Skin": (0.80, 0.62, 0.50), "Hair": (0.26, 0.17, 0.11), "Top": (0.78, 0.22, 0.16), "Pants": (0.27, 0.31, 0.38), "Gear": (1, 1, 1)}

VERTEX = b"""#version 300 es
in vec3 p; in vec2 t; in float s; uniform vec2 size; uniform float turn; out vec2 uv; out float shade;
void main() {
  float x = p.x * cos(turn) + p.z * sin(turn), z = p.z * cos(turn) - p.x * sin(turn);
  gl_Position = vec4(2.0 * x / size.x, 2.0 * p.y / size.y - 1.0, -z / 20.0, 1.0);
  uv = t; shade = s * (0.84 + 0.16 * clamp(z / size.x * 2.0, -1.0, 1.0));
}"""
FRAGMENT = b"""#version 300 es
precision highp float;
in vec2 uv; in float shade; uniform sampler2D image; uniform vec4 tint; out vec4 color;
void main() {
  vec4 c = tint.a > 0.5 ? vec4(tint.rgb, 1.0) : texture(image, uv) * vec4(tint.rgb, 1.0);
  if (c.a < 0.4) discard;
  color = vec4(c.rgb * shade, 1.0);
}"""


class Painter:
    """Draws textured triangles into a picture."""

    def __init__(self) -> None:
        egl = c.CDLL("libEGL.so.1")
        self.gl = c.CDLL("libGLESv2.so.2")
        egl.eglGetPlatformDisplay.restype = c.c_void_p
        egl.eglCreateContext.restype = c.c_void_p
        display = c.c_void_p(egl.eglGetPlatformDisplay(0x31DD, None, None))
        assert egl.eglInitialize(display, None, None), "no EGL"
        egl.eglBindAPI(0x30A0)
        config, count = c.c_void_p(), c.c_int()
        egl.eglChooseConfig(display, (c.c_int * 5)(0x3040, 0x40, 0x3033, 0, 0x3038), c.byref(config), 1, c.byref(count))
        context = egl.eglCreateContext(display, config, None, (c.c_int * 3)(0x3098, 3, 0x3038))
        assert egl.eglMakeCurrent(display, None, None, c.c_void_p(context)), "no OpenGL ES 3"
        g = self.gl
        self.program = g.glCreateProgram()
        for kind, text in ((0x8B31, VERTEX), (0x8B30, FRAGMENT)):
            shader = g.glCreateShader(kind)
            g.glShaderSource(shader, 1, c.byref(c.c_char_p(text)), None)
            g.glCompileShader(shader)
            g.glAttachShader(self.program, shader)
        for i, name in enumerate((b"p", b"t", b"s")):
            g.glBindAttribLocation(self.program, i, name)
        g.glLinkProgram(self.program)
        ok = c.c_int()
        g.glGetProgramiv(self.program, 0x8B82, c.byref(ok))
        assert ok.value, "the shader does not work"
        g.glUseProgram(self.program)
        g.glEnable(0x0B71)
        self.textures: dict[Path, int] = {}

    def texture(self, path: Path) -> int:
        if path not in self.textures:
            raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-vf", "scale=512:512", "-f", "rawvideo", "-pix_fmt", "rgba", "-"], capture_output=True, check=True).stdout
            name = c.c_uint()
            self.gl.glGenTextures(1, c.byref(name))
            self.gl.glBindTexture(0x0DE1, name)
            self.gl.glTexImage2D(0x0DE1, 0, 0x8058, 512, 512, 0, 0x1908, 0x1401, raw)
            self.gl.glGenerateMipmap(0x0DE1)
            self.textures[path] = name.value
        return self.textures[path]

    def draw(self, parts: list[tuple[list[float], Path | None, tuple[float, float, float]]], width: int, height: int, size: tuple[float, float], turn: float) -> bytes:
        """`parts` are triangles (x y z u v shade), a texture or None, and a tint. Returns premultiplied RGBA."""
        g = self.gl
        w, h = width * FINER, height * FINER
        frame, color, depth = c.c_uint(), c.c_uint(), c.c_uint()
        g.glGenFramebuffers(1, c.byref(frame))
        g.glBindFramebuffer(0x8D40, frame)
        for name, form, place in ((color, 0x8058, 0x8CE0), (depth, 0x81A6, 0x8D00)):
            g.glGenRenderbuffers(1, c.byref(name))
            g.glBindRenderbuffer(0x8D41, name)
            g.glRenderbufferStorage(0x8D41, form, w, h)
            g.glFramebufferRenderbuffer(0x8D40, place, 0x8D41, name)
        g.glViewport(0, 0, w, h)
        g.glClearColor(c.c_float(0), c.c_float(0), c.c_float(0), c.c_float(0))
        g.glClear(0x4100)
        g.glUniform2f(g.glGetUniformLocation(self.program, b"size"), c.c_float(size[0]), c.c_float(size[1]))
        g.glUniform1f(g.glGetUniformLocation(self.program, b"turn"), c.c_float(turn))
        for data, path, tint in parts:
            array = (c.c_float * len(data))(*data)
            for i, (count, offset) in enumerate(((3, 0), (2, 12), (1, 20))):
                g.glEnableVertexAttribArray(i)
                g.glVertexAttribPointer(i, count, 0x1406, 0, 24, c.cast(c.addressof(array) + offset, c.c_void_p))
            if path:
                g.glBindTexture(0x0DE1, self.texture(path))
            g.glUniform4f(g.glGetUniformLocation(self.program, b"tint"), *(c.c_float(v) for v in tint), c.c_float(0 if path else 1))
            g.glDrawArrays(4, 0, len(data) // 6)
        pixels = c.create_string_buffer(w * h * 4)
        g.glReadPixels(0, 0, w, h, 0x1908, 0x1401, pixels)
        g.glDeleteFramebuffers(1, c.byref(frame))
        g.glDeleteRenderbuffers(1, c.byref(color))
        g.glDeleteRenderbuffers(1, c.byref(depth))
        return subprocess.run(
            ["ffmpeg", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{w}x{h}", "-i", "-", "-vf", f"vflip,scale={width}:{height}:flags=area", "-f", "rawvideo", "-pix_fmt", "rgba", "-"],
            input=pixels.raw, capture_output=True, check=True).stdout


def mix(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def bough(out: list[float], origin, ang: float, length: float, half: float, lift: float, droop: float, roll: float, shade, window=(0.0, 0.0, 1.0, 1.0)) -> None:
    """A bent branch, the same as _add_bough_card of the game."""
    f = (math.cos(ang), math.sin(ang))
    right = (-f[1], f[0])
    raise_ = 0.24 * half
    up = (right[0] * roll * raise_, raise_, right[1] * roll * raise_)
    rows = []
    for s in range(4):
        t = s / 3
        x, y, z = origin[0] + f[0] * t * length, origin[1] + lift * t - droop * t * t, origin[2] + f[1] * t * length
        w = half * (1 - t * 0.22)
        v = window[3] + (window[1] - window[3]) * t
        m = (window[0] + window[2]) / 2
        rows.append([
            (x - right[0] * w + up[0], y + up[1], z - right[1] * w + up[2], window[0], v),
            (x, y, z, m, v),
            (x + right[0] * w + up[0], y + up[1], z + right[1] * w + up[2], window[2], v),
        ])
    for a, b in zip(rows, rows[1:]):
        for k in (0, 1):
            for p in (a[k], a[k + 1], b[k + 1], a[k], b[k + 1], b[k]):
                out.extend((*p, shade(p[0], p[1], p[2])))


def trunk(height: float, low: float, high: float, lean=lambda t: 0.0) -> list[float]:
    out: list[float] = []
    for s in range(6):
        t0, t1 = s / 6, (s + 1) / 6
        for i in range(8):
            a0, a1 = i * math.tau / 8, (i + 1) * math.tau / 8
            r0, r1 = mix(low, high, t0), mix(low, high, t1)
            q = [(lean(t0) + math.cos(a) * r, t * height, math.sin(a) * r, a / math.tau * 2, t * height / 2) for a, r, t in ((a0, r0, t0), (a1, r0, t0), (a1, r1, t1), (a0, r1, t1))]
            for p in (q[0], q[1], q[2], q[0], q[2], q[3]):
                out.extend((*p, 0.75 + 0.25 * math.cos((a0 + a1) / 2)))
    return out


def spruce(seed: int, height: float, whorls: int, lowest: float, widest: float):
    rng = random.Random(seed)
    out: list[float] = []

    def shade(x, y, z):
        reach = max(0.3, mix(widest, 0.4, max(0.0, (y - lowest) / (height - lowest)) ** 0.84))
        return mix(0.42, 1.12, min(1.0, math.hypot(x, z) / reach)) * mix(0.8, 1.1, y / height)

    for w in range(whorls):
        t = w / (whorls - 1)
        y = mix(lowest, height - 0.25, t)
        count = 8 if t < 0.4 else 6 if t < 0.8 else 4
        length = mix(widest, 0.62, t ** 0.9)
        for i in range(count):
            bough(out, (0, y + rng.uniform(-0.18, 0.18), 0), i * math.tau / count + w * 0.82 + rng.uniform(-0.26, 0.26), length * rng.uniform(0.8, 1.15),
                  mix(widest * 0.46, 0.55, t), mix(-0.28, 0.62, t), mix(1.15, 0.05, t), rng.uniform(-0.62, 0.62), shade)
    bough(out, (0, height - 0.9, 0), 0, 0.12, 0.3, 0.95, 0, 0, shade)
    bough(out, (0, height - 0.9, 0), 1.6, 0.12, 0.3, 0.95, 0, 0, shade)
    return [(trunk(height * 0.95, 0.17, 0.03), GAME / "textures" / "spruce_bark_albedo.png", (0.8, 0.75, 0.7)), (out, GAME / "textures" / "spruce_bough_albedo.png", (1.25, 1.3, 1.15))]


def leafy(seed: int, height: float, wide: float, low: float):
    """A beech or an oak: leaves on a crown of several balls."""
    rng = random.Random(seed)
    balls = [(rng.uniform(-0.45, 0.45) * wide, mix(low, height, rng.uniform(0.3, 0.7)), rng.uniform(-0.45, 0.45) * wide, rng.uniform(0.42, 0.62) * wide) for _ in range(9)]
    balls += [(0, mix(low, height, 0.5), 0, wide * 0.7), (0, height - wide * 0.5, 0, wide * 0.5)]
    out: list[float] = []

    def shade(x, y, z):
        inside = max(1 - math.dist((x, y, z), b[:3]) / b[3] for b in balls)
        return mix(1.15, 0.45, max(0.0, min(1.0, inside * 1.6))) * mix(0.62, 1.15, max(0.0, min(1.0, (y - low) / (height - low))))

    for b in balls:
        for _ in range(int(70 * (b[3] / wide) ** 2 * 3)):
            up, ang = rng.uniform(-0.75, 1), rng.uniform(0, math.tau)
            flat = math.sqrt(1 - up * up)
            r = b[3] * rng.uniform(0.72, 0.98)
            p = (b[0] + math.cos(ang) * flat * r, b[1] + up * r * 0.9, b[2] + math.sin(ang) * flat * r)
            if p[1] > height or p[1] < low:
                continue
            bough(out, p, rng.uniform(0, math.tau), rng.uniform(0.5, 0.85), rng.uniform(0.3, 0.45), rng.uniform(-0.2, 0.7), 0.2, rng.uniform(-1.5, 1.5), shade, (0.25, 0.08, 0.78, 0.6))
    return [(trunk(height * 0.7, 0.24, 0.1, lambda t: math.sin(t * 3) * 0.12), GAME / "textures" / "birch_bark_albedo.png", (0.5, 0.47, 0.42)),
            (out, GAME / "models/nature/tree_small_02/textures/broadleaf_bough_albedo.png", (0.95, 1.1, 0.72))]


def pine(seed: int, height: float):
    rng = random.Random(seed)
    out: list[float] = []

    def shade(x, y, z):
        return mix(0.5, 1.15, min(1.0, math.hypot(x, z) / 1.9)) * mix(0.75, 1.1, y / height)

    for w in range(13):
        t = w / 12
        for i in range(6):
            bough(out, (0, mix(height * 0.5, height - 0.5, t) + rng.uniform(-0.2, 0.2), 0), i * math.tau / 6 + w + rng.uniform(-0.3, 0.3), mix(2.1, 0.9, t) * rng.uniform(0.75, 1.15),
                  mix(1.0, 0.55, t), mix(0.35, 1.0, t), 0.3, rng.uniform(-0.6, 0.6), shade)
    return [(trunk(height * 0.93, 0.2, 0.06, lambda t: math.sin(t * 4) * 0.1), GAME / "textures" / "pine_bark_albedo.png", (1.25, 0.9, 0.65)), (out, GAME / "textures" / "pine_cluster_albedo.png", (1.3, 1.35, 1.25))]


def dwarf(seed: int):
    """A dwarf pine 4 m wide and 2 m high."""
    rng = random.Random(seed)
    out: list[float] = []

    def shade(x, y, z):
        return mix(0.45, 1.2, min(1.0, y / 1.6))

    for i in range(64):
        up = rng.random()
        ang = rng.uniform(0, math.tau)
        r = rng.uniform(0, 1.35) * (1 - up * 0.6)
        bough(out, (math.cos(ang) * r, 0.02 + up * 0.35, math.sin(ang) * r), ang + rng.uniform(-0.5, 0.5), mix(1.05, 0.6, up), mix(0.6, 0.5, up), mix(0.45, 1.3, up), 0.0, rng.uniform(-0.5, 0.5), shade)
    return [(out, GAME / "textures" / "pine_cluster_albedo.png", (1.35, 1.45, 1.2))]


def grass(seed: int):
    rng = random.Random(seed)
    out: list[float] = []
    for i in range(7):
        x, z, turn, half = rng.uniform(-0.25, 0.25), rng.uniform(-0.2, 0.2), rng.uniform(-0.7, 0.7), rng.uniform(0.24, 0.4)
        high = rng.uniform(0.55, 0.95)
        q = [(x + sx * half * math.cos(turn), y, z + sx * half * math.sin(turn), 0.5 + sx * 0.5, 1 - y / high) for sx, y in ((-1, 0), (1, 0), (1, high), (-1, high))]
        for p in (q[0], q[1], q[2], q[0], q[2], q[3]):
            out.extend((*p, mix(0.55, 1.35, p[1] / high)))
    return [(out, GAME / "textures" / "grass_clump_albedo.png", (1.5, 1.35, 1.0))]


def trees() -> None:
    """Four by two cells of 256 x 512; Plants in Forest.kt knows what is where."""
    painter = Painter()
    atlas = bytearray(4 * CELL * 4 * CELL * 4)

    def place(x: int, y: int, h: int, parts, size, turn=0.0) -> None:
        raw = painter.draw(parts, CELL, h, size, turn)
        # What is transparent gets the middle colour, otherwise the edges would be dark from afar
        total = [max(1, sum(raw[k::4])) for k in range(4)]
        middle = [min(255, total[k] * 255 // total[3]) for k in range(3)]
        for r in range(h):
            for i in range(CELL):
                at = (r * CELL + i) * 4
                a = raw[at + 3]
                to = ((y + r) * 4 * CELL + x + i) * 4
                atlas[to:to + 4] = bytes((*(min(255, raw[at + k] * 255 // a) for k in range(3)), a)) if a > 8 else bytes((*middle, 0))

    tall = 2 * CELL
    place(0, 0, tall, spruce(11, 9.8, 22, 0.9, 2.3), (5, 10))
    place(CELL, 0, tall, spruce(23, 9.8, 24, 0.5, 1.75), (5, 10), 0.7)
    place(2 * CELL, 0, tall, leafy(5, 9.7, 2.3, 2.2), (5, 10))
    place(3 * CELL, 0, tall, leafy(8, 9.7, 2.0, 3.2), (5, 10), 1.0)
    place(0, tall, tall, pine(4, 9.6), (5, 10))
    place(CELL, tall, tall, spruce(37, 9.8, 17, 2.2, 2.0), (5, 10), 2.0)
    place(2 * CELL, tall, CELL, dwarf(3), (4, 2))
    place(2 * CELL, tall + CELL, CELL, dwarf(9), (4, 2), 1.3)
    place(3 * CELL, tall, CELL, grass(2), (1, 1))
    place(3 * CELL, tall + CELL, CELL, grass(6), (1, 1))
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{4 * CELL}x{4 * CELL}", "-i", "-", "-c:v", "libwebp", "-quality", "88", str(OUT / "trees.webp")],
                   input=bytes(atlas), check=True)


# --- the person ---

def times(a, b):
    """Product of matrices of 3 rows and 4 columns."""
    return [[sum(a[r][k] * b[k][col] for k in range(3)) + (a[r][3] if col == 3 else 0) for col in range(4)] for r in range(3)]


def posed(t, q, s):
    x, y, z, w = q
    m = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)], [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)], [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [[m[r][k] * s[k] for k in range(3)] + [t[r]] for r in range(3)]


def hiker() -> None:
    blob = (GAME / "models" / "characters" / "visitor_hiker_m.glb").read_bytes()
    size = struct.unpack("<I", blob[12:16])[0]
    j = json.loads(blob[20:20 + size])
    data = blob[28 + size:]

    def read(i: int) -> list[tuple]:
        a = j["accessors"][i]
        view = j["bufferViews"][a["bufferView"]]
        kind, width = {5121: ("B", 1), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}[a["componentType"]]
        n = {"SCALAR": 1, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        step = view.get("byteStride", n * width)
        at = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        scale = {"B": 255, "H": 65535}.get(kind, 1) if a.get("normalized") or kind == "H" and a["type"] == "VEC4" else 1
        return [tuple(v / scale for v in struct.unpack_from(f"<{n}{kind}", data, at + k * step)) if scale > 1 else struct.unpack_from(f"<{n}{kind}", data, at + k * step) for k in range(a["count"])]

    nodes = j["nodes"]
    parent = {kid: i for i, node in enumerate(nodes) for kid in node.get("children", [])}
    clip = next(a for a in j["animations"] if a["name"] == "Walk")
    moves = {}
    for ch in clip["channels"]:
        s = clip["samplers"][ch["sampler"]]
        moves[ch["target"]["node"], ch["target"]["path"]] = ([t[0] for t in read(s["input"])], read(s["output"]))
    length = max(t[-1] for t, _ in moves.values())

    def value(node: int, path: str, default, time: float):
        if (node, path) not in moves:
            return nodes[node].get(path, default)
        when, what = moves[node, path]
        i = max(0, min(len(when) - 2, sum(t <= time for t in when) - 1))
        f = max(0.0, min(1.0, (time - when[i]) / (when[i + 1] - when[i])))
        a, b = what[i], what[i + 1]
        if path == "rotation" and sum(x * y for x, y in zip(a, b)) < 0:
            b = tuple(-x for x in b)
        v = [mix(x, y, f) for x, y in zip(a, b)]
        return [x / math.hypot(*v) for x in v] if path == "rotation" else v

    skin = j["skins"][0]
    inverse = [[[m[k * 4 + r] for k in range(4)] for r in range(3)] for m in read(skin["inverseBindMatrices"])]
    phases = []
    for frame in range(FRAMES):
        time = frame / FRAMES * length
        known = {}

        def world(i: int):
            if i not in known:
                here = posed(value(i, "translation", (0, 0, 0), time), value(i, "rotation", (0, 0, 0, 1), time), value(i, "scale", (1, 1, 1), time))
                known[i] = times(world(parent[i]), here) if i in parent else here
            return known[i]

        phases.append([times(world(n), inverse[k]) for k, n in enumerate(skin["joints"])])
    points, faces = [], []
    for p in j["meshes"][0]["primitives"]:
        at = p["attributes"]
        first = len(points)
        material = CLOTHES[j["materials"][p["material"]]["name"]]
        for pos, normal, color, joints, weights in zip(*(read(at[k]) for k in ("POSITION", "NORMAL", "COLOR_0", "JOINTS_0", "WEIGHTS_0"))):
            points.append((pos, normal, [x ** (1 / 2.2) * m for x, m in zip(color, material)], joints, weights))
        faces += [first + i[0] for i in read(p["indices"])]

    def put(point, bones):
        pos, _, _, joints, weights = point
        return [sum(w * (sum(bones[b][r][k] * pos[k] for k in range(3)) + bones[b][r][3]) for b, w in zip(joints, weights) if w) for r in range(3)]

    stand = [put(p, phases[0]) for p in points[::7]]
    low, high = min(p[1] for p in stand), max(p[1] for p in stand)
    scale = 1.78 / (high - low)
    print(f"[WALK] the person: {len(points)} points, {len(faces) // 3} triangles, {len(skin['joints'])} bones, {high - low:.2f} high, width {max(p[0] for p in stand) - min(p[0] for p in stand):.2f}")
    span = max(abs(x) for p in points for x in p[0])
    out = bytearray(struct.pack(">4i2f", len(points), len(faces), len(skin["joints"]), FRAMES, span, length))
    for bones in phases:
        for b in bones:
            for r in range(3):
                out += struct.pack(">4f", *(v * scale for v in b[r][:3]), (b[r][3] - (low if r == 1 else 0)) * scale)
    for pos, normal, color, joints, weights in points:
        w = [round(x * 255) for x in weights]
        w[w.index(max(w))] += 255 - sum(w)
        out += struct.pack(">3h", *(round(x / span * 32767) for x in pos)) + struct.pack(">3b", *(round(x * 127) for x in normal)) + bytes(round(x * 255) for x in color[:3]) + bytes(joints) + bytes(w)
    out += struct.pack(f">{len(faces)}H", *faces)
    (OUT / "hiker.dat").write_bytes(out)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name in GROUNDS:
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(GAME / "textures" / f"{name}_albedo.png"), "-vf", "scale=512:512:flags=area", "-q:v", "5", str(OUT / f"{name}.jpg")], check=True)
    trees()
    hiker()
    print(f"[WALK] {sum(f.stat().st_size for f in OUT.iterdir()) // 1024} KB")


if __name__ == "__main__":
    main()
