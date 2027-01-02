package io.github.lubod.hikeahead

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Looper

/** Feeds the direction of the phone into `heading`. */
class Compass(context: Context, private val heading: Heading) : SensorEventListener {
    private val manager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val matrix = FloatArray(9)
    /** What the phone thinks of its compass, in degrees; null when it does not say. */
    var error: Double? = null
        private set
    var poor = false
        private set

    fun start() {
        for (type in intArrayOf(Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_GAME_ROTATION_VECTOR)) {
            manager.getDefaultSensor(type)?.let { manager.registerListener(this, it, 10_000) }
        }
    }

    fun stop() = manager.unregisterListener(this)

    override fun onSensorChanged(event: SensorEvent) {
        SensorManager.getRotationMatrixFromVector(matrix, event.values)
        if (event.sensor.type == Sensor.TYPE_ROTATION_VECTOR) {
            heading.onCompass(matrix, event.timestamp)
            val e = event.values.getOrElse(4) { -1f }
            error = if (e > 0) Math.toDegrees(e.toDouble()) else null
        } else {
            heading.onGyro(matrix)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {
        if (sensor.type == Sensor.TYPE_ROTATION_VECTOR) poor = accuracy <= SensorManager.SENSOR_STATUS_ACCURACY_LOW
    }
}

/** Position from the satellites and from what Android puts together itself; no Google services are needed. */
class Position(context: Context, private val onFix: (Location) -> Unit) : LocationListener {
    private val manager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    var fix: Location? = null
        private set

    val enabled: Boolean get() = manager.isLocationEnabled

    @SuppressLint("MissingPermission") // the caller has asked for it
    fun start() {
        val wanted = buildList {
            add(LocationManager.GPS_PROVIDER)
            if (Build.VERSION.SDK_INT >= 31) add(LocationManager.FUSED_PROVIDER)
        }.filter { it in manager.allProviders }
        for (p in wanted) {
            manager.getLastKnownLocation(p)?.let { if (System.currentTimeMillis() - it.time < 120_000) onLocationChanged(it) }
            manager.requestLocationUpdates(p, 1000L, 0f, this, Looper.getMainLooper())
        }
    }

    fun stop() = manager.removeUpdates(this)

    override fun onLocationChanged(location: Location) {
        val old = fix
        // A rough position does not take the place of an exact one that is still fresh
        if (old != null && location.accuracy > old.accuracy * 1.6 && location.elapsedRealtimeNanos - old.elapsedRealtimeNanos < 12_000_000_000) return
        fix = location
        onFix(location)
    }

    override fun onProviderEnabled(provider: String) = Unit
    override fun onProviderDisabled(provider: String) = Unit
}
