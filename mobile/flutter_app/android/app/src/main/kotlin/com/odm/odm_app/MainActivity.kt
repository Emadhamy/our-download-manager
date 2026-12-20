package com.odm.odm_app

import android.Manifest
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private val pendingShares = mutableListOf<String>()
    private var pendingPick: MethodChannel.Result? = null
    private var pendingWallpaper: MethodChannel.Result? = null
    private var pendingApkPath: String? = null
    private var videoSupport: VideoSupport? = null
    private var askedNotificationPermission = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Storage channel: resolves the public download folder, persists the
        // user's chosen folder, opens the "All files access" settings screen
        // and offers the system folder picker (SAF).
        val ch = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "odm.app/storage",
        )
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getStorageInfo" -> result.success(storageInfo())
                "getDownloadDir" -> result.success(storageInfo()["downloadDir"])
                "hasStorageAccess" -> result.success(hasStorageAccess())
                "requestStorageAccess" -> {
                    openAllFilesAccessSettings()
                    result.success(true)
                }
                "pickFolder" -> pickFolder(result)
                "pickWallpaper" -> pickWallpaper(result)
                "setDownloadDir" -> {
                    val path = call.argument<String>("path")?.trim()
                    if (path.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        val dir = File(path)
                        if (!dir.exists()) dir.mkdirs()
                        if (!dir.isDirectory || !dir.canWrite()) {
                            result.success(false)
                        } else {
                            prefs().edit().putString(KEY_DIR, dir.absolutePath).apply()
                            result.success(true)
                        }
                    }
                }
                "resetDownloadDir" -> {
                    prefs().edit().remove(KEY_DIR).apply()
                    result.success(true)
                }
                // SQLite database: the private internal dir — the right home
                // for a DB (fast, reliable WAL, never cleared with media).
                "getAppDataDir" -> result.success(filesDir.absolutePath)
                else -> result.notImplemented()
            }
        }

        // Share target: text/links shared to ODM from any app/browser are
        // queued natively until Dart drains them. When ODM is already open
        // (singleTop -> onNewIntent) we ping Dart to drain immediately.
        val share = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "odm.app/share",
        )
        shareChannel = share
        share.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingShares" -> {
                    val items = ArrayList(pendingShares)
                    pendingShares.clear()
                    result.success(items)
                }
                else -> result.notImplemented()
            }
        }

        // Opening finished downloads with the system's "open with" chooser.
        val filesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "odm.app/files",
        )
        filesChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openFile" -> openFile(call.argument<String>("path"), result)
                "openFolder" -> openFolder(call.argument<String>("path"), result)
                else -> result.notImplemented()
            }
        }

        // Video downloads: bundled yt-dlp + ffmpeg (youtubedl-android).
        videoSupport = VideoSupport(this, flutterEngine.dartExecutor.binaryMessenger)

        // Background keep-alive: a foreground service while any transfer is
        // active, so leaving the app does not freeze or kill the download.
        val background = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "odm.app/background",
        )
        background.setMethodCallHandler { call, result ->
            when (call.method) {
                "setActive" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val label = call.argument<String>("label") ?: ""
                    try {
                        if (active) {
                            DownloadService.start(applicationContext, label)
                            requestNotificationPermissionOnce()
                        } else {
                            DownloadService.stop(applicationContext)
                        }
                    } catch (_: Exception) {
                        // Best-effort: a refused foreground service must never
                        // crash a download.
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requestNotificationPermissionOnce() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return
        if (askedNotificationPermission) return
        askedNotificationPermission = true
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_NOTIFICATIONS,
            )
        } catch (_: Exception) {
        }
    }

    /**
     * Hand a downloaded file to another app. file:// URIs are forbidden on
     * Android 7+, so the file is exposed through a FileProvider content URI
     * valid under the app's download folders (see res/xml/file_paths.xml).
     */
    private fun openFile(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.success(false)
            return
        }
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            result.error("missing", "الملف غير موجود على الجهاز", null)
            return
        }
        val ext = file.extension.lowercase()
        val isApk = ext == "apk"
        try {
            if (isApk) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    !packageManager.canRequestPackageInstalls()
                ) {
                    // Remember the APK so onResume() resumes installation as
                    // soon as the user flips the "Install unknown apps" switch.
                    pendingApkPath = file.absolutePath
                    openUnknownSourcesSettings()
                    result.error(
                        "install_permission",
                        "فعّل «تثبيت تطبيقات غير معروفة» لـ ODM — هنكمل التثبيت أول ما ترجع",
                        null,
                    )
                    return
                }
                launchInstaller(file)
                result.success(true)
                return
            }

            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                clipData = ClipData.newUri(contentResolver, file.name, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(intent, "فتح الملف").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            result.success(true)
        } catch (e: Exception) {
            result.error("open_failed", e.message ?: "تعذّر فتح الملف", null)
        }
    }

    /**
     * Open a folder through the ExternalStorageProvider document URI, showing
     * the system "open with" chooser so the user can pick which file manager
     * handles it (Files, Mi File Manager, third-party explorers, …). Candidates
     * are resolved from VIEW-dir + `resource/folder` intents plus the known
     * DocumentsUI browse activity. Returns `false` when no file manager can
     * handle it — the Flutter layer then opens its own folder browser.
     */
    private fun openFolder(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.success(false)
            return
        }
        val raw = File(path)
        val candidate = if (raw.isDirectory) raw else raw.parentFile
        if (candidate == null) {
            result.error("missing", "المجلد غير موجود على الجهاز", null)
            return
        }
        // Collapse duplicate slashes (e.g. Download//ODM) and /sdcard aliases.
        var normalized = candidate.absolutePath.replace(Regex("/+"), "/")
        if (normalized.length > 1 && normalized.endsWith("/")) {
            normalized = normalized.trimEnd('/')
        }
        if (normalized.startsWith("/sdcard/")) {
            normalized = "/storage/emulated/0/" + normalized.removePrefix("/sdcard/")
        } else if (normalized.startsWith("/storage/self/primary/")) {
            normalized =
                "/storage/emulated/0/" + normalized.removePrefix("/storage/self/primary/")
        }
        val folder = File(normalized)
        if (!folder.exists() || !folder.isDirectory) {
            result.error("missing", "المجلد غير موجود على الجهاز", null)
            return
        }
        val absolute = folder.absolutePath
        // /storage/emulated/0/... → primary:<relative>; /storage/<vol>/... → <vol>:<relative>
        var docId: String? = null
        if (absolute.startsWith("/storage/emulated/0/")) {
            docId = "primary:" + absolute.removePrefix("/storage/emulated/0/")
        } else if (absolute.startsWith("/storage/emulated/")) {
            // /storage/emulated/<userId>/<relative>
            val rest = absolute.removePrefix("/storage/emulated/")
            val slash = rest.indexOf('/')
            if (slash > 0) docId = "primary:" + rest.substring(slash + 1)
        } else {
            val match = Regex("^/storage/([^/]+)/(.+)$").find(absolute)
            if (match != null) docId = match.groupValues[1] + ":" + match.groupValues[2]
        }
        val authority = "com.android.externalstorage.documents"
        val docUri = if (docId != null && docId.contains(':') &&
            !docId.substringAfter(':').isEmpty()
        ) {
            DocumentsContract.buildDocumentUri(authority, docId)
        } else {
            null
        }

        if (docUri == null) {
            result.success(false)
            return
        }
        val grantFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        fun folderIntent(type: String, pkg: String? = null, cls: String? = null) =
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(docUri, type)
                addFlags(grantFlags)
                clipData = ClipData.newRawUri("folder", docUri)
                if (pkg != null && cls != null) {
                    component = ComponentName(pkg, cls)
                }
            }
        // Collect every file manager that can open this folder, keyed by
        // component so the chooser never lists the same app twice.
        val candidates = LinkedHashMap<String, Intent>()
        fun addResolved(type: String) {
            val matches = try {
                packageManager.queryIntentActivities(
                    folderIntent(type),
                    PackageManager.MATCH_DEFAULT_ONLY,
                )
            } catch (_: Exception) {
                emptyList()
            }
            for (info in matches) {
                val activity = info.activityInfo ?: continue
                val key = activity.packageName + "/" + activity.name
                if (candidates.containsKey(key)) continue
                candidates[key] = folderIntent(type, activity.packageName, activity.name)
            }
        }
        addResolved(DocumentsContract.Document.MIME_TYPE_DIR)
        addResolved("resource/folder")
        // Stock DocumentsUI (Google's Files on many ROMs) even when OEM
        // package visibility hides it from the queries above.
        val filesClass = "com.android.documentsui.files.FilesActivity"
        for (pkg in listOf("com.google.android.documentsui", "com.android.documentsui")) {
            val key = "$pkg/$filesClass"
            if (candidates.containsKey(key)) continue
            val exists = try {
                packageManager.getActivityInfo(ComponentName(pkg, filesClass), 0)
                true
            } catch (_: Exception) {
                false
            }
            if (exists) {
                candidates[key] = folderIntent(
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    pkg,
                    filesClass,
                )
            }
        }
        if (candidates.isEmpty()) {
            result.success(false)
            return
        }
        val targets = candidates.values.toList()
        val chooser = Intent.createChooser(targets.first(), null).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(grantFlags)
            clipData = ClipData.newRawUri("folder", docUri)
            if (targets.size > 1) {
                putExtra(
                    Intent.EXTRA_INITIAL_INTENTS,
                    targets.drop(1).toTypedArray(),
                )
            }
        }
        try {
            startActivity(chooser)
            result.success(true)
        } catch (_: Exception) {
            // No file manager accepted the folder; the Flutter layer opens the
            // built-in folder browser instead of silently doing nothing.
            result.success(false)
        }
    }

    private fun openUnknownSourcesSettings() {
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ),
            )
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Launch the system package installer directly with a FileProvider URI
     * (no disambiguation chooser for APKs). ODM must hold REQUEST_INSTALL_PACKAGES
     * and the user's "Install unknown apps" grant on Android 8+.
     */
    private fun launchInstaller(file: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            clipData = ClipData.newUri(contentResolver, file.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    override fun onResume() {
        super.onResume()
        // The user may come back from the "All files access" settings screen:
        // tell Flutter to re-read the storage state.
        channel?.invokeMethod("storageAccessChanged", null)

        // Came back from the "Install unknown apps" screen after the user
        // granted permission for the APK they tapped? Continue installing it.
        val pending = pendingApkPath
        if (pending != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.canRequestPackageInstalls()
        ) {
            pendingApkPath = null
            val file = File(pending)
            if (file.exists() && file.isFile) {
                try {
                    launchInstaller(file)
                } catch (_: Exception) {
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Share target (ACTION_SEND / ACTION_SEND_MULTIPLE, text/plain)
    // ------------------------------------------------------------------

    private fun collectShareIntent(intent: Intent?) {
        val texts = parseShareIntent(intent)
        if (texts.isEmpty()) return
        pendingShares.addAll(texts)
        // Ping Dart to drain via getPendingShares. If Dart isn't subscribed
        // yet (cold start) the text stays queued for its initial drain.
        shareChannel?.invokeMethod("onShareAvailable", null)
    }

    private fun parseShareIntent(intent: Intent?): List<String> {
        if (intent == null) return emptyList()
        val out = mutableListOf<String>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                if (!text.isNullOrBlank()) out.add(text)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = intent.getCharSequenceArrayListExtra(Intent.EXTRA_TEXT)
                if (list != null) {
                    for (item in list) {
                        val text = item?.toString()
                        if (!text.isNullOrBlank()) out.add(text)
                    }
                }
            }
            else -> return emptyList()
        }
        // Some apps attach the shared text as ClipData instead of EXTRA_TEXT.
        if (out.isEmpty()) {
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    val text = clip.getItemAt(i).text?.toString()
                    if (!text.isNullOrBlank()) out.add(text)
                }
            }
        }
        return out
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Cold start from the system share sheet.
        collectShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Warm share while ODM is already open.
        collectShareIntent(intent)
    }

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    private fun prefs() = getSharedPreferences("odm_storage", MODE_PRIVATE)

    /** Public Downloads/ODM — visible in the system Files app and Downloads. */
    private fun defaultDownloadDir(): File {
        val downloads =
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        return File(downloads, "ODM")
    }

    /** App-private fallback used until "All files access" is granted. */
    private fun fallbackDownloadDir(): File {
        val base = getExternalFilesDir(null) ?: filesDir
        return File(base, "ODM")
    }

    private fun hasStorageAccess(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return Environment.isExternalStorageManager()
        }
        return checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun configuredDir(): String? = prefs().getString(KEY_DIR, null)

    /**
     * The directory downloads should actually go to right now:
     * the user's chosen folder (or Downloads/ODM) when we have file access,
     * otherwise the app-private fallback so downloads still work.
     */
    private fun activeDownloadDir(): File {
        val custom = configuredDir()
        val target = if (!custom.isNullOrEmpty()) File(custom) else defaultDownloadDir()
        if (hasStorageAccess()) {
            if (!target.exists()) target.mkdirs()
            if (target.isDirectory && target.canWrite()) return target
        } else if (isAppPrivate(target)) {
            // A folder inside the app's own storage never needs the grant.
            if (!target.exists()) target.mkdirs()
            if (target.isDirectory && target.canWrite()) return target
        }
        val fallback = fallbackDownloadDir()
        if (!fallback.exists()) fallback.mkdirs()
        return fallback
    }

    private fun isAppPrivate(dir: File): Boolean {
        val appRoot = (getExternalFilesDir(null) ?: filesDir).absolutePath
        return dir.absolutePath.startsWith(appRoot)
    }

    private fun storageInfo(): Map<String, Any?> {
        val active = activeDownloadDir()
        val access = hasStorageAccess()
        val custom = !configuredDir().isNullOrEmpty()
        return mapOf(
            "downloadDir" to active.absolutePath,
            "defaultDir" to defaultDownloadDir().absolutePath,
            "fallbackDir" to fallbackDownloadDir().absolutePath,
            "hasAccess" to access,
            "usingFallback" to (active.absolutePath == fallbackDownloadDir().absolutePath),
            "isCustom" to (custom && active.absolutePath != fallbackDownloadDir().absolutePath),
        )
    }

    private fun openAllFilesAccessSettings() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName"),
                )
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
            }
            startActivity(intent)
        } catch (_: Exception) {
            // Some ROMs don't expose the per-app screen: open the global list.
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            } catch (_: Exception) {
            }
        }
    }

    // ------------------------------------------------------------------
    // Folder picker (Storage Access Framework)
    // ------------------------------------------------------------------

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.success(null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, REQ_PICK_DIR)
        } catch (_: Exception) {
            pendingPick = null
            result.error("unavailable", "تعذّر فتح منتقي المجلدات على الجهاز", null)
        }
    }

    // ------------------------------------------------------------------
    // Wallpaper image picker (copied into app storage)
    // ------------------------------------------------------------------

    private fun pickWallpaper(result: MethodChannel.Result) {
        if (pendingWallpaper != null) {
            result.success(null)
            return
        }
        pendingWallpaper = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, REQ_PICK_IMAGE)
        } catch (_: Exception) {
            pendingWallpaper = null
            result.error("unavailable", "تعذّر فتح منتقي الصور", null)
        }
    }

    /** Copy the picked image into filesDir/wallpapers and drop older copies. */
    private fun copyWallpaper(uri: Uri): String? {
        return try {
            val mime = contentResolver.getType(uri) ?: "image/jpeg"
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: "jpg"
            val dir = File(filesDir, "wallpapers")
            if (!dir.exists()) dir.mkdirs()
            val out = File(dir, "wallpaper_${System.currentTimeMillis()}.$ext")
            val input = contentResolver.openInputStream(uri) ?: return null
            input.use { inp ->
                out.outputStream().use { output -> inp.copyTo(output) }
            }
            dir.listFiles()?.forEach { f ->
                if (f.absolutePath != out.absolutePath) {
                    try {
                        f.delete()
                    } catch (_: Exception) {
                    }
                }
            }
            out.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_IMAGE) {
            val res = pendingWallpaper
            pendingWallpaper = null
            val uri = if (resultCode == RESULT_OK) data?.data else null
            if (res != null) {
                if (uri == null) res.success(null) else res.success(copyWallpaper(uri))
            }
            return
        }
        if (requestCode == REQ_PICK_DIR) {
            val res = pendingPick
            pendingPick = null
            if (resultCode == RESULT_OK && data?.data != null) {
                val uri = data.data!!
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                    )
                } catch (_: Exception) {
                }
                res?.success(treeUriToPath(uri))
            } else {
                res?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    /**
     * Turn a SAF tree URI (`content://…/tree/primary%3ADownload%2FODM`) into
     * a real filesystem path (`/storage/emulated/0/Download/ODM`). Returns
     * null for non-local providers (cloud drives etc.) — the engine needs a
     * real path.
     */
    private fun treeUriToPath(uri: Uri): String? {
        val docId = try {
            DocumentsContract.getTreeDocumentId(uri)
        } catch (_: Exception) {
            null
        } ?: return null
        val sep = docId.indexOf(':')
        if (sep <= 0) return null
        val volume = docId.substring(0, sep)
        val relative = docId.substring(sep + 1).trim('/')
        val base = if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        // Only local storage volumes are real paths we can write to.
        if (!File(base).exists()) return null
        return if (relative.isEmpty()) base else "$base/$relative"
    }

    companion object {
        private const val KEY_DIR = "download_dir"
        private const val REQ_PICK_DIR = 4711
        private const val REQ_PICK_IMAGE = 4712
        private const val REQ_NOTIFICATIONS = 4713
    }
}
