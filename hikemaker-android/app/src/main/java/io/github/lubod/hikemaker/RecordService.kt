package io.github.lubod.hikemaker

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import java.io.File
import java.util.concurrent.Executors

/** Records a hike also with the screen off. Android wants a notification for that and lets the app alone in return. */
class RecordService : Service(), LocationListener {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val manager by lazy { getSystemService(LOCATION_SERVICE) as LocationManager }
    private var awake: PowerManager.WakeLock? = null
    private var toldAt = 0L
    private lateinit var maps: Maps

    override fun onBind(intent: Intent?): IBinder? = null

    @SuppressLint("MissingPermission", "WakelockTimeout") // the map asks for the permission first; a hike may last all day
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (recorder != null) return START_STICKY
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.recording), NotificationManager.IMPORTANCE_LOW),
        )
        val started = runCatching { startForeground(1, notification(getString(R.string.searching)), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION) }
        if (started.isFailure) { // the position is no longer allowed
            stopSelf()
            return START_NOT_STICKY
        }
        awake = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hikemaker:record").apply { acquire() }
        val made = Recorder(::heightAt)
        recorder = made
        worker.execute {
            maps = Maps.of(this)
            hikes(this).resume(made)
            main.post { onChange?.invoke() }
        }
        manager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000L, 0f, this, Looper.getMainLooper())
        return START_STICKY
    }

    /** Along a trail its own height, which does not jump on a slope when the position is some metres off. */
    private fun heightAt(e: Double, n: Double): Double = maps.network.nearest(e, n, 25.0)?.h ?: maps.relief.height(e, n)

    override fun onLocationChanged(fix: Location) {
        val now = recorder ?: return
        worker.execute {
            val at = Utm.fromDegrees(fix.latitude, fix.longitude)
            val step = now.add(at.e, at.n, fix.altitude - GEOID, fix.accuracy.toDouble(), fix.time, if (fix.hasSpeed()) fix.speed.toDouble() else 1.2) ?: return@execute
            hikes(this).append(step)
            main.post {
                onChange?.invoke()
                if (recorder != null && fix.time - toldAt > 10_000) {
                    toldAt = fix.time
                    getSystemService(NotificationManager::class.java).notify(1, notification(Words.sums(now.sums())))
                }
            }
        }
    }

    override fun onProviderEnabled(provider: String) = Unit
    override fun onProviderDisabled(provider: String) = Unit

    private fun notification(text: String): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.hike).setContentTitle(getString(R.string.recording_hike)).setContentText(text).setOngoing(true).setOnlyAlertOnce(true)
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).putExtra(MainActivity.MAP, true), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        .build()

    override fun onDestroy() {
        manager.removeUpdates(this)
        recorder = null
        awake?.release()
        // Points that are still on the way are written before the hike is put together
        worker.shutdown()
        onEnd?.let { end ->
            onEnd = null
            Thread {
                worker.awaitTermination(10, java.util.concurrent.TimeUnit.SECONDS)
                main.post(end)
            }.start()
        }
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "record"
        private const val GEOID = 43.0 // the satellites count heights from the ellipsoid

        /** What is being recorded now. */
        @Volatile var recorder: Recorder? = null
            private set
        /** Called on the main thread after every new point. */
        var onChange: (() -> Unit)? = null
        private var onEnd: (() -> Unit)? = null

        fun hikes(context: Context) = Hikes(File(context.filesDir, "hikes"))

        fun start(context: Context) {
            context.startForegroundService(Intent(context, RecordService::class.java))
        }

        /** Ends the recording and then calls `then` on the main thread. */
        fun stop(context: Context, then: () -> Unit) {
            if (recorder == null) return then()
            onEnd = then
            context.stopService(Intent(context, RecordService::class.java))
        }
    }
}
