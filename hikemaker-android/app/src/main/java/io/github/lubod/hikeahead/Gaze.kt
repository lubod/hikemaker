package io.github.lubod.hikeahead

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin

/** Where the back camera looks: unit vectors to the right and up in the picture and forward, each as (east, north, up). */
class Gaze {
    val right = doubleArrayOf(1.0, 0.0, 0.0)
    val up = doubleArrayOf(0.0, 0.0, 1.0)
    val ahead = doubleArrayOf(0.0, 1.0, 0.0)

    val azimuth: Double get() = atan2(ahead[0], ahead[1])
    val pitch: Double get() = asin(ahead[2].coerceIn(-1.0, 1.0))

    fun set(azimuth: Double, pitch: Double) {
        set(right, cos(azimuth), -sin(azimuth), 0.0)
        set(ahead, sin(azimuth) * cos(pitch), cos(azimuth) * cos(pitch), sin(pitch))
        set(up, -sin(azimuth) * sin(pitch), -cos(azimuth) * sin(pitch), cos(pitch))
    }

    /** Turns to the right around the vertical axis of the world. */
    fun turn(angle: Double) {
        val c = cos(angle)
        val s = sin(angle)
        for (v in arrayOf(right, up, ahead)) set(v, v[0] * c + v[1] * s, v[1] * c - v[0] * s, v[2])
    }

    /** Lifts the look around the horizontal axis of the picture. */
    fun lift(angle: Double) {
        val c = cos(angle)
        val s = sin(angle)
        for (i in 0..2) {
            val a = ahead[i]
            ahead[i] = a * c + up[i] * s
            up[i] = up[i] * c - a * s
        }
    }

    /** Whether a point of the picture has moved by more than `angle` radians. */
    fun differs(other: Gaze, angle: Double): Boolean =
        (0..2).any { abs(ahead[it] - other.ahead[it]) > angle || abs(up[it] - other.up[it]) > angle }

    private fun set(v: DoubleArray, a: Double, b: Double, c: Double) {
        v[0] = a
        v[1] = b
        v[2] = c
    }
}

/**
 * Direction of the phone. The gyroscope with the accelerometer is smooth and quick but does not know the north, the compass knows
 * it roughly. The difference of both is followed slowly; after the user has laid the outline over the real mountains almost not at all.
 */
class Heading {
    private val compass = DoubleArray(9)
    private val gyro = DoubleArray(9)
    private var hasCompass = false
    private var hasGyro = false
    private var offset = 0.0 // how far the gyroscope's own north is turned from the magnetic one
    private var settled = 0.0 // seconds for which the offset was followed
    private var lastTime = 0L

    /** Radians added to the magnetic azimuth to get that of the grid: declination less the convergence of the grid. */
    var toGrid = 0.0
    /** What the user has added by moving the outline, in radians. */
    var correction = 0.0
    var aligned = false
    /** While the finger moves the outline the compass must not. */
    var held = false

    val ready: Boolean get() = hasCompass || hasGyro

    /** Rotation matrices from the axes of the phone to (east, north, up), row by row, as SensorManager gives them. */
    fun onCompass(matrix: FloatArray, time: Long) {
        for (i in 0..8) compass[i] = matrix[i].toDouble()
        hasCompass = true
        if (!hasGyro) return
        // compass * transpose(gyro) is a turn around the vertical axis
        val s = dot(compass, 3, gyro, 0) - dot(compass, 0, gyro, 3)
        val c = dot(compass, 0, gyro, 0) + dot(compass, 3, gyro, 3)
        val now = atan2(s, c)
        val dt = ((time - lastTime) / 1e9).coerceIn(0.0, 0.5)
        lastTime = time
        if (settled == 0.0) offset = now
        if (held) return
        settled += dt + 1e-6
        val pace = if (aligned) ALIGNED else minOf(FREE, settled)
        offset += wrap(now - offset) * (1 - exp(-dt / maxOf(pace, 1e-3)))
    }

    fun onGyro(matrix: FloatArray) {
        for (i in 0..8) gyro[i] = matrix[i].toDouble()
        hasGyro = true
    }

    /** Fills in the look of the camera for a screen turned by `quarters` (Surface.ROTATION_0..270). */
    fun fill(gaze: Gaze, quarters: Int) {
        val m = if (hasGyro) gyro else compass
        for (i in 0..2) {
            val x = m[i * 3]
            val y = m[i * 3 + 1]
            gaze.right[i] = when (quarters) { 0 -> x; 1 -> -y; 2 -> -x; else -> y }
            gaze.up[i] = when (quarters) { 0 -> y; 1 -> x; 2 -> -y; else -> -x }
            gaze.ahead[i] = -m[i * 3 + 2]
        }
        // The offset turns against the clock, an azimuth grows with it
        gaze.turn((if (hasGyro && hasCompass) -offset else 0.0) + toGrid + correction)
    }

    companion object {
        private const val FREE = 2.5 // seconds
        private const val ALIGNED = 400.0

        fun wrap(angle: Double): Double {
            var a = angle
            while (a > PI) a -= 2 * PI
            while (a < -PI) a += 2 * PI
            return a
        }

        private fun dot(a: DoubleArray, i: Int, b: DoubleArray, j: Int) = a[i] * b[j] + a[i + 1] * b[j + 1] + a[i + 2] * b[j + 2]
    }
}

object Lens {
    /**
     * Focal length of the camera picture in pixels of the view. The picture of width:height `aspect` is cut from the middle of the sensor
     * (array of `arrayWidth` x `arrayHeight` pixels, `focal` in the same pixels) and fills the whole view.
     */
    fun inView(focal: Double, arrayWidth: Int, arrayHeight: Int, aspect: Double, viewWidth: Int, viewHeight: Int): Double {
        val long = minOf(arrayWidth.toDouble(), arrayHeight * aspect)
        val short = long / aspect
        val scale = maxOf(maxOf(viewWidth, viewHeight) / long, minOf(viewWidth, viewHeight) / short)
        return focal * scale
    }

    /** Focal length in pixels of a view whose longer side shows an angle of `degrees`. */
    fun forAngle(degrees: Double, viewWidth: Int, viewHeight: Int): Double =
        maxOf(viewWidth, viewHeight) / 2.0 / kotlin.math.tan(Math.toRadians(degrees / 2))
}
