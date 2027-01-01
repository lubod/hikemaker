package io.github.lubod.hikemaker

import android.graphics.Bitmap
import android.opengl.GLES30.*
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** A pair of shaders. Attributes have fixed places in the shaders. */
class Shader(vertex: String, fragment: String) {
    private val program = glCreateProgram()
    private val places = HashMap<String, Int>()

    init {
        val parts = listOf(GL_VERTEX_SHADER to vertex, GL_FRAGMENT_SHADER to fragment).map { (kind, text) ->
            val shader = glCreateShader(kind)
            glShaderSource(shader, HEAD + text)
            glCompileShader(shader)
            val ok = IntArray(1)
            glGetShaderiv(shader, GL_COMPILE_STATUS, ok, 0)
            check(ok[0] != 0) { "shader: " + glGetShaderInfoLog(shader) }
            glAttachShader(program, shader)
            shader
        }
        glLinkProgram(program)
        val ok = IntArray(1)
        glGetProgramiv(program, GL_LINK_STATUS, ok, 0)
        check(ok[0] != 0) { "program: " + glGetProgramInfoLog(program) }
        parts.forEach(::glDeleteShader)
    }

    fun use() = glUseProgram(program)
    private fun at(name: String) = places.getOrPut(name) { glGetUniformLocation(program, name) }
    fun set(name: String, x: Int) = glUniform1i(at(name), x)
    fun set(name: String, x: Float) = glUniform1f(at(name), x)
    fun set(name: String, x: Float, y: Float) = glUniform2f(at(name), x, y)
    fun set(name: String, x: Float, y: Float, z: Float) = glUniform3f(at(name), x, y, z)
    fun set(name: String, x: Float, y: Float, z: Float, w: Float) = glUniform4f(at(name), x, y, z, w)
    fun set(name: String, v: FloatArray, count: Int = v.size / 4, from: Int = 0) = glUniform4fv(at(name), count, v, from)
    fun matrix(name: String, m: FloatArray) = glUniformMatrix4fv(at(name), 1, false, m, 0)

    private companion object {
        const val HEAD = "#version 300 es\nprecision highp float;\nprecision highp int;\nprecision highp sampler2D;\nprecision highp sampler2DArray;\n"
    }
}

/** Short ways to make things on the graphics card. Only for the thread that draws. */
object Gl {
    fun bytes(size: Int): ByteBuffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())

    private inline fun one(make: (IntArray) -> Unit) = IntArray(1).also(make)[0]

    fun buffer(target: Int, data: ByteBuffer): Int {
        val id = one { glGenBuffers(1, it, 0) }
        glBindBuffer(target, id)
        glBufferData(target, data.remaining(), data, GL_STATIC_DRAW)
        return id
    }

    fun array(): Int = one { glGenVertexArrays(1, it, 0) }.also(::glBindVertexArray)

    fun attribute(place: Int, count: Int, type: Int, whole: Boolean, stride: Int, offset: Int, divisor: Int = 0) {
        glEnableVertexAttribArray(place)
        glVertexAttribPointer(place, count, type, whole, stride, offset)
        if (divisor > 0) glVertexAttribDivisor(place, divisor)
    }

    fun texture(target: Int = GL_TEXTURE_2D, smallest: Int = GL_LINEAR_MIPMAP_LINEAR, wrap: Int = GL_REPEAT): Int {
        val id = one { glGenTextures(1, it, 0) }
        glBindTexture(target, id)
        glTexParameteri(target, GL_TEXTURE_MIN_FILTER, smallest)
        glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_LINEAR)
        glTexParameteri(target, GL_TEXTURE_WRAP_S, wrap)
        glTexParameteri(target, GL_TEXTURE_WRAP_T, wrap)
        return id
    }

    fun pixels(bitmap: Bitmap): ByteBuffer = bytes(bitmap.width * bitmap.height * 4).also {
        bitmap.copyPixelsToBuffer(it)
        it.rewind()
    }

    fun delete(buffer: Int = 0, array: Int = 0, texture: Int = 0) {
        if (buffer != 0) glDeleteBuffers(1, intArrayOf(buffer), 0)
        if (array != 0) glDeleteVertexArrays(1, intArrayOf(array), 0)
        if (texture != 0) glDeleteTextures(1, intArrayOf(texture), 0)
    }
}
