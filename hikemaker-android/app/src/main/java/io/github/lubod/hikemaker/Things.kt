package io.github.lubod.hikemaker

import android.opengl.GLES30.*
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

/** Simple things made of boxes: mountain huts and the flag at the end of the route. */
class Things(maps: Maps) {
    private class Shape(val array: Int, val count: Int)

    private class Builder {
        val all = ArrayList<Float>()

        /** Four corners counterclockwise from outside. */
        fun side(color: Int, a: FloatArray, b: FloatArray, c: FloatArray, d: FloatArray) {
            val u = FloatArray(3) { b[it] - a[it] }
            val v = FloatArray(3) { d[it] - a[it] }
            val n = floatArrayOf(u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
            val l = max(1e-6f, hypot(hypot(n[0], n[1]), n[2]))
            for (p in arrayOf(a, b, c, a, c, d)) {
                p.forEach(all::add)
                n.forEach { all.add(it / l) }
                for (s in intArrayOf(16, 8, 0)) all.add((color shr s and 255) / 255f)
            }
        }

        fun box(color: Int, x0: Float, y0: Float, z0: Float, x1: Float, y1: Float, z1: Float) {
            fun p(x: Float, y: Float, z: Float) = floatArrayOf(x, y, z)
            side(color, p(x0, y0, z1), p(x1, y0, z1), p(x1, y1, z1), p(x0, y1, z1))
            side(color, p(x1, y0, z0), p(x0, y0, z0), p(x0, y1, z0), p(x1, y1, z0))
            side(color, p(x1, y0, z1), p(x1, y0, z0), p(x1, y1, z0), p(x1, y1, z1))
            side(color, p(x0, y0, z0), p(x0, y0, z1), p(x0, y1, z1), p(x0, y1, z0))
            side(color, p(x0, y1, z1), p(x1, y1, z1), p(x1, y1, z0), p(x0, y1, z0))
        }

        fun shape(): Shape {
            val data = Gl.bytes(all.size * 4)
            all.forEach(data::putFloat)
            data.rewind()
            val array = Gl.array()
            Gl.buffer(GL_ARRAY_BUFFER, data)
            for (i in 0..2) Gl.attribute(i, 3, GL_FLOAT, false, 36, i * 12)
            glBindVertexArray(0)
            return Shape(array, all.size / 9)
        }
    }

    private val huts = maps.places.filter { it.kind == Kind.HUT }
    private lateinit var hut: Shape
    private lateinit var flag: Shape
    private lateinit var shader: Shader

    fun start(light: String) {
        shader = Shader(VERTEX, light + FRAGMENT)
        hut = Builder().apply {
            box(0x8A867E, -7f, -4f, -4.5f, 7f, 1.4f, 4.5f) // the stone base goes into the slope
            box(0x7A4E2C, -6.8f, 1.4f, -4.3f, 6.8f, 5.2f, 4.3f)
            for (z in floatArrayOf(-4.36f, 4.32f)) for (x in intArrayOf(-5, -2, 1, 4)) box(0xF2D48A, x - 0.1f, 2.4f, z, x + 1.1f, 3.9f, z + 0.04f)
            box(0x6E6A66, 2.6f, 6f, 0.6f, 3.5f, 10f, 1.5f)
            fun p(x: Float, y: Float, z: Float) = floatArrayOf(x, y, z)
            side(0x9A2F24, p(-7.6f, 4.9f, 5.3f), p(7.6f, 4.9f, 5.3f), p(7.6f, 9.3f, 0f), p(-7.6f, 9.3f, 0f))
            side(0x9A2F24, p(7.6f, 4.9f, -5.3f), p(-7.6f, 4.9f, -5.3f), p(-7.6f, 9.3f, 0f), p(7.6f, 9.3f, 0f))
            for (x in floatArrayOf(6.8f, -6.8f)) {
                val s = if (x > 0) 1f else -1f
                side(0x7A4E2C, p(x, 5.2f, 4.3f * s), p(x, 5.2f, -4.3f * s), p(x, 9f, 0f), p(x, 9f, 0f))
            }
        }.shape()
        flag = Builder().apply {
            box(0xE8E4DA, -0.04f, 0f, -0.04f, 0.04f, 4f, 0.04f)
            fun p(x: Float, y: Float, z: Float) = floatArrayOf(x, y, z)
            side(0xF6B820, p(0.04f, 3.0f, 0f), p(1.5f, 3.5f, 0f), p(1.5f, 3.5f, 0f), p(0.04f, 4.0f, 0f))
            side(0xF6B820, p(1.5f, 3.5f, 0f), p(0.04f, 3.0f, 0f), p(0.04f, 4.0f, 0f), p(0.04f, 4.0f, 0f))
        }.shape()
    }

    fun draw(look: Look, goal: Line.Spot?, ground: (Double, Double) -> Double, light: (Shader) -> Unit) {
        shader.use()
        light(shader)
        fun put(s: Shape, e: Double, n: Double, azimuth: Double, size: Double, far: Double) {
            val h = ground(e, n)
            if (h.isNaN() || !look.sees(e - 20 * size, n - 20 * size, e + 20 * size, n + 20 * size, h - 5, h + 12 * size)) return
            shader.set("foot", (e - look.e).toFloat(), (h - look.h - far * far * Scene.CURVE).toFloat(), (look.n - n).toFloat(), size.toFloat())
            shader.set("turn", cos(azimuth).toFloat(), sin(azimuth).toFloat())
            glBindVertexArray(s.array)
            glDrawArrays(GL_TRIANGLES, 0, s.count)
        }
        for (p in huts) {
            val far = hypot(p.e - look.e, p.n - look.n)
            if (far < 9000) put(hut, p.e, p.n, (p.e * 7 + p.n) % 6.28, 1.0, far)
        }
        if (goal != null) hypot(goal.e - look.e, goal.n - look.n).let { far -> if (far < 20_000) put(flag, goal.e, goal.n, look.azimuth, max(1.0, far / 45), far) }
        glBindVertexArray(0)
    }

    private companion object {
        const val VERTEX = """
layout(location = 0) in vec3 p; layout(location = 1) in vec3 n; layout(location = 2) in vec3 c;
uniform mat4 view; uniform vec4 foot; uniform vec2 turn; out vec3 at; out vec3 normal; out vec3 tint;
void main() {
  at = foot.xyz + foot.w * vec3(p.x * turn.x - p.z * turn.y, p.y, p.x * turn.y + p.z * turn.x);
  normal = vec3(n.x * turn.x - n.z * turn.y, n.y, n.x * turn.y + n.z * turn.x);
  tint = c * c;
  gl_Position = view * vec4(at, 1.0);
}"""
        const val FRAGMENT = """
in vec3 at; in vec3 normal; in vec3 tint; out vec4 color;
void main() {
  vec3 n = normalize(normal);
  color = shown(through(tint * (SUNSHINE * max(dot(n, sun), 0.0) * 1.15 + sky(n)), at));
}"""
    }
}
