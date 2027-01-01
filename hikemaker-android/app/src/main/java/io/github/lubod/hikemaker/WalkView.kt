package io.github.lubod.hikemaker

import android.annotation.SuppressLint
import android.content.Context
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.GLSurfaceView
import android.os.Build
import android.util.Log
import android.view.Choreographer
import android.view.Surface
import android.view.SurfaceHolder
import javax.microedition.khronos.egl.EGL10
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.egl.EGLDisplay
import javax.microedition.khronos.opengles.GL10
import kotlin.math.hypot
import kotlin.math.min

/** The moving picture of the 3D walk. It has a thread of its own; `walker` is shared with the main one under its lock. */
@SuppressLint("ViewConstructor")
class WalkView(context: Context, maps: Maps, private val walker: Walker, line: Line?) : GLSurfaceView(context), GLSurfaceView.Renderer, Choreographer.FrameCallback {
    private val scene = Scene(maps, { path -> context.assets.open(path).use { it.readBytes() } })
    private val signs = Signs(maps.places.filter { it.kind != Kind.PEAK || it.alone > 150 })
    private val look = Look()
    /** The names and the place of the person in the picture when they are too small to be seen; from the thread that draws. */
    var onMarks: (List<Signs.Mark>, Signs.Spot?) -> Unit = { _, _ -> }
    /** The phone cannot draw it; on the main thread. */
    var onTrouble: () -> Unit = {}
    /** Part of the height covered by the panel. */
    @Volatile var covered = 0.0
    /** Whether the land around is drawn, so that the walk may begin. */
    @Volatile var ready = false
        private set
    @Volatile private var failed = false
    private var running = false
    private var last = 0L
    private var busyTill = 0L

    init {
        setEGLContextClientVersion(3)
        setEGLConfigChooser(::choose)
        preserveEGLContextOnPause = true
        scene.show(line)
        setRenderer(this)
        renderMode = RENDERMODE_WHEN_DIRTY
        keepScreenOn = true
    }

    /** Smooth edges when the phone has them. */
    private fun choose(egl: EGL10, display: EGLDisplay): EGLConfig {
        for (samples in intArrayOf(4, 2, 0)) for (depth in intArrayOf(24, 16)) {
            val wanted = intArrayOf(
                EGL10.EGL_RED_SIZE, 8, EGL10.EGL_GREEN_SIZE, 8, EGL10.EGL_BLUE_SIZE, 8, EGL10.EGL_DEPTH_SIZE, depth, EGL10.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR,
                EGL10.EGL_SAMPLE_BUFFERS, if (samples > 0) 1 else 0, EGL10.EGL_SAMPLES, samples, EGL14.EGL_NONE,
            )
            val found = arrayOfNulls<EGLConfig>(1)
            val count = IntArray(1)
            if (egl.eglChooseConfig(display, wanted, found, 1, count) && count[0] > 0) return found[0]!!
        }
        error("no picture with depth")
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        super.surfaceCreated(holder)
        // 60 pictures in a second are enough also for faster displays
        if (Build.VERSION.SDK_INT >= 30) runCatching { holder.surface.setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT) }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        fit()
    }

    /** Fewer pixels than the finest displays have, and even fewer when the phone is slow. */
    private fun fit() {
        if (width == 0 || height == 0) return
        val part = min(1.0, SHORTER * QUALITY[quality] / min(width, height))
        holder.setFixedSize((width * part).toInt(), (height * part).toInt())
    }

    override fun onResume() {
        super.onResume()
        if (!running) Choreographer.getInstance().postFrameCallback(this)
        running = true
    }

    override fun onPause() {
        running = false
        Choreographer.getInstance().removeFrameCallback(this)
        super.onPause()
    }

    /** The view moves. While only the grass does, or the person goes as slowly as the phone, fewer pictures are enough and spare the battery. */
    fun touch() {
        busyTill = System.nanoTime() + 3_000_000_000
    }

    override fun doFrame(now: Long) {
        if (!running) return
        Choreographer.getInstance().postFrameCallback(this)
        val gap = if (!ready || walker.playing || System.nanoTime() < busyTill) 14 else if (walker.live) 30 else 47
        if (now - last < gap * 1_000_000L) return
        last = now
        requestRender()
    }

    fun close() {
        onPause()
        scene.close()
    }

    // --- the thread that draws ---

    private var drawn = 0L
    private var began = 0L
    private var quality = 0
    private var slow = 0.0
    private var counted = 0
    private var lastE = Double.NaN
    private var lastN = Double.NaN
    private var arrived = 0L

    private fun safely(work: () -> Unit) {
        if (failed) return
        try {
            work()
        } catch (e: RuntimeException) {
            failed = true
            Log.e("HikeMaker", "The 3D walk cannot be drawn", e)
            post { onTrouble() }
        }
    }

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) = safely {
        scene.start()
        began = System.nanoTime()
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) = scene.resize(width, height)

    override fun onDrawFrame(gl: GL10?) = safely {
        val now = System.nanoTime()
        val gap = if (drawn == 0L) 0.0 else (now - drawn) / 1e9
        drawn = now
        look.shift = covered
        // After a jump to another part of the route the person waits for the land, but not for long
        if (hypot(walker.e - lastE, walker.n - lastN) > 150) arrived = now
        if (arrived != 0L && (now - arrived > 3_000_000_000 || scene.complete && now - arrived > 100_000_000)) arrived = 0
        lastE = walker.e
        lastN = walker.n
        synchronized(walker) { walker.update(if (ready && arrived == 0L) gap else 0.0, scene.ground::height, look) }
        scene.frame(look, now / 1e9 % 1000, if (ready) 3 else 12)
        if (ready) onMarks(signs.marks(scene.look, scene::visible), signs.person(scene.look)) else onMarks(emptyList(), null)
        // A slow phone does not wait for the last detail, but the land has to be there
        if (!ready) ready = scene.complete || now - began > 8_000_000_000 && !walker.h.isNaN()
        else if (gap < 0.2 && walker.playing) measure(gap)
    }

    /** Takes away details when the phone does not manage. */
    private fun measure(gap: Double) {
        slow += gap
        if (++counted < 120) return
        if (slow / counted > 0.028 && quality < QUALITY.size - 1) {
            quality++
            scene.density = if (quality == 1) 0.75f else 0.5f
            post(::fit)
        }
        slow = 0.0
        counted = 0
    }

    private companion object {
        const val SHORTER = 1080.0
        val QUALITY = doubleArrayOf(1.0, 0.75, 0.55)
    }
}
