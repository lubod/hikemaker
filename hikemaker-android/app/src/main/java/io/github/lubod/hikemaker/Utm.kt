package io.github.lubod.hikemaker

import kotlin.math.PI
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/** UTM zone 34N on the GRS80 ellipsoid (EPSG:3046), the grid of all the maps. GPS and ETRS89 differ by less than a metre here. */
object Utm {
    private const val A = 6378137.0
    private const val F = 1.0 / 298.257222101
    private const val E2 = 2 * F - F * F
    private const val EP2 = E2 / (1 - E2)
    private const val K0 = 0.9996
    private const val EAST0 = 500000.0
    private val LON0 = Math.toRadians(21.0)

    class Point(val e: Double, val n: Double)

    fun fromDegrees(latitude: Double, longitude: Double): Point {
        val lat = Math.toRadians(latitude)
        val s = sin(lat)
        val c = cos(lat)
        val nu = A / sqrt(1 - E2 * s * s)
        val t = tan(lat) * tan(lat)
        val cc = EP2 * c * c
        val a = c * (Math.toRadians(longitude) - LON0)
        val a2 = a * a
        val e = EAST0 + K0 * nu * a * (1 + a2 / 6 * (1 - t + cc) + a2 * a2 / 120 * (5 - 18 * t + t * t + 72 * cc - 58 * EP2))
        val n = K0 * (meridian(lat) + nu * tan(lat) * a2 * (0.5 + a2 / 24 * (5 - t + 9 * cc + 4 * cc * cc) +
            a2 * a2 / 720 * (61 - 58 * t + t * t + 600 * cc - 330 * EP2)))
        return Point(e, n)
    }

    /** Latitude and longitude in degrees. */
    fun toDegrees(e: Double, n: Double): Pair<Double, Double> {
        val m = n / K0
        val mu = m / (A * (1 - E2 / 4 - 3 * E2 * E2 / 64 - 5 * E2 * E2 * E2 / 256))
        val e1 = (1 - sqrt(1 - E2)) / (1 + sqrt(1 - E2))
        val f = mu + (3 * e1 / 2 - 27 * e1 * e1 * e1 / 32) * sin(2 * mu) + (21 * e1 * e1 / 16 - 55 * e1 * e1 * e1 * e1 / 32) * sin(4 * mu) +
            151 * e1 * e1 * e1 / 96 * sin(6 * mu) + 1097 * e1 * e1 * e1 * e1 / 512 * sin(8 * mu)
        val s = sin(f)
        val w = 1 - E2 * s * s
        val nu = A / sqrt(w)
        val rho = A * (1 - E2) / (w * sqrt(w))
        val t = tan(f) * tan(f)
        val c = EP2 * cos(f) * cos(f)
        val d = (e - EAST0) / (nu * K0)
        val d2 = d * d
        val lat = f - nu * tan(f) / rho * d2 * (0.5 - d2 / 24 * (5 + 3 * t + 10 * c - 4 * c * c - 9 * EP2) +
            d2 * d2 / 720 * (61 + 90 * t + 298 * c + 45 * t * t - 252 * EP2 - 3 * c * c))
        val lon = LON0 + d * (1 - d2 / 6 * (1 + 2 * t + c) + d2 * d2 / 120 * (5 - 2 * c + 28 * t - 3 * c * c + 8 * EP2 + 24 * t * t)) / cos(f)
        return Math.toDegrees(lat) to Math.toDegrees(lon)
    }

    /** How far the north of the grid is turned clockwise from true north, in radians: grid azimuth = true azimuth - convergence. */
    fun convergence(latitude: Double, longitude: Double): Double =
        atan(tan((longitude - 21.0) * PI / 180) * sin(latitude * PI / 180))

    private fun meridian(lat: Double): Double = A * (
        (1 - E2 / 4 - 3 * E2 * E2 / 64 - 5 * E2 * E2 * E2 / 256) * lat -
            (3 * E2 / 8 + 3 * E2 * E2 / 32 + 45 * E2 * E2 * E2 / 1024) * sin(2 * lat) +
            (15 * E2 * E2 / 256 + 45 * E2 * E2 * E2 / 1024) * sin(4 * lat) -
            35 * E2 * E2 * E2 / 3072 * sin(6 * lat))
}
