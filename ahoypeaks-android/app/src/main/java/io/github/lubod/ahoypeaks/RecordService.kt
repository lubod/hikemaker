package io.github.lubod.ahoypeaks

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

/** Records a hike and leads along the route also with the screen off. Android wants a notification for that and lets the app alone in return. */
class RecordService : Service(), LocationListener {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val manager by lazy { getSystemService(LOCATION_SERVICE) as LocationManager }
    private var awake: PowerManager.WakeLock? = null
    private var toldAt = 0L
    private var voice: Voice? = null
    private lateinit var maps: Maps
    private var sport = Sport.FOOT

    override fun onBind(intent: Intent?): IBinder? = null

    @SuppressLint("MissingPermission", "WakelockTimeout") // the map asks for the permission first; a hike may last all day
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (recorder != null) return START_STICKY
        Words.use(this)
        sport = Sport.of(prefs(this))
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.recording), NotificationManager.IMPORTANCE_LOW),
        )
        val started = runCatching { startForeground(1, notification(getString(R.string.searching)), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION) }
        if (started.isFailure) { // the position is no longer allowed
            stopSelf()
            return START_NOT_STICKY
        }
        awake = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ahoypeaks:record").apply { acquire() }
        val made = when (sport) {
            Sport.FOOT -> Recorder(::heightAt)
            Sport.BIKE -> Recorder(Recorder.RIDING, ::heightAt)
            Sport.SKI -> Recorder(Recorder.SKIING) { e, n -> maps.relief.height(e, n) }
        }
        recorder = made
        worker.execute {
            maps = Maps.of(this)
            hikes(this).resume(made)
            // Android may have ended the app on the way
            val prefs = prefs(this)
            val places = if (guide == null && prefs.getBoolean(LEADING, false)) prefs.getString(MapPage.ROUTE, null)?.let(Plan::read) else null
            val plan = places?.let {
                when (sport) {
                    Sport.FOOT -> Plan.make(maps, it[0], it.drop(1), MapPage.today())
                    Sport.BIKE -> Plan.bike(maps, it[0], it.drop(1), MapPage.today(), Rides(prefs).mountain)
                    Sport.SKI -> Plan.ski(maps, it[0], it.drop(1), Slopes(prefs))
                }
            }
            main.post {
                if (plan != null && guide == null && recorder === made) guide = Guide(plan)
                onChange?.invoke()
            }
        }
        manager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000L, 0f, this, Looper.getMainLooper())
        return START_STICKY
    }

    /** Along a trail or a road its own height, which does not jump on a slope when the position is some metres off. */
    private fun heightAt(e: Double, n: Double): Double = (if (sport == Sport.BIKE) maps.bike.network else maps.network).nearest(e, n, 25.0)?.h ?: maps.relief.height(e, n)

    override fun onLocationChanged(fix: Location) {
        val now = recorder ?: return
        val leader = guide
        if (leader != null && fix.accuracy < 60) {
            val at = Utm.fromDegrees(fix.latitude, fix.longitude)
            leader.move(at.e, at.n, fix.accuracy.toDouble(), fix.time)?.let {
                // A skier cannot go back up to the piste they have missed
                if (it.signal == Guide.Signal.OFF && leader.plan.sport == Sport.SKI) again(leader, at, fix, it) else tell(it, leader.plan)
                notice(fix, now)
                onChange?.invoke()
            }
        }
        worker.execute {
            val at = Utm.fromDegrees(fix.latitude, fix.longitude)
            val step = now.add(at.e, at.n, fix.altitude - GEOID, fix.accuracy.toDouble(), fix.time, if (fix.hasSpeed()) fix.speed.toDouble() else 1.2) ?: return@execute
            hikes(this).append(step, now.sums().points == 1)
            main.post {
                onChange?.invoke()
                if (recorder != null && fix.time - toldAt > 10_000) notice(fix, now)
            }
        }
    }

    /** Finds another way to the goals that are left and says it. */
    private fun again(old: Guide, at: Utm.Point, fix: Location, lost: Guide.Say) = worker.execute {
        val here = Place(Kind.START, getString(R.string.my_place), at.e, at.n, 0.0, null, 0.0, MapPage.POINT)
        val slopes = Slopes(prefs(this))
        // When only a harder piste leads down from there, it is better to know about it
        val plan = (slopes.hardest until Ski.LIFT).firstNotNullOfOrNull { Plan.ski(maps, here, old.left(), slopes, it) }
        main.post {
            if (guide !== old) return@post
            if (plan == null) return@post tell(lost, old.plan)
            val new = Guide(plan)
            lead(this, new)
            new.move(at.e, at.n, fix.accuracy.toDouble(), fix.time)?.let { tell(it, plan) }
            onChange?.invoke()
        }
    }

    private fun tell(say: Guide.Say, plan: Plan) {
        val speaker = voice ?: Voice(this).also { voice = it }
        speaker.tremble(say.signal)
        if (prefs(this).getBoolean(ALOUD, true)) speaker.say(Voice.words(this, say, plan))
    }

    private fun notice(fix: Location, now: Recorder) {
        toldAt = fix.time
        val leader = guide
        val sums = Words.sums(now.sums())
        val left = leader?.done?.let { leader.plan.route.let { way -> getString(R.string.notice_left, Words.distance(way.length - it), Words.time(way.minutes(it))) } }
        getSystemService(NotificationManager::class.java).notify(1, notification(left ?: sums, leader?.let { way(this, it) }))
    }

    override fun onProviderEnabled(provider: String) = Unit
    override fun onProviderDisabled(provider: String) = Unit

    private fun notification(text: String, title: String? = null): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.hike).setContentTitle(title ?: getString(intArrayOf(R.string.recording_hike, R.string.recording_bike, R.string.recording_ski)[sport.ordinal])).setContentText(text).setVisibility(Notification.VISIBILITY_PUBLIC).setOngoing(true).setOnlyAlertOnce(true)
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).putExtra(MainActivity.MAP, true), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        .build()

    override fun onDestroy() {
        manager.removeUpdates(this)
        recorder = null
        guide = null
        voice?.close()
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
        /** Whether the hike is led along the route, and whether aloud. */
        private const val LEADING = "leading"
        const val ALOUD = "aloud"
        private const val GEOID = 43.0 // the satellites count heights from the ellipsoid

        /** What is being recorded now. */
        @Volatile var recorder: Recorder? = null
            private set
        /** Leads along a route while the hike is being recorded; used on the main thread. */
        @Volatile var guide: Guide? = null
            private set
        /** Called on the main thread after every new point. */
        var onChange: (() -> Unit)? = null
        private var onEnd: (() -> Unit)? = null

        fun hikes(context: Context) = Hikes(File(context.filesDir, "hikes"))

        private fun prefs(context: Context) = context.getSharedPreferences("ahoypeaks", MODE_PRIVATE)

        /** Begins to lead along a route, or ends it with null. The recording does not change. */
        fun lead(context: Context, along: Guide?) {
            guide = along
            prefs(context).edit().putBoolean(LEADING, along != null).apply()
        }

        /** What to do now, for the notification and the map. */
        fun way(context: Context, guide: Guide): String {
            if (guide.reached) return context.getString(R.string.route_reached)
            val done = guide.done
            if (done == null || guide.astray) return context.getString(if (done == null) R.string.way_to_route else R.string.way_back, Words.distance(guide.away), Words.side(guide.side))
            val (turn, far) = guide.next() ?: return context.getString(R.string.route_reached)
            return if (turn.last && (guide.plan.sport != Sport.FOOT || guide.plan.colorAfter(done) < 0)) context.getString(R.string.way_end_short, Words.distance(far), turn.goal!!.name)
            else if (turn.last) context.getString(R.string.way_end, Words.distance(far), turn.goal!!.name, Words.along(guide.plan.colorAfter(done)))
            else way(context, turn, far)
        }

        fun way(context: Context, turn: Turn, far: Double): String =
            "${Words.arrow(turn)} " + if (far < 5) context.getString(R.string.way_now, Words.turn(turn)) else context.getString(R.string.way_turn, Words.distance(far), Words.turn(turn))

        fun start(context: Context) {
            context.startForegroundService(Intent(context, RecordService::class.java))
        }

        /** Ends the recording and then calls `then` on the main thread. */
        fun stop(context: Context, then: () -> Unit) {
            lead(context, null)
            if (recorder == null) return then()
            onEnd = then
            context.stopService(Intent(context, RecordService::class.java))
        }
    }
}
