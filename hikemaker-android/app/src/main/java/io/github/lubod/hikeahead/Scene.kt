package io.github.lubod.hikeahead

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.GLES30.*
import java.nio.ByteBuffer
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/** What the camera of the 3D walk sees. Eastings and northings are those of the maps, angles are in radians. */
class Look {
    var e = 0.0
    var n = 0.0
    var h = 0.0
    var azimuth = 0.0
    var pitch = 0.0
    /** The smaller side of the picture takes this angle. */
    var angle = Math.toRadians(52.0)
    /** How far the middle of the view is above the middle of the picture, in halves of its height; the panel covers the lower part. */
    var shift = 0.0
    /** The walking person, and how far they are in their step, 0 to 1. */
    var personE = 0.0
    var personN = 0.0
    var personH = 0.0
    var personAzimuth = 0.0
    var step = 0.0
    var person = false

    fun set(o: Look) {
        e = o.e; n = o.n; h = o.h; azimuth = o.azimuth; pitch = o.pitch; angle = o.angle; shift = o.shift
        personE = o.personE; personN = o.personN; personH = o.personH; personAzimuth = o.personAzimuth; step = o.step; person = o.person
    }

    private val right = DoubleArray(3)
    private val up = DoubleArray(3)
    private val ahead = DoubleArray(3)
    private var fx = 1.0
    private var fy = 1.0

    /** Prepares project() and matrix() for a picture of this size. */
    fun aim(width: Int, height: Int) {
        val ca = cos(azimuth)
        val sa = sin(azimuth)
        val cp = cos(pitch)
        val sp = sin(pitch)
        // x to the east, y up, z to the south
        ahead[0] = sa * cp; ahead[1] = sp; ahead[2] = -ca * cp
        right[0] = ca; right[1] = 0.0; right[2] = sa
        up[0] = -sa * sp; up[1] = cp; up[2] = ca * sp
        val f = 1 / tan(angle / 2)
        fx = if (width < height) f else f * height / width
        fy = if (width < height) f * width / height else f
    }

    /** x, y from -1 to 1 and the distance ahead; the place is given relatively to the camera. */
    fun project(x: Double, y: Double, z: Double, out: DoubleArray) {
        val d = x * ahead[0] + y * ahead[1] + z * ahead[2]
        out[2] = d
        if (d <= 0) return
        out[0] = fx * (x * right[0] + y * right[1] + z * right[2]) / d
        out[1] = fy * (x * up[0] + y * up[1] + z * up[2]) / d + shift
    }

    fun matrix(near: Double, far: Double, m: FloatArray) {
        for (i in 0..2) {
            m[i * 4] = (fx * right[i]).toFloat()
            m[i * 4 + 1] = (fy * up[i] + shift * ahead[i]).toFloat()
            m[i * 4 + 2] = ((far + near) / (far - near) * ahead[i]).toFloat()
            m[i * 4 + 3] = ahead[i].toFloat()
        }
        m[12] = 0f
        m[13] = 0f
        m[14] = (-2 * far * near / (far - near)).toFloat()
        m[15] = 0f
    }

    /** Directions to the corners of the picture, for the sky. */
    fun rays(shader: Shader) {
        val s = shift / fy
        shader.set("ahead", (ahead[0] - s * up[0]).toFloat(), (ahead[1] - s * up[1]).toFloat(), (ahead[2] - s * up[2]).toFloat())
        shader.set("right", (right[0] / fx).toFloat(), (right[1] / fx).toFloat(), (right[2] / fx).toFloat())
        shader.set("up", (up[0] / fy).toFloat(), (up[1] / fy).toFloat(), (up[2] / fy).toFloat())
    }

    /** Whether a box of the land may be in the picture. */
    fun sees(e0: Double, n0: Double, e1: Double, n1: Double, low: Double, high: Double): Boolean {
        // Against the left, right, lower and upper edge of the picture and against what is behind
        for (side in 0..4) { // the lower edge is side 2, the upper one side 3
            val s = if (side == 1 || side == 3) -1 else 1
            val a = if (side < 2) right else up
            val k = (if (side < 2) fx else fy) * s
            val d = if (side < 2) 1.0 else 1 + s * shift
            val px = d * ahead[0] + if (side == 4) 0.0 else k * a[0]
            val py = d * ahead[1] + if (side == 4) 0.0 else k * a[1]
            val pz = d * ahead[2] + if (side == 4) 0.0 else k * a[2]
            // The corner farthest in the direction of the plane; the curve of the Earth only lowers the land, so a little is added
            val x = (if (px > 0) e1 else e0) - e
            val y = (if (py > 0) high else low - 300) - h
            val z = -((if (pz > 0) n0 else n1) - n)
            if (x * px + y * py + z * pz < 0) return false
        }
        return true
    }
}

/** Draws the land, the plants, the person and the sky. Everything here belongs to the thread that draws. */
class Scene(private val maps: Maps, private val files: Files, threads: Int = 3) {
    private val workers = Workers(threads)
    private val fine = maps.land.areas.first { it.name == "slovensky_raj" }
    val ground = Ground(maps.relief, workers) { e, n -> if (fine.fine.covers(e, n)) 0 else 1 }
    private val carpet = Carpet(maps, workers)
    private val plants = Plants(maps, workers)
    private val things = Things(maps)
    @Volatile private var goal: Line.Spot? = null
    private lateinit var land: Shader
    private lateinit var leaves: Shader
    private lateinit var body: Shader
    private lateinit var sky: Shader
    private var grounds = 0
    private var trees = 0
    private var nothing = 0
    private lateinit var person: Person
    private var width = 1
    private var height = 1
    private var frame = 0L
    private val matrix = FloatArray(16)
    private val eye = DoubleArray(3)
    /** The look of the last picture, ready for project(). */
    val look = Look()

    /** Less than 1 leaves out a part of the trees, for slower phones. */
    var density = 1f

    /** Whether everything around is drawn in full detail. */
    val complete get() = ground.complete && carpet.complete && plants.trees.complete && plants.bushes.complete && plants.grass.complete

    /** The route to paint on the land, or a recorded hike; only a route has a flag at its end. */
    fun show(line: Line?) {
        carpet.show(line)
        goal = (line as? Route)?.let { it.spot(it.length) }
    }

    fun start() {
        ground.start()
        carpet.start()
        for (l in listOf(plants.trees, plants.bushes, plants.grass)) l.start()
        land = Shader(LAND_VERTEX, LIGHT + LAND_FRAGMENT)
        leaves = Shader(LEAVES_VERTEX, LIGHT + LEAVES_FRAGMENT)
        body = Shader(BODY_VERTEX, LIGHT + BODY_FRAGMENT)
        sky = Shader(SKY_VERTEX, LIGHT + SKY_FRAGMENT)
        things.start(LIGHT)
        val names = listOf("meadow", "forest", "cobble", "rock", "dirt")
        grounds = Gl.texture(GL_TEXTURE_2D_ARRAY)
        glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_SRGB8_ALPHA8, 512, 512, names.size, 0, GL_RGBA, GL_UNSIGNED_BYTE, null)
        for ((i, name) in names.withIndex()) picture("walk/$name.jpg").let { glTexSubImage3D(GL_TEXTURE_2D_ARRAY, 0, 0, 0, i, 512, 512, 1, GL_RGBA, GL_UNSIGNED_BYTE, Gl.pixels(it)) }
        glGenerateMipmap(GL_TEXTURE_2D_ARRAY)
        trees = Gl.texture(wrap = GL_CLAMP_TO_EDGE)
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAX_LEVEL, 5)
        val atlas = picture("walk/trees.webp", false)
        glTexImage2D(GL_TEXTURE_2D, 0, GL_SRGB8_ALPHA8, atlas.width, atlas.height, 0, GL_RGBA, GL_UNSIGNED_BYTE, Gl.pixels(atlas))
        glGenerateMipmap(GL_TEXTURE_2D)
        person = Person(ByteBuffer.wrap(files.read("walk/hiker.dat")))
        glBindVertexArray(0)
        nothing = Gl.array()
        glBindVertexArray(0)
    }

    private fun picture(name: String, premultiplied: Boolean = true): Bitmap {
        val data = files.read(name)
        return BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inPremultiplied = premultiplied })
    }

    fun resize(w: Int, h: Int) {
        width = max(1, w)
        height = max(1, h)
    }

    fun frame(now: Look, seconds: Double, uploads: Int = 6) {
        frame++
        look.set(now)
        look.aim(width, height)
        eye[0] = look.e; eye[1] = look.n; eye[2] = look.h
        glViewport(0, 0, width, height)
        glClear(GL_DEPTH_BUFFER_BIT or GL_COLOR_BUFFER_BIT)
        glEnable(GL_DEPTH_TEST)
        glDepthFunc(GL_LESS) // the land is drawn from the nearest squares, far away many depths are the same
        glDisable(GL_BLEND)
        glDisable(GL_CULL_FACE)
        val squares = ground.choose(eye, look::sees, uploads)
        carpet.far = look.person && hypot(look.e - look.personE, look.n - look.personN) > 40
        carpet.move(if (look.person) (look.e + look.personE) / 2 else look.e, if (look.person) (look.n + look.personN) / 2 else look.n)
        val under = ground.height(look.e, look.n).let { if (it.isNaN()) look.h - 2 else it }
        val near = ((look.h - under) * 0.25).coerceIn(0.25, 20.0)
        look.matrix(near, 160_000.0, matrix)

        land.use()
        light(land, seconds)
        land.set("grounds", 1)
        for (i in 0..2) {
            val s = carpet.sheets[i]
            land.set("sheet$i", 2 + i)
            glActiveTexture(GL_TEXTURE2 + i)
            glBindTexture(GL_TEXTURE_2D, s.texture)
            // Middle and size of the picture relatively to the camera
            land.set("put$i", if (s.e.isNaN()) 1e9f else (s.e - look.e).toFloat(), (look.n - s.n).let { if (it.isNaN()) 0f else it.toFloat() }, s.size.toFloat())
        }
        glActiveTexture(GL_TEXTURE1)
        glBindTexture(GL_TEXTURE_2D_ARRAY, grounds)
        land.set("trees", plants.trees.reach.toFloat())
        for (s in squares) {
            land.set("place", (s.west - look.e).toFloat(), (look.n - s.north).toFloat(), s.step.toFloat(), look.h.toFloat())
            land.set("tile", Math.floorMod(s.west.toLong(), 1024L).toFloat() + (s.west - Math.floor(s.west)).toFloat(), Math.floorMod((-s.north).toLong(), 1024L).toFloat(), if (s.west < Plants.LITTLE) 1f else 0f)
            ground.draw(s)
        }

        if (look.person) {
            body.use()
            light(body, seconds)
            person.draw(body, look)
        }
        things.draw(look, goal, ground::height) { light(it, seconds) }
        plants(seconds)

        glDepthFunc(GL_LEQUAL) // the sky is where nothing else is
        sky.use()
        light(sky, seconds)
        look.rays(sky)
        glBindVertexArray(nothing)
        glDrawArrays(GL_TRIANGLES, 0, 3)
        glBindVertexArray(0)
    }

    private fun light(s: Shader, seconds: Double) {
        s.matrix("view", matrix)
        s.set("sun", SUN[0], SUN[1], SUN[2])
        s.set("seconds", (seconds % 1000).toFloat())
        s.set("level", look.h.toFloat())
    }

    private fun plants(seconds: Double) {
        leaves.use()
        light(leaves, seconds)
        glActiveTexture(GL_TEXTURE0)
        glBindTexture(GL_TEXTURE_2D, trees)
        leaves.set("image", 0)
        leaves.set("cells", CELLS)
        leaves.set("person", (look.personE - look.e).toFloat(), (look.personH + 1 - look.h).toFloat(), (look.n - look.personN).toFloat(), if (look.person) 1f else 0f)
        glEnable(GL_SAMPLE_ALPHA_TO_COVERAGE)
        for ((layer, step) in listOf(plants.grass to 0f, plants.bushes to 0f, plants.trees to 1f)) {
            val tiles = layer.choose(look.e, look.n, frame, if (layer === plants.trees) 4 else 3)
            leaves.set("reach", layer.reach.toFloat())
            for (t in tiles) {
                val x = t.west - look.e
                val z = look.n - t.north
                val away = layer.away(t.west, t.north, look.e, look.n)
                if (!look.sees(t.west - 10, t.north - layer.size - 10, t.west + layer.size + 10, t.north + 10, 0.0, 9000.0)) continue
                // From afar fewer and larger trees
                val part = (if (step == 0f || away < 300) 1f else if (away < 600) 0.5f else 0.28f) * density
                leaves.set("place", x.toFloat(), z.toFloat(), sqrt(1 / part).let { 1 + (it - 1) * 0.6f }, look.h.toFloat())
                glBindVertexArray(t.array)
                glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, (t.count * part).toInt())
            }
        }
        glDisable(GL_SAMPLE_ALPHA_TO_COVERAGE)
    }

    /** Whether nothing of the land stands between the camera and a place; the last metres do not count. */
    fun visible(e: Double, n: Double, h: Double): Boolean {
        val de = e - look.e
        val dn = n - look.n
        val far = sqrt(de * de + dn * dn)
        val dh = h - far * far * CURVE - look.h
        val last = max(60.0, far * 0.02)
        var d = 20.0
        while (d < far - last) {
            val g = ground.height(look.e + de * d / far, look.n + dn * d / far)
            if (!g.isNaN() && g - d * d * CURVE > look.h + dh * d / far + 3) return false
            d += max(12.0, d * 0.03)
        }
        return true
    }

    fun close() = workers.close()

    companion object {
        /** How much the land sinks with the square of the distance: the Earth is round, the air bends the light back a little. */
        const val CURVE = 6.8e-8
        /** The sun of the early afternoon: in the south-west, high. */
        private val SUN = run {
            val a = Math.toRadians(218.0)
            val u = Math.toRadians(43.0)
            floatArrayOf((sin(a) * cos(u)).toFloat(), sin(u).toFloat(), (-cos(a) * cos(u)).toFloat())
        }
        /** Left, top, width and height of every picture in trees.webp. */
        private val CELLS = floatArrayOf(
            0f, 0f, .25f, .5f, .25f, 0f, .25f, .5f, .5f, 0f, .25f, .5f, .75f, 0f, .25f, .5f, 0f, .5f, .25f, .5f, .25f, .5f, .25f, .5f,
            .5f, .5f, .25f, .25f, .5f, .75f, .25f, .25f, .75f, .5f, .25f, .25f, .75f, .75f, .25f, .25f,
        )

        // Light, air and noise, the same for everything
        private const val LIGHT = """
uniform vec3 sun; uniform float seconds; uniform float level;
const vec3 SUNSHINE = vec3(1.30, 1.16, 0.94);
float hash(vec2 p) { p = fract(p * vec2(0.1031, 0.1030)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x); }
float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
vec3 air(vec3 d) {
  float up = max(d.y, 0.0);
  vec3 c = mix(vec3(0.62, 0.75, 0.88), vec3(0.13, 0.33, 0.66), 1.0 - exp(-up * 3.6));
  float s = max(dot(d, sun), 0.0);
  return c + vec3(1.0, 0.82, 0.55) * (0.16 * pow(s, 8.0) + 0.10 * pow(s, 60.0));
}
vec3 sky(vec3 n) { return mix(vec3(0.20, 0.19, 0.15), vec3(0.34, 0.45, 0.60), 0.5 + 0.5 * n.y); }
// Haze lies in the valleys, the summits stand out of it
vec3 through(vec3 c, vec3 at) {
  float d = length(at);
  float high = max(level + at.y * 0.5 - 700.0, 0.0);
  float f = 1.0 - exp(-d * 0.000042 * exp(-high / 1900.0) * (1.0 + d * 0.00001));
  return mix(c, air(vec3(at.x, abs(at.y) * 0.25, at.z) / d) * vec3(0.97, 0.99, 1.0), f);
}
vec4 shown(vec3 c) { c *= 1.05; c = c * (1.0 + c * 0.12) / (1.0 + c * 0.62) * 1.32; return vec4(pow(clamp(c, 0.0, 1.0), vec3(1.0 / 2.2)), 1.0); }
"""
        private const val LAND_VERTEX = """
layout(location = 0) in float h; layout(location = 1) in vec4 shape; layout(location = 2) in vec4 cover;
uniform mat4 view; uniform vec4 place; uniform vec3 tile;
out vec3 at; out vec2 ground; out vec3 normal; out vec4 kinds; out vec2 more; out float above;
void main() {
  vec2 g = vec2(float(clamp(gl_VertexID % 67 - 1, 0, 64)), float(clamp(gl_VertexID / 67 - 1, 0, 64))) * place.z;
  at = vec3(place.x + g.x, h - place.w, place.y + g.y);
  at.y -= dot(at.xz, at.xz) * 6.8e-8;
  ground = tile.xy + g; above = h;
  normal = vec3(shape.x, sqrt(max(0.0, 1.0 - dot(shape.xy, shape.xy))), shape.y);
  kinds = cover; more = shape.zw;
  gl_Position = view * vec4(at, 1.0);
}"""
        private const val LAND_FRAGMENT = """
in vec3 at; in vec2 ground; in vec3 normal; in vec4 kinds; in vec2 more; in float above;
uniform sampler2DArray grounds; uniform sampler2D sheet0; uniform sampler2D sheet1; uniform sampler2D sheet2;
uniform vec3 put0; uniform vec3 put1; uniform vec3 put2; uniform float trees; uniform vec3 tile;
out vec4 color;
vec3 stuff(float layer, float size, float away) {
  vec3 a = texture(grounds, vec3(ground / size, layer)).rgb;
  vec3 b = texture(grounds, vec3(ground.yx / (size * 7.3) + 0.37, layer)).rgb;
  return mix(a, b, 0.35 + 0.65 * smoothstep(25.0, 160.0, away));
}
vec4 over(sampler2D s, vec3 put, out float whole) {
  vec2 u = (at.xz - put.xy) / put.z;
  // No path has straight edges
  if (put.z < 300.0) u += vec2(noise(ground * 1.1), noise(ground.yx * 1.1 + 5.0)) * 0.0011 - 0.00055;
  whole = 1.0 - smoothstep(0.42, 0.49, max(abs(u.x), abs(u.y)));
  return texture(s, u + 0.5);
}
void main() {
  float away = length(at);
  vec3 n = normalize(normal);
  float forest = kinds.x, scree = kinds.y, rock = kinds.z, field = kinds.w, dwarf = more.x, town = more.y;
  float grass = max(0.0, 1.0 - forest - scree - rock - field - dwarf - town);
  float wide = noise(ground / 37.0) * 0.6 + noise(ground / 9.0) * 0.4;
  // Steep slopes show the rock, more so in the high mountains
  float steep = smoothstep(0.80, 0.66, n.y + (wide - 0.5) * 0.12) * mix(0.25, 1.0, smoothstep(900.0, 1500.0, above));
  float stone = clamp(rock + steep * (1.0 - rock), 0.0, 1.0);
  float soil = 1.0 - stone;
  vec3 meadow = stuff(0.0, 5.0, away);
  float alpine = smoothstep(1450.0, 1900.0, above);
  float m = dot(meadow, vec3(0.3, 0.6, 0.1));
  vec3 green = mix(meadow * vec3(1.75, 1.20, 1.15), vec3(m) * vec3(2.25, 1.85, 0.95), 0.25 + 0.55 * alpine + 0.25 * (wide - 0.5));
  // Every field has its own colour
  float plot = hash(floor((ground + 40.0 * vec2(noise(ground / 300.0), noise(ground / 260.0 + 7.0))) / vec2(170.0, 110.0)));
  vec3 farm = mix(meadow * vec3(2.0, 1.45, 1.1), vec3(m) * vec3(3.9, 3.1, 1.45), smoothstep(0.35, 0.75, plot));
  vec3 floor_ = stuff(1.0, 4.0, away) * vec3(1.5, 1.0, 0.95);
  // From afar the forest is its crowns
  float leafy = max(tile.z, smoothstep(1000.0, 600.0, above) * 0.5);
  float crowns = noise(ground / 6.0) * 0.55 + noise(ground / 2.6) * 0.45;
  vec3 canopy = mix(vec3(0.028, 0.060, 0.022), vec3(0.085, 0.150, 0.030), leafy) * (0.45 + 1.1 * mix(crowns, 0.5, smoothstep(900.0, 5000.0, away))) * (0.8 + 0.4 * wide);
  float cover = smoothstep(trees * 0.62, trees * 0.95, away);
  vec3 c = grass * green + field * farm + forest * mix(floor_, canopy, cover) + town * mix(green, vec3(0.30, 0.27, 0.25), 0.45)
    + dwarf * mix(green * 0.8, vec3(0.045, 0.085, 0.022) * (0.5 + crowns), 0.35 + 0.65 * smoothstep(150.0, 320.0, away));
  c = c * soil + scree * soil * stuff(2.0, 3.0, away) * vec3(1.30, 1.24, 1.12);
  vec3 cliff = texture(grounds, vec3(vec2(ground.x + ground.y, above * 1.4) / 9.0, 3.0)).rgb;
  vec3 slab = stuff(3.0, 8.0, away);
  c += stone * mix(slab, cliff, smoothstep(0.85, 0.6, n.y)) * mix(vec3(0.88, 0.85, 0.78), vec3(0.62, 0.66, 0.60), wide);
  float w0, w1, w2;
  vec4 a = over(sheet2, put2, w2) * 1.0; a *= w2;
  vec4 b = over(sheet1, put1, w1); a = mix(a, b, w1);
  vec4 d = over(sheet0, put0, w0); a = mix(a, d, w0);
  float water = a.a * (1.0 - smoothstep(0.02, 0.12, a.r / max(a.a, 0.01)));
  vec3 paint = pow(a.rgb / max(a.a, 0.01), vec3(2.2)) * (0.72 + 1.6 * dot(texture(grounds, vec3(ground / 2.5, 4.0)).rgb, vec3(0.5)) * (1.0 - smoothstep(20.0, 120.0, away)) + 0.28 * smoothstep(20.0, 120.0, away));
  c = mix(c, paint, a.a * (1.0 - water));
  // Small unevenness of the ground near the camera
  float k = (1.0 - smoothstep(30.0, 400.0, away)) * (0.35 + 0.9 * stone) * (1.0 - a.a * 0.7);
  float q = noise(ground * 1.7) * 0.6 + noise(ground * 5.1) * 0.4;
  n = normalize(n + k * 0.55 * vec3(noise(ground * 1.7 + vec2(0.35, 0.0)) - noise(ground * 1.7), 0.0, noise(ground * 1.7 + vec2(0.0, 0.35)) - noise(ground * 1.7)));
  c *= 1.0 + k * (q - 0.5) * 0.7;
  float lit = max(dot(n, sun), 0.0);
  // Under the trees there is less light
  float shade = 1.0 - 0.45 * forest * (1.0 - cover) * (1.0 - 0.6 * a.a);
  vec3 light = SUNSHINE * lit * 1.15 * shade + sky(n) * mix(0.75, 1.0, n.y) * mix(1.0, shade, 0.5);
  c *= light;
  if (water > 0.01) {
    vec3 to = at / away;
    vec2 r = ground * 0.9 + seconds * vec2(0.35, 0.22);
    vec3 up = normalize(vec3(noise(r) - 0.5, 9.0 + away * 0.05, noise(r.yx + 9.0) - 0.5));
    vec3 back = reflect(to, up); back.y = abs(back.y);
    float bright = 0.04 + 0.96 * pow(1.0 - max(dot(-to, up), 0.0), 5.0);
    vec3 wet = mix(vec3(0.010, 0.050, 0.060), air(back) * 0.9, clamp(bright * 1.6 + 0.10, 0.0, 1.0)) + SUNSHINE * pow(max(dot(back, sun), 0.0), 300.0) * 2.0;
    c = mix(c, wet, water);
  }
  color = shown(through(c, at));
}"""
        private const val LEAVES_VERTEX = """
layout(location = 0) in vec4 stand; layout(location = 1) in vec2 what;
uniform mat4 view; uniform vec4 place; uniform vec4 cells[10]; uniform float reach; uniform vec4 person; uniform float seconds;
out vec2 uv; out vec3 normal; out vec3 at; out float bright; flat out vec3 tone;
void main() {
  vec3 foot = vec3(place.x + stand.x, stand.y - place.w, place.y + stand.z);
  float away = length(foot.xz);
  foot.y -= away * away * 6.8e-8;
  int cell = int(what.x + 0.5);
  float tall = stand.w * place.z * (1.0 - smoothstep(reach * 0.80, reach, away + 0.12 * reach * (what.y - 0.5)));
  // Trees between the camera and the person give way
  if (person.w > 0.5) {
    float t = clamp(dot(foot.xz, person.xz) / max(dot(person.xz, person.xz), 0.01), 0.0, 1.0);
    float side = length(foot.xz - person.xz * t);
    float line = person.y * t;
    if (foot.y + tall > line - 2.0 && t < 0.985) tall *= smoothstep(2.0 + 2.5 * (1.0 - t), 6.0 + 5.0 * (1.0 - t), side);
  }
  float wide = cell < 6 ? 0.5 : cell < 8 ? 2.0 : 1.3;
  if (away < 3.0 && cell < 6) tall = 0.0;
  vec2 corner = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
  vec2 to = -foot.xz / max(away, 0.1);
  vec3 right = vec3(to.y, 0.0, -to.x);
  // Seen from above the pictures lean back
  float down = clamp((-foot.y - tall * 0.5) / max(away, 1.0), 0.0, 2.5);
  vec3 up = normalize(vec3(-to.x * down * 0.55, 1.0, -to.y * down * 0.55));
  float sway = sin(seconds * 1.3 + foot.x * 0.13 + what.y * 6.0) * (cell < 8 ? 0.006 : 0.07) * corner.y * tall;
  at = foot + right * ((corner.x - 0.5) * wide * tall + sway) + up * corner.y * tall;
  vec4 c = cells[cell];
  float x = what.y > 0.5 ? corner.x : 1.0 - corner.x;
  uv = c.xy + vec2(0.006) * c.zw * 4.0 + vec2(x, 1.0 - corner.y) * c.zw * 0.976;
  normal = right * (corner.x - 0.5) * 1.7 + vec3(to.x, 0.0, to.y) * 0.55 + vec3(0.0, 0.25 + 0.75 * corner.y, 0.0);
  bright = 0.78 + 0.44 * fract(what.y * 7.31);
  tone = cell >= 8 ? vec3(1.15, 1.40, 1.0) : cell >= 6 ? vec3(1.45, 1.05, 1.0) : cell == 2 || cell == 3 ? vec3(1.10, 0.92, 0.75) : vec3(1.55, 1.02, 1.25);
  gl_Position = view * vec4(at, 1.0);
}"""
        private const val LEAVES_FRAGMENT = """
in vec2 uv; in vec3 normal; in vec3 at; in float bright; flat in vec3 tone;
uniform sampler2D image; out vec4 color;
void main() {
  vec4 c = texture(image, uv);
  vec2 size = vec2(1024.0) * uv;
  float lod = 0.5 * log2(max(dot(dFdx(size), dFdx(size)), dot(dFdy(size), dFdy(size))) + 1e-6);
  // Smaller pictures would lose their thin branches
  float a = c.a * (1.0 + max(0.0, lod) * 0.30);
  a = (a - 0.42) / max(fwidth(a), 0.02) + 0.5;
  if (a < 0.1) discard;
  vec3 n = normalize(normal);
  float lit = max(dot(n, sun) * 0.75 + 0.25, 0.0);
  vec3 through_ = vec3(0.5, 0.6, 0.15) * pow(max(dot(normalize(at), sun), 0.0), 4.0) * 0.5;
  vec3 b = c.rgb * bright * tone;
  b *= SUNSHINE * lit * 1.15 + sky(n) * 0.9 + through_;
  color = vec4(shown(through(b, at)).rgb, clamp(a, 0.0, 1.0));
}"""
        private const val BODY_VERTEX = """
layout(location = 0) in vec3 p; layout(location = 1) in vec3 n; layout(location = 2) in vec3 c; layout(location = 3) in uvec4 joint; layout(location = 4) in vec4 weight;
uniform mat4 view; uniform vec4 bones[186]; uniform vec3 foot; uniform vec2 turn; uniform float span;
out vec3 at; out vec3 normal; out vec3 tint;
void main() {
  vec4 x = vec4(0.0), y = vec4(0.0), z = vec4(0.0);
  for (int i = 0; i < 4; i++) { int b = int(joint[i]) * 3; x += weight[i] * bones[b]; y += weight[i] * bones[b + 1]; z += weight[i] * bones[b + 2]; }
  vec4 q = vec4(p * span, 1.0);
  vec3 a = vec3(dot(x, q), dot(y, q), dot(z, q));
  vec3 m = vec3(dot(x.xyz, n), dot(y.xyz, n), dot(z.xyz, n));
  // The model looks along z
  at = foot + vec3(-a.x * turn.x + a.z * turn.y, a.y, -a.x * turn.y - a.z * turn.x);
  normal = vec3(-m.x * turn.x + m.z * turn.y, m.y, -m.x * turn.y - m.z * turn.x);
  tint = c * c;
  gl_Position = view * vec4(at, 1.0);
}"""
        private const val BODY_FRAGMENT = """
in vec3 at; in vec3 normal; in vec3 tint; out vec4 color;
void main() {
  vec3 n = normalize(normal);
  color = shown(through(tint * (SUNSHINE * max(dot(n, sun), 0.0) * 1.15 + sky(n)), at));
}"""
        private const val SKY_VERTEX = """
uniform vec3 ahead; uniform vec3 right; uniform vec3 up; out vec3 ray;
void main() {
  vec2 p = vec2(float(gl_VertexID & 1) * 4.0 - 1.0, float(gl_VertexID >> 1) * 4.0 - 1.0);
  ray = ahead + right * p.x + up * p.y;
  gl_Position = vec4(p, 1.0, 1.0);
}"""
        private const val SKY_FRAGMENT = """
in vec3 ray; out vec4 color;
void main() {
  vec3 d = normalize(ray);
  vec3 c = air(d);
  c += SUNSHINE * 6.0 * smoothstep(0.99985, 0.99993, dot(d, sun));
  if (d.y > 0.01) {
    vec2 p = d.xz / (d.y + 0.12) * 1.6 + seconds * 0.002;
    float f = noise(p) * 0.5 + noise(p * 2.1 + 3.0) * 0.27 + noise(p * 4.3 + 9.0) * 0.15 + noise(p * 8.9) * 0.08;
    float cloud = smoothstep(0.52, 0.80, f) * smoothstep(0.01, 0.20, d.y);
    c = mix(c, vec3(0.98, 0.98, 0.99) * (0.86 + 0.3 * f), cloud * 0.85);
  }
  color = shown(c);
}"""
    }
}

/** The walking person from walk/hiker.dat, made by tools/build_walk.py. */
class Person(data: ByteBuffer) {
    private val points = data.int
    private val corners = data.int
    private val joints = data.int
    private val frames = data.int
    private val span = data.float
    /** Seconds of two steps. */
    val seconds = data.float
    private val poses = FloatArray(frames * joints * 12) { data.float }
    private val now = FloatArray(joints * 12)
    private val array: Int

    init {
        val all = Gl.bytes(points * BYTES)
        repeat(points) {
            repeat(3) { all.putShort(data.short) }
            repeat(3 + 3 + 4 + 4) { all.put(data.get()) }
        }
        all.rewind()
        val order = Gl.bytes(corners * 2)
        repeat(corners) { order.putShort(data.short) }
        order.rewind()
        array = Gl.array()
        Gl.buffer(GL_ARRAY_BUFFER, all)
        Gl.attribute(0, 3, GL_SHORT, true, BYTES, 0)
        Gl.attribute(1, 3, GL_BYTE, true, BYTES, 6)
        Gl.attribute(2, 3, GL_UNSIGNED_BYTE, true, BYTES, 9)
        glEnableVertexAttribArray(3)
        glVertexAttribIPointer(3, 4, GL_UNSIGNED_BYTE, BYTES, 12)
        Gl.attribute(4, 4, GL_UNSIGNED_BYTE, true, BYTES, 16)
        Gl.buffer(GL_ELEMENT_ARRAY_BUFFER, order)
        glBindVertexArray(0)
    }

    fun draw(shader: Shader, look: Look) {
        val phase = (look.step - Math.floor(look.step)) * frames
        val a = phase.toInt() % frames
        val b = (a + 1) % frames
        val f = (phase - Math.floor(phase)).toFloat()
        val size = joints * 12
        for (i in 0 until size) now[i] = poses[a * size + i] * (1 - f) + poses[b * size + i] * f
        shader.set("bones", now, joints * 3)
        shader.set("span", span)
        shader.set("foot", (look.personE - look.e).toFloat(), (look.personH - look.h).toFloat(), (look.n - look.personN).toFloat())
        shader.set("turn", cos(look.personAzimuth).toFloat(), sin(look.personAzimuth).toFloat())
        glBindVertexArray(array)
        glDrawElements(GL_TRIANGLES, corners, GL_UNSIGNED_SHORT, 0)
        glBindVertexArray(0)
    }

    private companion object {
        const val BYTES = 20
    }
}
