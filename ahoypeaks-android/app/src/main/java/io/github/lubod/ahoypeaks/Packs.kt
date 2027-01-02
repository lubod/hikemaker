package io.github.lubod.ahoypeaks

import android.content.Context
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.locks.ReentrantReadWriteLock
import java.util.zip.ZipFile
import kotlin.concurrent.read
import kotlin.concurrent.thread
import kotlin.concurrent.write

/** The file with detailed heights of a mountain range, as this version of the app knows it. Made by buildSrc/PackLand.java. */
class Pack(val range: Range, val bytes: Long, val sha: String) {
    /** The name has the beginning of the checksum, so that an older app still finds the file it knows. */
    val file = "${range.name.lowercase()}-${sha.take(12)}.zip"
    val megabytes: Int get() = ((bytes + 500_000) / 1_000_000).toInt()
}

/**
 * Detailed heights of the mountains, downloaded from the server of the app once. Without them everything works too, only with the rough
 * heights that are in the app. All but read() is called on the main thread.
 */
class Packs(private val folder: File, list: String, private val server: String) {
    val all: List<Pack> = JSONArray(list).let { a -> (0 until a.length()).map(a::getJSONObject).map { Pack(Range.valueOf(it.getString("range").uppercase()), it.getLong("bytes"), it.getString("sha256")) } }
    private val lock = ReentrantReadWriteLock()
    private val open = HashMap<Range, ZipFile>()
    private val main = Handler(Looper.getMainLooper())

    /** Called when a download goes on, ends or a file is deleted; the heights of `range` are other ones now, null when only the numbers have changed. */
    var onChange: (range: Range?) -> Unit = {}

    init {
        folder.mkdirs()
        for (p in all) kept(p.range).let { files -> files.firstOrNull { it.name == p.file } ?: files.firstOrNull() }?.let { file ->
            runCatching { open[p.range] = ZipFile(file) }.onFailure { file.delete() }
        }
    }

    operator fun get(range: Range): Pack = all.first { it.range == range }

    private fun kept(range: Range): List<File> = folder.listFiles { f -> f.name.startsWith("${range.name.lowercase()}-") && f.extension == "zip" }?.toList() ?: emptyList()

    fun has(range: Range): Boolean = lock.read { range in open }

    /** Whether the heights came with an older version of the app; they still work. */
    fun old(range: Range): Boolean = lock.read { open[range]?.let { File(it.name).name != this[range].file } == true }

    /** A tile of an area, null when its range is not in the phone. */
    fun read(area: String, tile: String): ByteArray? {
        val range = Range.entries.firstOrNull { area in it.areas } ?: return null
        return lock.read { open[range]?.let { zip -> zip.getEntry("$area/$tile")?.let { e -> zip.getInputStream(e).use { it.readBytes() } } } }
    }

    fun delete(range: Range) {
        lock.write { open.remove(range)?.close() }
        folder.listFiles { f -> f.name.startsWith("${range.name.lowercase()}-") }?.forEach { it.delete() }
        onChange(range)
    }

    // --- download ---

    enum class Trouble { OFFLINE, SERVER, SPACE }

    private class Load(val pack: Pack) {
        @Volatile var stopped = false
        @Volatile var line: HttpURLConnection? = null
    }

    private var load: Load? = null
    private val queue = LinkedHashSet<Range>()

    /** What is being downloaded now. */
    val loading: Range? get() = load?.pack?.range
    /** How many of its bytes are here. */
    @Volatile var got = 0L
        private set
    /** Why the last download did not end well, and of what. */
    var trouble: Pair<Range, Trouble>? = null
        private set

    fun waits(range: Range): Boolean = range in queue

    /** One file at a time; it goes on where an interrupted download has ended. */
    fun download(range: Range) {
        if (trouble?.first == range) trouble = null
        if (load != null) {
            if (loading != range) queue.add(range)
            return onChange(null)
        }
        val now = Load(this[range])
        val part = File(folder, now.pack.file + ".part")
        load = now
        got = part.length()
        onChange(null)
        thread(name = "download") {
            val problem = runCatching {
                fetch(now, part)
                install(now.pack, part)
            }.exceptionOrNull()
            if (problem != null && !now.stopped) android.util.Log.w("AhoyPeaks", "The heights were not downloaded", problem)
            main.post {
                load = null
                if (problem != null && !now.stopped) trouble = range to when (problem) {
                    is NoSpace -> Trouble.SPACE
                    is BadAnswer -> Trouble.SERVER
                    else -> Trouble.OFFLINE
                }
                onChange(if (problem == null) range else null)
                queue.firstOrNull()?.takeIf { load == null }?.let {
                    queue.remove(it)
                    download(it)
                }
            }
        }
    }

    /** What has come stays for the next time. */
    fun stop(range: Range) {
        queue.remove(range)
        load?.takeIf { it.pack.range == range }?.let {
            it.stopped = true
            thread { it.line?.disconnect() } // the network is not allowed on the main thread
        }
        onChange(null)
    }

    private class BadAnswer(text: String) : IOException(text)
    private class NoSpace : IOException("The phone is full")

    private fun fetch(load: Load, part: File) {
        val pack = load.pack
        var failures = 0
        while (part.length() < pack.bytes) {
            if (folder.usableSpace < pack.bytes - part.length() + SPARE) throw NoSpace()
            val before = part.length()
            try {
                more(load, part)
            } catch (e: IOException) {
                if (load.stopped || e is BadAnswer) throw e
                // In the mountains the signal comes and goes
                failures = if (part.length() > before) 1 else failures + 1
                if (failures > TRIES) throw e
                Thread.sleep(PAUSE * failures)
                if (load.stopped) throw e
            }
        }
        val sum = MessageDigest.getInstance("SHA-256")
        part.inputStream().use { f ->
            val some = ByteArray(1 shl 16)
            while (true) sum.update(some, 0, f.read(some).takeIf { it > 0 } ?: break)
        }
        if (part.length() != pack.bytes || sum.digest().joinToString("") { "%02x".format(it) } != pack.sha) {
            part.delete()
            throw BadAnswer("${pack.file} is damaged")
        }
    }

    private fun more(load: Load, part: File) {
        val pack = load.pack
        val line = URL("$server/maps/$FORMAT/${pack.file}").openConnection() as HttpURLConnection
        load.line = line
        try {
            line.connectTimeout = 15_000
            line.readTimeout = 20_000
            line.setRequestProperty("User-Agent", AGENT)
            line.setRequestProperty("Accept-Encoding", "identity")
            if (part.length() > 0) line.setRequestProperty("Range", "bytes=${part.length()}-")
            val code = line.responseCode
            if (code >= 500) throw IOException("$code for ${pack.file}") // it may be better in a while
            if (code != 200 && code != 206) throw BadAnswer("$code for ${pack.file}")
            FileOutputStream(part, code == 206).use { out ->
                got = part.length()
                var told = got
                val some = ByteArray(1 shl 16)
                line.inputStream.use { from ->
                    while (true) {
                        if (load.stopped) throw IOException("stopped")
                        val n = from.read(some)
                        if (n < 0) break
                        out.write(some, 0, n)
                        got += n
                        if (got > pack.bytes) throw BadAnswer("${pack.file} is too long")
                        if (got - told > pack.bytes / 200) {
                            told = got
                            main.post { onChange(null) }
                        }
                    }
                }
            }
        } finally {
            line.disconnect()
        }
    }

    private fun install(pack: Pack, part: File) = lock.write {
        open.remove(pack.range)?.close()
        kept(pack.range).forEach { it.delete() }
        val file = File(folder, pack.file)
        if (!part.renameTo(file)) throw IOException("$file cannot be made")
        open[pack.range] = ZipFile(file)
    }

    companion object {
        const val AGENT = "AhoyPeaks"
        /** Of the files; another one has another folder on the server and in the phone. */
        private const val FORMAT = 1
        private const val SPARE = 30_000_000L
        private const val TRIES = 4
        internal var PAUSE = 2000L

        @Volatile internal var shared: Packs? = null

        fun of(context: Context): Packs = shared ?: synchronized(this) {
            val app = context.applicationContext
            shared ?: Packs(File(app.noBackupFilesDir, "maps$FORMAT"), app.assets.open("packs.json").use { String(it.readBytes()) }, BuildConfig.SERVER).also { shared = it }
        }

        /** Whether the download may cost money by the megabyte. */
        fun paid(context: Context): Boolean = context.getSystemService(ConnectivityManager::class.java).let { it.activeNetwork != null && it.isActiveNetworkMetered }
    }
}
