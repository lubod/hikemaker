package io.github.lubod.hikeahead

import android.graphics.Bitmap
import android.graphics.Color
import android.opengl.GLES20
import android.opengl.GLES30
import org.junit.runners.model.FrameworkMethod
import org.lwjgl.egl.EGL15
import org.lwjgl.opengles.GLES
import org.lwjgl.system.MemoryUtil
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.internal.bytecode.InstrumentationConfiguration
import java.io.File
import java.nio.Buffer
import java.nio.ByteBuffer
import org.lwjgl.opengles.GLES30 as Real

/** Leaves LWJGL, which loads its native part only once, outside of the sandboxes of Robolectric. */
class ScreenRunner(type: Class<*>) : RobolectricTestRunner(type) {
    override fun createClassLoaderConfig(method: FrameworkMethod): InstrumentationConfiguration =
        InstrumentationConfiguration.Builder(super.createClassLoaderConfig(method)).doNotAcquirePackage("org.lwjgl.").build()
}

/** A picture in the memory drawn by the OpenGL ES of this computer, also without a graphics card. */
object Screen {
    private var ready = false

    /** Makes OpenGL ES ready for the thread that calls it. */
    fun open() {
        if (!ready) {
            System.setProperty("org.lwjgl.util.NoChecks", "true") // they do not allow a display without a window system
            val display = EGL15.eglGetPlatformDisplay(0x31DD, 0L, null as org.lwjgl.PointerBuffer?)
            val version = IntArray(1)
            check(EGL15.eglInitialize(display, version, IntArray(1))) { "no EGL" }
            EGL15.eglBindAPI(EGL15.EGL_OPENGL_ES_API)
            val configs = MemoryUtil.memAllocPointer(1)
            EGL15.eglChooseConfig(display, intArrayOf(EGL15.EGL_RENDERABLE_TYPE, 0x40, EGL15.EGL_SURFACE_TYPE, 0, EGL15.EGL_NONE), configs, IntArray(1))
            val context = EGL15.eglCreateContext(display, configs[0], 0L, intArrayOf(EGL15.EGL_CONTEXT_CLIENT_VERSION, 3, EGL15.EGL_NONE))
            check(EGL15.eglMakeCurrent(display, 0L, 0L, context)) { "no OpenGL ES 3" }
            GLES.createCapabilities()
            ready = true
        }
    }

    /** Draws with four samples in a pixel, as the phone does, and saves the picture. */
    fun shot(name: String, width: Int, height: Int, draw: () -> Unit): ByteBuffer {
        val frames = IntArray(2)
        Real.glGenFramebuffers(frames)
        val stores = IntArray(3)
        Real.glGenRenderbuffers(stores)
        for ((i, f) in frames.withIndex()) {
            Real.glBindFramebuffer(Real.GL_FRAMEBUFFER, f)
            Real.glBindRenderbuffer(Real.GL_RENDERBUFFER, stores[i])
            Real.glRenderbufferStorageMultisample(Real.GL_RENDERBUFFER, if (i == 0) 4 else 0, Real.GL_RGBA8, width, height)
            Real.glFramebufferRenderbuffer(Real.GL_FRAMEBUFFER, Real.GL_COLOR_ATTACHMENT0, Real.GL_RENDERBUFFER, stores[i])
            if (i == 0) {
                Real.glBindRenderbuffer(Real.GL_RENDERBUFFER, stores[2])
                Real.glRenderbufferStorageMultisample(Real.GL_RENDERBUFFER, 4, Real.GL_DEPTH_COMPONENT24, width, height)
                Real.glFramebufferRenderbuffer(Real.GL_FRAMEBUFFER, Real.GL_DEPTH_ATTACHMENT, Real.GL_RENDERBUFFER, stores[2])
            }
        }
        Real.glBindFramebuffer(Real.GL_FRAMEBUFFER, frames[0])
        draw()
        check(Real.glGetError() == 0) { "OpenGL reports an error" }
        Real.glBindFramebuffer(Real.GL_READ_FRAMEBUFFER, frames[0])
        Real.glBindFramebuffer(Real.GL_DRAW_FRAMEBUFFER, frames[1])
        Real.glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, Real.GL_COLOR_BUFFER_BIT, Real.GL_NEAREST)
        Real.glBindFramebuffer(Real.GL_FRAMEBUFFER, frames[1])
        val pixels = Gl.bytes(width * height * 4)
        Real.glReadPixels(0, 0, width, height, Real.GL_RGBA, Real.GL_UNSIGNED_BYTE, pixels)
        Real.glDeleteFramebuffers(frames)
        Real.glDeleteRenderbuffers(stores)
        val rows = IntArray(width * height) { i ->
            val at = ((height - 1 - i / width) * width + i % width) * 4
            Color.rgb(pixels[at].toInt() and 255, pixels[at + 1].toInt() and 255, pixels[at + 2].toInt() and 255)
        }
        val image = Bitmap.createBitmap(rows, width, height, Bitmap.Config.ARGB_8888)
        File(System.getProperty("pictures"), "$name.png").also { it.parentFile!!.mkdirs() }.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 90, it) }
        return pixels
    }
}

/** Pictures in the memory begin with red on a phone, but with blue on this computer. */
private fun turned(pixels: Buffer?): ByteBuffer? = (pixels as ByteBuffer?)?.also { b ->
    for (i in b.position() until b.limit() step 4) {
        val first = b.get(i)
        b.put(i, b.get(i + 2))
        b.put(i + 2, first)
    }
}

@Implements(GLES20::class)
class ShadowGl20 {
    @Suppress("unused")
    companion object {
        @JvmStatic @Implementation fun glCreateProgram() = Real.glCreateProgram()
        @JvmStatic @Implementation fun glCreateShader(a: Int) = Real.glCreateShader(a)
        @JvmStatic @Implementation fun glShaderSource(a: Int, b: String) = Real.glShaderSource(a, b)
        @JvmStatic @Implementation fun glCompileShader(a: Int) = Real.glCompileShader(a)
        @JvmStatic @Implementation fun glGetShaderiv(a: Int, b: Int, c: IntArray, d: Int) { c[d] = Real.glGetShaderi(a, b) }
        @JvmStatic @Implementation fun glGetShaderInfoLog(a: Int): String = Real.glGetShaderInfoLog(a)
        @JvmStatic @Implementation fun glAttachShader(a: Int, b: Int) = Real.glAttachShader(a, b)
        @JvmStatic @Implementation fun glLinkProgram(a: Int) = Real.glLinkProgram(a)
        @JvmStatic @Implementation fun glGetProgramiv(a: Int, b: Int, c: IntArray, d: Int) { c[d] = Real.glGetProgrami(a, b) }
        @JvmStatic @Implementation fun glGetProgramInfoLog(a: Int): String = Real.glGetProgramInfoLog(a)
        @JvmStatic @Implementation fun glDeleteShader(a: Int) = Real.glDeleteShader(a)
        @JvmStatic @Implementation fun glUseProgram(a: Int) = Real.glUseProgram(a)
        @JvmStatic @Implementation fun glGetUniformLocation(a: Int, b: String) = Real.glGetUniformLocation(a, b)
        @JvmStatic @Implementation fun glUniform1i(a: Int, b: Int) = Real.glUniform1i(a, b)
        @JvmStatic @Implementation fun glUniform1f(a: Int, b: Float) = Real.glUniform1f(a, b)
        @JvmStatic @Implementation fun glUniform2f(a: Int, b: Float, c: Float) = Real.glUniform2f(a, b, c)
        @JvmStatic @Implementation fun glUniform3f(a: Int, b: Float, c: Float, d: Float) = Real.glUniform3f(a, b, c, d)
        @JvmStatic @Implementation fun glUniform4f(a: Int, b: Float, c: Float, d: Float, e: Float) = Real.glUniform4f(a, b, c, d, e)
        @JvmStatic @Implementation fun glUniform4fv(a: Int, n: Int, v: FloatArray, from: Int) = Real.glUniform4fv(a, v.copyOfRange(from, from + 4 * n))
        @JvmStatic @Implementation fun glUniformMatrix4fv(a: Int, n: Int, t: Boolean, v: FloatArray, from: Int) = Real.glUniformMatrix4fv(a, t, v.copyOfRange(from, from + 16 * n))
        @JvmStatic @Implementation fun glGenBuffers(n: Int, v: IntArray, at: Int) { v[at] = Real.glGenBuffers() }
        @JvmStatic @Implementation fun glBindBuffer(a: Int, b: Int) = Real.glBindBuffer(a, b)
        @JvmStatic @Implementation fun glBufferData(a: Int, size: Int, data: Buffer, use: Int) = Real.glBufferData(a, data as ByteBuffer, use)
        @JvmStatic @Implementation fun glDeleteBuffers(n: Int, v: IntArray, at: Int) = Real.glDeleteBuffers(v[at])
        @JvmStatic @Implementation fun glGenTextures(n: Int, v: IntArray, at: Int) { v[at] = Real.glGenTextures() }
        @JvmStatic @Implementation fun glDeleteTextures(n: Int, v: IntArray, at: Int) = Real.glDeleteTextures(v[at])
        @JvmStatic @Implementation fun glBindTexture(a: Int, b: Int) = Real.glBindTexture(a, b)
        @JvmStatic @Implementation fun glActiveTexture(a: Int) = Real.glActiveTexture(a)
        @JvmStatic @Implementation fun glTexParameteri(a: Int, b: Int, c: Int) = Real.glTexParameteri(a, b, c)
        @JvmStatic @Implementation fun glTexImage2D(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, p: Buffer?) = Real.glTexImage2D(a, b, c, d, e, f, g, h, turned(p))
        @JvmStatic @Implementation fun glTexSubImage2D(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, p: Buffer) = Real.glTexSubImage2D(a, b, c, d, e, f, g, h, turned(p)!!)
        @JvmStatic @Implementation fun glGenerateMipmap(a: Int) = Real.glGenerateMipmap(a)
        @JvmStatic @Implementation fun glEnableVertexAttribArray(a: Int) = Real.glEnableVertexAttribArray(a)
        @JvmStatic @Implementation fun glVertexAttribPointer(a: Int, b: Int, c: Int, d: Boolean, e: Int, f: Int) = Real.glVertexAttribPointer(a, b, c, d, e, f.toLong())
        @JvmStatic @Implementation fun glDrawArrays(a: Int, b: Int, c: Int) = Real.glDrawArrays(a, b, c)
        @JvmStatic @Implementation fun glDrawElements(a: Int, b: Int, c: Int, d: Int) = Real.glDrawElements(a, b, c, d.toLong())
        @JvmStatic @Implementation fun glEnable(a: Int) = Real.glEnable(a)
        @JvmStatic @Implementation fun glDisable(a: Int) = Real.glDisable(a)
        @JvmStatic @Implementation fun glDepthFunc(a: Int) = Real.glDepthFunc(a)
        @JvmStatic @Implementation fun glClear(a: Int) = Real.glClear(a)
        @JvmStatic @Implementation fun glViewport(a: Int, b: Int, c: Int, d: Int) = Real.glViewport(a, b, c, d)
    }
}

@Implements(GLES30::class)
class ShadowGl30 {
    @Suppress("unused")
    companion object {
        @JvmStatic @Implementation fun glGenVertexArrays(n: Int, v: IntArray, at: Int) { v[at] = Real.glGenVertexArrays() }
        @JvmStatic @Implementation fun glBindVertexArray(a: Int) = Real.glBindVertexArray(a)
        @JvmStatic @Implementation fun glDeleteVertexArrays(n: Int, v: IntArray, at: Int) = Real.glDeleteVertexArrays(v[at])
        @JvmStatic @Implementation fun glVertexAttribDivisor(a: Int, b: Int) = Real.glVertexAttribDivisor(a, b)
        @JvmStatic @Implementation fun glVertexAttribIPointer(a: Int, b: Int, c: Int, d: Int, e: Int) = Real.glVertexAttribIPointer(a, b, c, d, e.toLong())
        @JvmStatic @Implementation fun glDrawArraysInstanced(a: Int, b: Int, c: Int, d: Int) = Real.glDrawArraysInstanced(a, b, c, d)
        @JvmStatic @Implementation fun glTexImage3D(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int, p: Buffer?) = Real.glTexImage3D(a, b, c, d, e, f, g, h, i, p as ByteBuffer?)
        @JvmStatic @Implementation fun glTexSubImage3D(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int, j: Int, p: Buffer) = Real.glTexSubImage3D(a, b, c, d, e, f, g, h, i, j, turned(p)!!)
    }
}
