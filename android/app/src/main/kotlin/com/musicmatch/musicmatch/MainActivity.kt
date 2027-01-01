package com.musicmatch.musicmatch

import android.Manifest
import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.audiofx.AudioEffect
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CHANNEL_NAME = "musicmatch/downloads"
        private const val NATIVE_CHANNEL_NAME = "musicmatch/native"
        private const val EMBEDDED_CHANNEL_NAME = "musicmatch/embedded_transport"
        private const val NOTIF_CHANNEL_ID = "musicmatch_downloads_channel"
        private const val REQ_POST_NOTIFICATIONS = 1001
        private const val MIN_APK_BYTES = 100L * 1024L
    }

    private var pendingApkPath: String? = null
    private var pendingApkVersion: String? = null
    private var pendingSharedText: String? = null
    private var pendingShortcut: String? = null
    private var nativeChannel: MethodChannel? = null
    private var embeddedRunning: Boolean = false
    private var embeddedLink: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        captureIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIncomingIntent(intent)
    }

    private fun captureIncomingIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            val shared = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            if (!shared.isNullOrEmpty()) {
                pendingSharedText = shared
                nativeChannel?.invokeMethod("onSharedText", shared)
            }
        }
        val shortcut = intent.getStringExtra("mm_shortcut")?.trim()
        if (!shortcut.isNullOrEmpty()) {
            pendingShortcut = shortcut
            nativeChannel?.invokeMethod("onShortcut", shortcut)
        }
    }

    override fun onResume() {
        super.onResume()
        val path = pendingApkPath ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && packageManager.canRequestPackageInstalls()) {
            val version = pendingApkVersion
            pendingApkPath = null
            pendingApkVersion = null
            try {
                installApkFile(File(path), version)
            } catch (_: Exception) {
                // Пользователь сможет повторить установку кнопкой в диалоге
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureNotificationChannel()
        requestNotificationPermissionIfNeeded()

        val nChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NATIVE_CHANNEL_NAME)
        nativeChannel = nChannel
        nChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedText" -> {
                    val value = pendingSharedText
                    pendingSharedText = null
                    result.success(value)
                }
                "getInitialShortcut" -> {
                    val value = pendingShortcut
                    pendingShortcut = null
                    result.success(value)
                }
                "openSystemEqualizer" -> {
                    val sessionId = call.argument<Int>("audioSessionId") ?: 0
                    try {
                        val eqIntent = Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL).apply {
                            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId)
                            putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                            putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
                        }
                        if (eqIntent.resolveActivity(packageManager) != null) {
                            startActivity(eqIntent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.error("EQ_FAILED", e.message, null)
                    }
                }
                "isUnmeteredNetwork" -> {
                    try {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        val network = cm.activeNetwork
                        val caps = if (network != null) cm.getNetworkCapabilities(network) else null
                        val unmetered = caps != null &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                        result.success(unmetered)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EMBEDDED_CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val link = call.argument<String>("link")?.trim()
                        val socksPort = call.argument<Int>("socksPort") ?: 10808
                        if (link.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Missing config link", null)
                            return@setMethodCallHandler
                        }
                        val httpPort = call.argument<Int>("httpPort") ?: 10809
                        val err = XrayCoreManager.start(this, link, socksPort, httpPort)
                        if (err != null) {
                            result.error("CORE_ERROR", err, null)
                            return@setMethodCallHandler
                        }
                        setNativeProxy(httpPort)
                        embeddedLink = link
                        embeddedRunning = true
                        result.success(mapOf("running" to true, "socksPort" to socksPort, "httpPort" to httpPort))
                    }
                    "stop" -> {
                        XrayCoreManager.stop()
                        clearNativeProxy()
                        embeddedRunning = false
                        embeddedLink = null
                        result.success(true)
                    }
                    "isRunning" -> {
                        result.success(embeddedRunning)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureNotificationPermission" -> {
                        requestNotificationPermissionIfNeeded()
                        result.success(true)
                    }

                    "showDownloadProgress" -> {
                        val notifId = call.argument<Int>("id") ?: 100
                        val title = call.argument<String>("title") ?: "Трек"
                        val progress = call.argument<Int>("progress") ?: 0
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: true
                        showProgressNotification(notifId, title, progress, indeterminate)
                        result.success(true)
                    }

                    "showDownloadError" -> {
                        val notifId = call.argument<Int>("id") ?: 100
                        val title = call.argument<String>("title") ?: "Трек"
                        val errorText = call.argument<String>("error") ?: "Не удалось скачать файл"
                        showErrorNotification(notifId, title, errorText)
                        result.success(true)
                    }

                    "saveToDownloads" -> {
                        val notifId = call.argument<Int>("id") ?: 100
                        val srcPath = call.argument<String>("path")
                        val filename = call.argument<String>("filename") ?: "track.m4a"
                        val mimeType = call.argument<String>("mimeType") ?: "audio/mp4"
                        if (srcPath.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Missing path", null)
                            return@setMethodCallHandler
                        }
                        val srcFile = File(srcPath)
                        if (!isAllowedLocalFile(srcFile)) {
                            result.error("INVALID_PATH", "Путь вне директории приложения", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val (savedPath, contentUri) = saveFileToPublicDownloads(srcFile, filename, mimeType)
                                runOnUiThread {
                                    showCompletedNotification(notifId, filename, mimeType, contentUri)
                                    result.success(savedPath)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    showErrorNotification(notifId, filename, e.message ?: "Ошибка сохранения")
                                    result.error("SAVE_FAILED", e.message, null)
                                }
                            }
                        }.start()
                    }

                    "installApk" -> {
                        val apkPath = call.argument<String>("path")
                        val expectedVersion = call.argument<String>("expectedVersion")
                        if (apkPath.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Missing apk path", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(apkPath)
                        if (!isAllowedLocalFile(apkFile)) {
                            result.error("INVALID_PATH", "Недопустимый путь к APK", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val status = installApkFile(apkFile, expectedVersion)
                            result.success(status)
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message ?: "Ошибка установки APK", null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_POST_NOTIFICATIONS)
            }
        }
    }

    private fun canPostNotifications(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(NOTIF_CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    NOTIF_CHANNEL_ID,
                    "Скачивание музыки",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = "Уведомления о загрузке треков в папку Download/MusicMatch"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(channel)
            }
        }
    }

    private fun notificationBuilder(): Notification.Builder {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIF_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
    }

    private fun showProgressNotification(notifId: Int, filename: String, progress: Int, indeterminate: Boolean) {
        if (!canPostNotifications()) return
        ensureNotificationChannel()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val pctText = if (indeterminate) "Загрузка..." else "$progress%"
        val builder = notificationBuilder()
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Скачивание в MusicMatch")
            .setContentText("$filename • $pctText")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, progress.coerceIn(0, 100), indeterminate)
        nm.notify(notifId, builder.build())
    }

    private fun showCompletedNotification(notifId: Int, filename: String, mimeType: String, contentUri: Uri?) {
        if (!canPostNotifications()) return
        ensureNotificationChannel()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val openIntent = if (contentUri != null) {
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }

        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, notifId, openIntent, flags)

        val builder = notificationBuilder()
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Трек скачан")
            .setContentText("$filename → Download/MusicMatch")
            .setOngoing(false)
            .setAutoCancel(true)
            .setProgress(0, 0, false)
            .setContentIntent(pendingIntent)
        nm.notify(notifId, builder.build())
    }

    private fun showErrorNotification(notifId: Int, filename: String, errorText: String) {
        if (!canPostNotifications()) return
        ensureNotificationChannel()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder = notificationBuilder()
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .setContentTitle("Ошибка скачивания")
            .setContentText("$filename: $errorText")
            .setOngoing(false)
            .setAutoCancel(true)
            .setProgress(0, 0, false)
        nm.notify(notifId, builder.build())
    }

    private fun saveFileToPublicDownloads(src: File, filename: String, mimeType: String): Pair<String, Uri?> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, filename)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/MusicMatch")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert returned null")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(src).use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("Cannot open MediaStore output stream")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            return Pair("Download/MusicMatch/$filename", uri)
        } else {
            @Suppress("DEPRECATION")
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "MusicMatch"
            )
            if (!dir.exists()) dir.mkdirs()
            val dest = File(dir, filename)
            src.copyTo(dest, overwrite = true)
            return Pair(dest.absolutePath, null)
        }
    }

    private fun isAllowedLocalFile(file: File): Boolean {
        return try {
            val target = file.canonicalPath
            val allowedRoots = listOf(cacheDir.canonicalPath, filesDir.canonicalPath)
            allowedRoots.any { root -> target == root || target.startsWith("$root${File.separator}") }
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun versionCodeOf(info: android.content.pm.PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
    }

    private fun installApkFile(apkFile: File, expectedVersion: String? = null): String {
        if (!apkFile.exists()) {
            throw IllegalStateException("Файл обновления не найден")
        }
        if (apkFile.length() < MIN_APK_BYTES) {
            throw IllegalStateException("Файл обновления повреждён или скачан не полностью")
        }
        // Проверяем, что APK читается системой как установочный пакет,
        // и что это обновление нашего приложения, а не битый/чужой файл.
        val archiveInfo = packageManager.getPackageArchiveInfo(apkFile.absolutePath, 0)
            ?: throw IllegalStateException("Файл обновления повреждён: установочный пакет не читается")
        if (archiveInfo.packageName != packageName) {
            throw IllegalStateException("Файл обновления относится к другому приложению")
        }
        val archiveVersionName = archiveInfo.versionName ?: ""
        if (!expectedVersion.isNullOrEmpty() && archiveVersionName != expectedVersion) {
            val found = if (archiveVersionName.isEmpty()) "без версии" else archiveVersionName
            throw IllegalStateException("Скачанный файл не соответствует версии $expectedVersion (найден $found)")
        }
        val archiveCode = versionCodeOf(archiveInfo)
        val installedCode = try {
            versionCodeOf(packageManager.getPackageInfo(packageName, 0))
        } catch (_: Exception) {
            0L
        }
        if (archiveCode < installedCode) {
            throw IllegalStateException("Скачанная версия старее установленной")
        }
        if (archiveCode == installedCode) {
            throw IllegalStateException("Эта версия уже установлена")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            pendingApkPath = apkFile.absolutePath
            pendingApkVersion = expectedVersion
            val permIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                data = Uri.parse("package:$packageName")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(permIntent)
            return "needs_permission"
        }

        val apkUri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
        } else {
            Uri.fromFile(apkFile)
        }

        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(installIntent)
        return "launched"
    }
    private var defaultProxySelector: java.net.ProxySelector? = null

    private fun setNativeProxy(httpPort: Int) {
        if (defaultProxySelector == null) {
            defaultProxySelector = java.net.ProxySelector.getDefault()
        }
        val proxy = java.net.Proxy(
            java.net.Proxy.Type.HTTP,
            java.net.InetSocketAddress("127.0.0.1", httpPort)
        )
        java.net.ProxySelector.setDefault(object : java.net.ProxySelector() {
            override fun select(uri: java.net.URI?): List<java.net.Proxy> {
                val host = uri?.host?.lowercase() ?: ""
                if (host == "127.0.0.1" || host == "localhost" || host == "::1") {
                    return listOf(java.net.Proxy.NO_PROXY)
                }
                return listOf(proxy)
            }
            override fun connectFailed(
                uri: java.net.URI?,
                sa: java.net.SocketAddress?,
                ioe: java.io.IOException?
            ) {
                defaultProxySelector?.connectFailed(uri, sa, ioe)
            }
        })
        System.setProperty("http.proxyHost", "127.0.0.1")
        System.setProperty("http.proxyPort", httpPort.toString())
        System.setProperty("https.proxyHost", "127.0.0.1")
        System.setProperty("https.proxyPort", httpPort.toString())
    }

    private fun clearNativeProxy() {
        defaultProxySelector?.let { java.net.ProxySelector.setDefault(it) }
        System.clearProperty("http.proxyHost")
        System.clearProperty("http.proxyPort")
        System.clearProperty("https.proxyHost")
        System.clearProperty("https.proxyPort")
    }
}