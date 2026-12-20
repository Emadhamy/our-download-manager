package com.odm.odm_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.ZipFile
import org.json.JSONObject

/**
 * «تحميل الفيديو» — native bridge to the bundled yt-dlp + ffmpeg
 * (youtubedl-android). Exposes one channel `odm.app/video`:
 *
 *   status   -> {state: loading|ready|error, error}
 *   probe    -> {title, uploader, duration, thumbnail, id, extractor,
 *                webpageUrl, resolution, hasVideo}
 *   download -> {files: [absolute paths], elapsedMs}   (async progress via
 *               `onProgress` callbacks: {id, progress, eta})
 *   cancel   -> Boolean
 *
 * yt-dlp + Python are extracted on a worker thread the first time the app
 * starts (takes a few seconds); probe/download wait for `ready`.
 */
class VideoSupport(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "odm.app/video")
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newCachedThreadPool()
    private val activeDownloads = AtomicInteger(0)

    /** Download ids the user paused (vs cancelled) so the catch can tell. */
    private val pausedIds: MutableSet<String> =
        Collections.newSetFromMap(ConcurrentHashMap<String, Boolean>())

    @Volatile
    private var state = "loading"

    @Volatile
    private var stateError: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(
                    mapOf(
                        "state" to state,
                        "error" to stateError,
                        "version" to engineVersion(),
                    ),
                )
                "probe" -> {
                    val url = call.argument<String>("url")?.trim() ?: ""
                    probe(url, result)
                }
                "download" -> {
                    val id = call.argument<String>("id") ?: ""
                    val url = call.argument<String>("url")?.trim() ?: ""
                    val outputDir = call.argument<String>("outputDir") ?: ""
                    val quality = call.argument<String>("quality") ?: "best"
                    val audioFormat = call.argument<String>("audioFormat") ?: "mp3"
                    val audioQuality = call.argument<String>("audioQuality") ?: "0"
                    val subtitles = call.argument<Boolean>("subtitles") ?: false
                    val playlist = call.argument<Boolean>("playlist") ?: false
                    val formatId = call.argument<String>("formatId") ?: ""
                    val formatHasVideo =
                        call.argument<Boolean>("formatHasVideo") ?: false
                    val formatHasAudio =
                        call.argument<Boolean>("formatHasAudio") ?: false
                    val startedAt = call.argument<Number>("startedAt")?.toLong() ?: 0L
                    val fresh = call.argument<Boolean>("fresh") ?: false
                    download(
                        id, url, outputDir, quality, audioFormat, audioQuality,
                        subtitles, playlist, formatId, formatHasVideo,
                        formatHasAudio, startedAt, fresh, result,
                    )
                }
                "pause" -> {
                    // Kill the yt-dlp process but keep the `.part` files;
                    // resuming re-runs the same command and continues them.
                    val id = call.argument<String>("id") ?: ""
                    pausedIds.add(id)
                    val ok = try {
                        YoutubeDL.getInstance().destroyProcessById(id)
                    } catch (_: Throwable) {
                        false
                    }
                    if (!ok) pausedIds.remove(id)
                    result.success(ok)
                }
                "cancel" -> {
                    val id = call.argument<String>("id") ?: ""
                    pausedIds.remove(id)
                    try {
                        result.success(YoutubeDL.getInstance().destroyProcessById(id))
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "update" -> updateEngine(result)
                else -> result.notImplemented()
            }
        }
        pool.execute {
            try {
                YoutubeDL.getInstance().init(context.applicationContext)
                // FFmpeg is packaged separately (merging video+audio,
                // extracting MP3/FLAC, embedding subtitles).
                FFmpeg.getInstance().init(context.applicationContext)
                state = "ready"
                stateError = null
            } catch (t: Throwable) {
                state = "error"
                stateError = cleanError(
                    "${t.javaClass.simpleName}: ${t.message ?: t.toString()}",
                )
                try {
                    File(context.filesDir, "video_engine_error.log")
                        .writeText(t.stackTraceToString())
                } catch (_: Throwable) {
                }
            }
        }
    }

    private fun notReady(): String? = when (state) {
        "ready" -> null
        "loading" -> "محرك الفيديو لسه بيجهّز — جرّب تاني بعد ثانية."
        else -> stateError ?: "محرك الفيديو غير متاح على الجهاز."
    }

    private fun probe(url: String, result: MethodChannel.Result) {
        if (url.isEmpty()) {
            result.error("bad_url", "اكتب رابط الفيديو الأول.", null)
            return
        }
        val wait = notReady()
        if (wait != null) {
            result.error("not_ready", wait, null)
            return
        }
        pool.execute {
            try {
                val req = YoutubeDLRequest(url)
                req.addOption("--no-playlist")
                req.addOption("--no-warnings")
                req.addOption("--socket-timeout", "15")
                val info = YoutubeDL.getInstance().getInfo(req)
                val formats = info.formats
                val hasVideo = if (formats == null) {
                    true
                } else {
                    formats.any {
                        val v = it.vcodec
                        v != null && v.isNotEmpty() && v != "none"
                    }
                }
                val formatMaps = formats?.map { f ->
                    val fmtUrl = f.url ?: ""
                    val manifest = f.manifestUrl ?: ""
                    // The mapper doesn't expose yt-dlp's `protocol`; HLS
                    // formats are the ones with an m3u8 manifest/URL.
                    val isHls = listOf(fmtUrl, manifest).any {
                        it.contains("m3u8", ignoreCase = true) ||
                            it.contains("/hls", ignoreCase = true)
                    }
                    mapOf<String, Any?>(
                        "formatId" to (f.formatId ?: ""),
                        "ext" to (f.ext ?: ""),
                        "height" to f.height,
                        "width" to f.width,
                        "fps" to f.fps,
                        "vcodec" to (f.vcodec ?: ""),
                        "acodec" to (f.acodec ?: ""),
                        "filesize" to f.fileSize,
                        "filesizeApprox" to f.fileSizeApproximate,
                        "note" to (f.formatNote ?: ""),
                        "tbr" to f.tbr,
                        "abr" to f.abr,
                        "protocol" to if (isHls) "m3u8" else "https",
                    )
                } ?: emptyList()
                val map = mapOf<String, Any?>(
                    "formats" to formatMaps,
                    "title" to (info.title ?: info.fulltitle ?: ""),
                    "uploader" to (info.uploader ?: info.extractor ?: ""),
                    "duration" to info.duration,
                    "thumbnail" to (
                        info.thumbnail
                            ?: info.thumbnails?.lastOrNull()?.url
                            ?: ""
                        ),
                    "id" to (info.id ?: ""),
                    "extractor" to (info.extractor ?: ""),
                    "webpageUrl" to (info.webpageUrl ?: url),
                    "resolution" to (info.resolution ?: ""),
                    "hasVideo" to hasVideo,
                )
                main.post { result.success(map) }
            } catch (t: Throwable) {
                val msg = cleanError(t.message ?: t.toString())
                main.post { result.error("probe_failed", msg, null) }
            }
        }
    }

    private fun download(
        id: String,
        url: String,
        outputDir: String,
        quality: String,
        audioFormat: String,
        audioQuality: String,
        subtitles: Boolean,
        playlist: Boolean,
        formatId: String,
        formatHasVideo: Boolean,
        formatHasAudio: Boolean,
        startedAt: Long,
        fresh: Boolean,
        result: MethodChannel.Result,
    ) {
        if (url.isEmpty()) {
            result.error("bad_url", "اكتب رابط الفيديو الأول.", null)
            return
        }
        val wait = notReady()
        if (wait != null) {
            result.error("not_ready", wait, null)
            return
        }
        val dir = File(outputDir)
        if (!dir.exists() && !dir.mkdirs()) {
            result.error("output_dir", "تعذّر إنشاء مجلد الحفظ: $outputDir", null)
            return
        }
        pool.execute {
            activeDownloads.incrementAndGet()
            // Snapshot the folder before this run so we can tell exactly
            // which files the task created or grew (final files, `.part`
            // fragments, `.ytdl` temp) — used to report owned files on
            // success/pause/cancel/error so «إلغاء»/«إزالة» can clean up.
            val before = dir.listFiles()?.associate {
                it.absolutePath to (it.lastModified() to it.length())
            } ?: emptyMap()
            fun producedFiles(): List<String> = dir.listFiles()?.filter { f ->
                f.isFile && !f.name.startsWith(".") &&
                    before[f.absolutePath] != (f.lastModified() to f.length())
            }?.map { it.absolutePath } ?: emptyList()
            try {
                val req = YoutubeDLRequest(url)
                req.addOption("--no-mtime")
                if (fresh) {
                    // «إعادة التحميل»: ignore partial files and overwrite.
                    req.addOption("--no-continue")
                    req.addOption("--force-overwrites")
                } else {
                    req.addOption("--continue")
                }
                req.addOption("--socket-timeout", "20")
                req.addOption("--retries", "3")
                req.addOption(
                    "-o",
                    File(dir, "%(title).150B [%(id)s].%(ext)s").absolutePath,
                )
                if (!playlist) {
                    req.addOption("--no-playlist")
                } else {
                    req.addOption("--yes-playlist")
                    req.addOption("--ignore-errors")
                }
                if (formatId.isNotEmpty()) {
                    // Exact format picked from the full format list. When a
                    // separate audio track is needed prefer HTTPS + m4a
                    // (DASH) and avoid HLS audio that 404s on some networks.
                    if (formatHasVideo && !formatHasAudio) {
                        req.addOption(
                            "-f",
                            "$formatId+ba[protocol^=https][ext=m4a]/" +
                                "$formatId+ba[protocol^=https]/" +
                                "$formatId+ba/b",
                        )
                    } else {
                        req.addOption("-f", formatId)
                    }
                    if (formatHasVideo) {
                        req.addOption("--merge-output-format", "mp4")
                        if (subtitles) addSubtitleOptions(req)
                    }
                } else if (quality == "audio") {
                    req.addOption("-f", "ba[protocol^=https]/ba/b")
                    req.addOption("-x")
                    req.addOption(
                        "--audio-format",
                        audioFormat.ifEmpty { "mp3" },
                    )
                    req.addOption(
                        "--audio-quality",
                        audioQuality.ifEmpty { "0" },
                    )
                } else {
                    val height = when (quality) {
                        "2160" -> 2160
                        "1080" -> 1080
                        "720" -> 720
                        "480" -> 480
                        "320" -> 320
                        else -> 0
                    }
                    val fmt = if (height > 0) {
                        "bv*[protocol^=https][height<=$height][ext=mp4]+" +
                            "ba[protocol^=https][ext=m4a]/" +
                            "bv*[protocol^=https][height<=$height]+" +
                            "ba[protocol^=https]/" +
                            "bv*[height<=$height][ext=mp4]+ba[ext=m4a]/" +
                            "b[height<=$height][ext=mp4]/" +
                            "bv*[height<=$height]+ba/b[height<=$height]/b"
                    } else {
                        "bv*[protocol^=https][ext=mp4]+" +
                            "ba[protocol^=https][ext=m4a]/" +
                            "bv*[protocol^=https]+ba[protocol^=https]/" +
                            "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b"
                    }
                    req.addOption("-f", fmt)
                    req.addOption("--merge-output-format", "mp4")
                    if (subtitles) addSubtitleOptions(req)
                }
                val response = try {
                    runYtDlp(req, id)
                } catch (t: Throwable) {
                    val msg = t.message ?: t.toString()
                    // YouTube occasionally rejects the selected media URL
                    // (HTTP 403/404 — marked IPv6 ranges, expired/IP-bound
                    // signed URLs). Retry once forcing IPv4, which also makes
                    // yt-dlp re-extract fresh media URLs.
                    if (t !is YoutubeDL.CanceledException && isRetryableMediaError(msg)) {
                        req.addOption("--force-ipv4")
                        runYtDlp(req, id)
                    } else {
                        throw t
                    }
                }
                val owned = producedFiles()
                val files = owned.filter { path ->
                    val name = File(path).name
                    !name.contains(".part") &&
                        !name.endsWith(".ytdl") &&
                        !name.endsWith(".temp")
                }
                val res = mapOf<String, Any?>(
                    "files" to files,
                    "owned" to owned,
                    "elapsedMs" to response.elapsedTime,
                )
                pausedIds.remove(id)
                main.post { result.success(res) }
            } catch (_: YoutubeDL.CanceledException) {
                val owned = producedFiles()
                val paused = pausedIds.remove(id)
                val details = mapOf<String, Any?>("files" to owned)
                main.post {
                    if (paused) {
                        result.error("paused", "تم إيقاف التحميل مؤقتًا.", details)
                    } else {
                        result.error("cancelled", "تم إلغاء تحميل الفيديو.", details)
                    }
                }
            } catch (t: Throwable) {
                val owned = producedFiles()
                pausedIds.remove(id)
                var msg = cleanError(t.message ?: t.toString())
                if (msg.contains("403") || msg.contains("Forbidden")) {
                    msg += "\nحدّث أدوات الفيديو من الإعدادات ← الفيديو، أو جرّب شبكة أخرى."
                } else if (msg.contains("unable to download video data") &&
                    (msg.contains("404") || msg.contains("Not Found"))
                ) {
                    msg += "\nجرّب صيغة تانية من القائمة، أو حدّث أدوات الفيديو من الإعدادات ← الفيديو."
                }
                val details = mapOf<String, Any?>("files" to owned)
                main.post { result.error("download_failed", msg, details) }
            } finally {
                activeDownloads.decrementAndGet()
            }
        }
    }

    private fun isRetryableMediaError(msg: String): Boolean =
        msg.contains("403") || msg.contains("Forbidden") ||
            msg.contains("404") || msg.contains("Not Found")

    private fun addSubtitleOptions(req: YoutubeDLRequest) {
        req.addOption("--write-subs")
        req.addOption("--write-auto-subs")
        req.addOption("--sub-langs", "ar.*,en.*")
        req.addOption("--embed-subs")
        req.addOption("--convert-subs", "srt")
    }

    private fun runYtDlp(req: YoutubeDLRequest, id: String) =
        YoutubeDL.getInstance().execute(req, id) {
                progress: Float, eta: Long, _: String? ->
            val data = mapOf<String, Any?>(
                "id" to id,
                "progress" to progress.toDouble(),
                "eta" to eta,
            )
            main.post { channel.invokeMethod("onProgress", data) }
        }

    /** Root directory the library uses for its extracted/updated yt-dlp. */
    private val ytdlpDir: File
        get() = File(File(context.noBackupFilesDir, "youtubedl-android"), "yt-dlp")

    private val ytdlpFile: File
        get() = File(ytdlpDir, "yt-dlp")

    /**
     * Read `__version__` straight from a yt-dlp zipapp/zip (the bundled raw
     * resource or the file updated from GitHub), so the UI reports what is
     * actually on disk instead of a stale preference.
     *
     * yt-dlp is a zipapp: a `#!/usr/bin/env python3` line is prepended to a
     * normal zip. Android's `ZipFile` (libziparchive) reads the central
     * directory at the offset stored in the archive, which ignores that
     * preamble, so it rejects the archive. Copying from the first local
     * header (`PK\x03\x04`) gives it a plain zip it can open.
     */
    private fun versionFromZip(file: File): String? = try {
        if (!file.isFile || file.length() < MIN_YTDLP_BYTES) {
            null
        } else {
            val offset = firstZipHeaderOffset(file)
            if (offset <= 0) {
                ZipFile(file).use { zip -> versionFromZipFile(zip) }
            } else {
                val copy = File(
                    context.cacheDir,
                    "ytdlp-check-${System.nanoTime()}.zip",
                )
                try {
                    RandomAccessFile(file, "r").use { raf ->
                        raf.seek(offset.toLong())
                        copy.outputStream().use { output ->
                            val buf = ByteArray(64 * 1024)
                            while (true) {
                                val n = raf.read(buf)
                                if (n < 0) break
                                output.write(buf, 0, n)
                            }
                        }
                    }
                    ZipFile(copy).use { zip -> versionFromZipFile(zip) }
                } finally {
                    copy.delete()
                }
            }
        }
    } catch (_: Throwable) {
        null
    }

    private fun versionFromZipFile(zip: ZipFile): String? {
        val entry = zip.getEntry("yt_dlp/version.py") ?: return null
        val text = zip.getInputStream(entry)
            .bufferedReader()
            .use { it.readText() }
        return Regex("__version__\\s*=\\s*['\"]([^'\"]+)['\"]")
            .find(text)
            ?.groupValues
            ?.get(1)
    }

    private fun firstZipHeaderOffset(file: File): Int {
        val buf = ByteArray(64)
        val n = file.inputStream().use { it.read(buf) }
        for (i in 0 until n - 3) {
            if (buf[i] == 0x50.toByte() && buf[i + 1] == 0x4B.toByte() &&
                buf[i + 2] == 0x03.toByte() && buf[i + 3] == 0x04.toByte()
            ) {
                return i
            }
        }
        return -1
    }

    private fun engineVersion(): String {
        versionFromZip(ytdlpFile)?.let { return it }
        val stored = try {
            YoutubeDL.getInstance().version(context)
        } catch (_: Throwable) {
            null
        }
        if (!stored.isNullOrBlank()) return stored
        return BUNDLED_YTDLP_VERSION
    }

    /**
     * Download the latest stable yt-dlp from GitHub and install it over the
     * library's extracted copy. The library's own updater goes through the
     * rate-limited api.github.com and uses 5 s / 10 s timeouts, which failed
     * on mobile networks; here the latest tag and asset come from
     * github.com's `/releases/latest` redirects with longer timeouts, retry,
     * and the downloaded file is validated before replacing anything.
     */
    private fun updateEngine(result: MethodChannel.Result) {
        val wait = notReady()
        if (wait != null) {
            result.error("not_ready", wait, null)
            return
        }
        if (activeDownloads.get() > 0) {
            result.error(
                "update_failed",
                "في تحميل فيديو شغّال دلوقتي — استناه يخلص وبعدين حدّث الأدوات.",
                null,
            )
            return
        }
        pool.execute {
            try {
                val map = performUpdate()
                main.post { result.success(map) }
            } catch (t: Throwable) {
                try {
                    File(context.filesDir, "video_engine_error.log").appendText(
                        "\n[update ${System.currentTimeMillis()}] " +
                            t.stackTraceToString() + "\n",
                    )
                } catch (_: Throwable) {
                }
                val root = generateSequence(t) { it.cause }.take(10).last()
                val detail = cleanError(
                    root.message ?: root.javaClass.simpleName,
                ).take(320)
                main.post {
                    result.error("update_failed", detail, null)
                }
            }
        }
    }

    private fun performUpdate(): Map<String, Any?> {
        val target = ytdlpFile
        val current = versionFromZip(target)
        val latest = latestInfo()
        // The engine may already be current (e.g. the previous update ran
        // through the library and the app was only reinstalled over it).
        // Report that instead of downloading the same asset again.
        if (current != null && latest.tag != null && latest.tag == current) {
            writeVersionPrefs(latest.tag)
            return mapOf("status" to "ALREADY_UP_TO_DATE", "version" to latest.tag)
        }
        val candidates = ArrayList<String>()
        fun addCandidate(u: String?) {
            if (!u.isNullOrBlank() && !candidates.contains(u)) candidates.add(u)
        }
        addCandidate(LATEST_YTDLP_URL)
        latest.tag?.let {
            addCandidate(
                "https://github.com/yt-dlp/yt-dlp/releases/download/$it/yt-dlp",
            )
        }
        addCandidate(latest.assetUrl)

        val tmp = File(
            context.cacheDir,
            "ytdlp-update-${System.currentTimeMillis()}.tmp",
        )
        val log = StringBuilder()
        try {
            var version: String? = null
            for (url in candidates) {
                try {
                    val type = downloadTo(url, tmp)
                    val v = versionFromZip(tmp)
                    if (v == null) {
                        log.append(
                            "• $url → ملف غير صالح (${describeFile(tmp)}, النوع: $type)\n",
                        )
                        tmp.delete()
                        continue
                    }
                    log.append("• $url → $v\n")
                    version = v
                    break
                } catch (t: Throwable) {
                    log.append(
                        "• $url → ${cleanError(t.message ?: t.javaClass.simpleName).take(180)}\n",
                    )
                    tmp.delete()
                }
            }
            if (version == null) {
                logUpdate("download failed\n$log")
                val installed = if (current != null) {
                    "المحرك المثبّت ($current) شغّال، لكن "
                } else {
                    ""
                }
                throw IOException(
                    "${installed}تعذّر تنزيل نسخة جديدة من GitHub. " +
                        "جرّب شبكة تانية أو أعد المحاولة. " +
                        "التفاصيل في سجل محرك الفيديو.",
                )
            }
            if (version == current) {
                writeVersionPrefs(version)
                logUpdate("already current ($version)\n$log")
                return mapOf("status" to "ALREADY_UP_TO_DATE", "version" to version)
            }
            if (!ytdlpDir.exists() && !ytdlpDir.mkdirs()) {
                throw IOException("تعذّر تجهيز مجلد أدوات الفيديو")
            }
            val staged = File(ytdlpDir, "yt-dlp.new")
            tmp.copyTo(staged, overwrite = true)
            // rename(2) replaces the old file atomically on Android/Linux.
            if (!staged.renameTo(target)) {
                target.delete()
                if (!staged.renameTo(target)) {
                    staged.copyTo(target, overwrite = true)
                    staged.delete()
                }
            }
            writeVersionPrefs(version)
            logUpdate("installed $version (was ${current ?: "?"})\n$log")
            return mapOf("status" to "DONE", "version" to version)
        } finally {
            tmp.delete()
        }
    }

    private data class LatestInfo(val tag: String?, val assetUrl: String?)

    /**
     * Find the newest stable release without relying on a single GitHub
     * endpoint: the release redirect (HEAD then followed GET) and finally
     * the API (which also yields the direct asset URL).
     */
    private fun latestInfo(): LatestInfo {
        tagFromRedirect(follow = false)?.let { return LatestInfo(it, null) }
        tagFromRedirect(follow = true)?.let { return LatestInfo(it, null) }
        return latestFromApi() ?: LatestInfo(null, null)
    }

    private fun tagFromRedirect(follow: Boolean): String? = try {
        val conn = URL(LATEST_RELEASE_PAGE).openConnection() as HttpURLConnection
        try {
            conn.instanceFollowRedirects = follow
            conn.requestMethod = if (follow) "GET" else "HEAD"
            conn.connectTimeout = 12_000
            conn.readTimeout = 12_000
            conn.setRequestProperty("User-Agent", USER_AGENT)
            conn.setRequestProperty("Accept", "text/html")
            val code = conn.responseCode
            when {
                follow && code !in 200..299 -> null
                !follow && code !in 300..399 -> null
                else -> {
                    val from = if (follow) {
                        conn.url.toString()
                    } else {
                        conn.getHeaderField("Location") ?: ""
                    }
                    Regex("/releases/tag/([^/?#&]+)")
                        .find(from)
                        ?.groupValues
                        ?.get(1)
                }
            }
        } finally {
            conn.disconnect()
        }
    } catch (_: Throwable) {
        null
    }

    private fun latestFromApi(): LatestInfo? = try {
        val conn =
            URL(API_LATEST_RELEASE).openConnection() as HttpURLConnection
        try {
            conn.instanceFollowRedirects = true
            conn.requestMethod = "GET"
            conn.connectTimeout = 12_000
            conn.readTimeout = 15_000
            conn.setRequestProperty("User-Agent", USER_AGENT)
            conn.setRequestProperty("Accept", "application/vnd.github+json")
            if (conn.responseCode != 200) {
                null
            } else {
                val body = conn.inputStream.bufferedReader().use { it.readText() }
                val json = JSONObject(body)
                val tag = json.optString("tag_name").takeIf { it.isNotBlank() }
                var assetUrl: String? = null
                val assets = json.optJSONArray("assets")
                if (assets != null) {
                    for (i in 0 until assets.length()) {
                        val a = assets.optJSONObject(i) ?: continue
                        if (a.optString("name") == "yt-dlp") {
                            assetUrl = a.optString("browser_download_url")
                                .takeIf { it.isNotBlank() }
                            break
                        }
                    }
                }
                if (tag == null && assetUrl == null) null else LatestInfo(tag, assetUrl)
            }
        } finally {
            conn.disconnect()
        }
    } catch (_: Throwable) {
        null
    }

    /**
     * Download a GitHub release asset. Uses manual redirects (long-lived
     * release-assets URLs), explicit identity encoding, and retries; returns
     * the content type for diagnostics.
     */
    private fun downloadTo(url: String, dest: File): String {
        var last: IOException? = null
        for (attempt in 1..3) {
            try {
                var current = URL(url)
                var redirects = 0
                while (true) {
                    val conn =
                        current.openConnection() as HttpURLConnection
                    try {
                        conn.instanceFollowRedirects = false
                        conn.requestMethod = "GET"
                        conn.connectTimeout = 15_000
                        conn.readTimeout = 40_000
                        conn.setRequestProperty("User-Agent", USER_AGENT)
                        conn.setRequestProperty("Accept", "application/octet-stream")
                        conn.setRequestProperty("Accept-Encoding", "identity")
                        conn.setRequestProperty("Cache-Control", "no-cache")
                        val code = conn.responseCode
                        if (code in 300..399) {
                            val location = conn.getHeaderField("Location")
                                ?: throw IOException(
                                    "رد تحويل ناقص من GitHub (HTTP $code)",
                                )
                            if (++redirects > 8) {
                                throw IOException("تحويلات كثيرة من GitHub")
                            }
                            current = URL(current, location)
                            continue
                        }
                        val type = conn.contentType ?: ""
                        if (code != 200) {
                            throw IOException("GitHub رجّع HTTP $code ($type)")
                        }
                        if (type.startsWith("text/", ignoreCase = true)) {
                            throw IOException(
                                "GitHub رجّع صفحة ويب ($type) بدل الملف: ${peekConn(conn)}",
                            )
                        }
                        var total = 0L
                        conn.inputStream.use { input ->
                            dest.outputStream().use { output ->
                                val buf = ByteArray(64 * 1024)
                                while (true) {
                                    val n = input.read(buf)
                                    if (n < 0) break
                                    output.write(buf, 0, n)
                                    total += n
                                }
                            }
                        }
                        val declared = conn.getHeaderField("Content-Length")
                            ?.trim()
                            ?.toLongOrNull() ?: -1L
                        if (declared > 0 && total != declared) {
                            throw IOException("الملف اللي نزل ناقص ($total/$declared)")
                        }
                        if (total < MIN_YTDLP_BYTES) {
                            throw IOException("الملف اللي نزل صغير جدًا ($total بايت)")
                        }
                        return type
                    } finally {
                        conn.disconnect()
                    }
                }
            } catch (e: IOException) {
                last = e
                dest.delete()
                if (attempt < 3) {
                    try {
                        Thread.sleep(1000L * attempt)
                    } catch (_: InterruptedException) {
                    }
                }
            }
        }
        throw last ?: IOException("فشل تنزيل أدوات الفيديو")
    }

    /** First bytes of a wrong response, printable for logs. */
    private fun peekConn(conn: HttpURLConnection): String = try {
        val buf = ByteArray(160)
        val n = conn.inputStream.use { it.read(buf) }
        if (n <= 0) {
            ""
        } else {
            sanitizeHead(String(buf, 0, n, Charsets.UTF_8))
        }
    } catch (_: Throwable) {
        ""
    }

    private fun describeFile(file: File): String {
        if (!file.isFile) return "الملف مش موجود"
        val size = file.length()
        val head = try {
            val buf = ByteArray(120)
            val n = file.inputStream().use { it.read(buf) }
            if (n <= 0) "" else sanitizeHead(String(buf, 0, n, Charsets.UTF_8))
        } catch (_: Throwable) {
            ""
        }
        return "$size بايت، البداية: $head"
    }

    private fun sanitizeHead(raw: String): String =
        raw.replace(Regex("\\s+"), " ")
            .replace(Regex("[^\\x20-\\x7E\\u0600-\\u06FF]"), "·")
            .trim()
            .take(80)

    private fun logUpdate(text: String) {
        try {
            File(context.filesDir, "video_engine_error.log").appendText(
                "\n[update ${System.currentTimeMillis()}] $text\n",
            )
        } catch (_: Throwable) {
        }
    }

    /** Keep the library's SharedPreferences in sync with the installed file. */
    private fun writeVersionPrefs(version: String) {
        try {
            context.getSharedPreferences("youtubedl-android", Context.MODE_PRIVATE)
                .edit()
                .putString("dlpVersion", version)
                .putString("dlpVersionName", "yt-dlp $version")
                .apply()
        } catch (_: Throwable) {
        }
    }

    /** yt-dlp version bundled in youtubedl-android 0.18.1's res/raw/ytdlp. */
    private companion object {
        const val BUNDLED_YTDLP_VERSION = "2025.11.12"
        const val LATEST_RELEASE_PAGE =
            "https://github.com/yt-dlp/yt-dlp/releases/latest"
        const val LATEST_YTDLP_URL =
            "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp"
        const val API_LATEST_RELEASE =
            "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"
        const val USER_AGENT = "ODM-Android"
        const val MIN_YTDLP_BYTES = 500_000L
    }

    /** Keep the actionable tail of yt-dlp's stderr (drop ANSI/progress noise). */
    private fun cleanError(raw: String): String {
        val stripped = raw
            .replace(Regex("\u001B\\[[0-9;]*[A-Za-z]"), "")
            .replace("\r", "\n")
        val lines = stripped.split('\n').map { it.trim() }.filter { it.isNotEmpty() }
        val important = lines.filter {
            it.startsWith("ERROR:") ||
                it.contains("Unsupported URL") ||
                it.contains("Sign in") ||
                it.contains("not available", ignoreCase = true) ||
                it.contains("Private", ignoreCase = true) ||
                it.contains("geo", ignoreCase = true)
        }
        val pick = (important.ifEmpty { lines }).takeLast(3).joinToString("\n")
        return if (pick.length > 600) pick.takeLast(600) else pick
    }
}
