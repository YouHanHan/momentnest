package dev.momentnest.app

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.ZipFile
import javax.net.ssl.HttpsURLConnection

/** 更新连接独立选择公网网络，下载与安装均核验本应用身份和签名。 */
class AppUpdateChannels(private val app: MomentNestApplication) {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val verified = ConcurrentHashMap<String, VerifiedApk>()
    private val operationLock = Any()
    private var operation: Operation? = null
    private var progress: EventChannel.EventSink? = null

    private class Operation {
        val cancelled = AtomicBoolean(false)
        @Volatile var connection: HttpsURLConnection? = null
        val started = SystemClock.elapsedRealtime()
    }

    private data class Asset(
        val url: URL,
        val versionName: String,
        val versionCode: Long,
        val architecture: String,
        val channel: String,
    )

    private data class VerifiedApk(val path: String, val hash: String, val size: Long, val asset: Asset)
    private data class InstallRequest(val file: File)
    private class ForegroundRequiredException : IllegalStateException("请回到应用后继续安装更新。")

    /** 只向 Flutter 开放更新所需的有限接口。 */
    fun configure(engine: FlutterEngine) {
        EventChannel(engine.dartExecutor.binaryMessenger, "dev.momentnest/update_progress")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) { progress = events }
                override fun onCancel(arguments: Any?) { progress = null }
            })
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.momentnest/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "cancel" -> {
                        synchronized(operationLock) {
                            operation?.let { it.cancelled.set(true); it.connection?.disconnect() }
                        }
                        result.success(null)
                    }
                    "canInstall" -> result.success(app.packageManager.canRequestPackageInstalls())
                    "info" -> work(result) { installedInfo() }
                    "latest" -> work(result) { op -> latest(op) }
                    "download" -> work(result) { op ->
                        val url = call.argument<String>("url") ?: throw IllegalArgumentException("更新地址无效。")
                        val hash = call.argument<String>("sha256") ?: ""
                        val size = call.argument<Number>("size")?.toLong() ?: 0L
                        val version = call.argument<Number>("versionCode")?.toLong() ?: 0L
                        download(op, url, hash, size, version)
                    }
                    "install" -> work(result) { op ->
                        val path = call.argument<String>("path") ?: throw IllegalArgumentException("更新文件无效。")
                        val saved = verified[path] ?: throw IllegalArgumentException("请先下载并验证更新包。")
                        val file = safeFile(saved.path)
                        verifyFile(file, saved, op)
                        InstallRequest(file)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun work(result: MethodChannel.Result, action: (Operation) -> Any?) {
        val op = synchronized(operationLock) {
            if (operation != null) null else Operation().also { operation = it }
        }
        if (op == null) { result.error("UPDATE_BUSY", "更新操作正在进行，请稍后重试。", null); return }
        executor.execute {
            try {
                val value = action(op)
                checkActive(op)
                main.post {
                    try {
                        checkActive(op)
                        result.success(if (value is InstallRequest) openInstaller(value.file) else value)
                    } catch (error: Exception) { reportError(result, op, error) }
                    finally { synchronized(operationLock) { if (operation === op) operation = null } }
                }
            } catch (error: Exception) {
                main.post {
                    reportError(result, op, error)
                    synchronized(operationLock) { if (operation === op) operation = null }
                }
            }
        }
    }

    private fun reportError(result: MethodChannel.Result, op: Operation, error: Exception) {
        result.error(when {
            op.cancelled.get() -> "UPDATE_CANCELLED"
            error is ForegroundRequiredException -> "UPDATE_FOREGROUND_REQUIRED"
            else -> "APP_UPDATE"
        },
            if (op.cancelled.get()) "更新已取消。" else error.message ?: "更新操作失败，请稍后重试。", null)
    }

    private fun checkActive(op: Operation, timeout: Long = 15 * 60 * 1000L) {
        check(!op.cancelled.get()) { "更新已取消。" }
        check(SystemClock.elapsedRealtime() - op.started <= timeout) { "更新连接超时，请稍后重试。" }
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(): PackageInfo = app.packageManager.getPackageInfo(app.packageName, signatureFlags())

    private fun signatureFlags(): Int = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    private fun channel(info: PackageInfo): String = if ((info.applicationInfo?.flags ?: 0) and ApplicationInfo.FLAG_DEBUGGABLE != 0) "debug" else "release"

    private fun installedInfo(): Map<String, Any> {
        val info = packageInfo()
        return mapOf("versionName" to (info.versionName ?: ""), "versionCode" to versionCode(info),
            "architecture" to architecture(File(app.applicationInfo.sourceDir)), "channel" to channel(info),
            "canInstall" to app.packageManager.canRequestPackageInstalls())
    }

    /** 从 APK 中实际携带的 Flutter 库确定架构，不能用手机支持列表猜测安装包。 */
    private fun architecture(file: File): String {
        val abis = ZipFile(file).use { zip -> zip.entries().asSequence()
            .mapNotNull { Regex("^lib/(armeabi-v7a|arm64-v8a|x86_64)/libflutter\\.so$").matchEntire(it.name)?.groupValues?.get(1) }.toSet() }
        require(abis.isNotEmpty() && abis.any { it in Build.SUPPORTED_ABIS }) { "更新包架构不受当前设备支持。" }
        return if (abis.size > 1) "universal" else when (abis.single()) {
            "arm64-v8a" -> "arm64"
            "armeabi-v7a" -> "arm"
            else -> "x64"
        }
    }

    /** 仅接受本仓库对应架构、渠道的正式命名附件。 */
    private fun asset(url: String, expectedVersion: Long): Asset {
        val parsed = URL(url)
        require(parsed.protocol == "https" && parsed.host == "github.com" && (parsed.port == -1 || parsed.port == 443) &&
            parsed.userInfo == null && parsed.query == null && parsed.ref == null) { "只允许本项目的 GitHub 更新地址。" }
        val match = Regex("^/YouHanHan/momentnest/releases/download/[A-Za-z0-9][A-Za-z0-9._-]{0,79}/MomentNest-(\\d+\\.\\d+\\.\\d+)-build(\\d+)-(arm64|arm|x64|universal)-(release|debug)\\.apk$")
            .matchEntire(parsed.path) ?: throw IllegalArgumentException("更新附件地址不属于本项目。")
        val build = match.groupValues[2].toLongOrNull() ?: 0L
        val arch = match.groupValues[3]
        val offset = when (arch) { "arm" -> 1000L; "arm64" -> 2000L; "x64" -> 4000L; else -> 0L }
        val current = packageInfo()
        require(build in 1..Int.MAX_VALUE.toLong() && expectedVersion == build + offset && expectedVersion <= Int.MAX_VALUE &&
            expectedVersion > versionCode(current)) { "此更新包的版本无效或不高于当前版本。" }
        require(arch == architecture(File(app.applicationInfo.sourceDir)) && match.groupValues[4] == channel(current)) { "更新包架构或签名渠道与当前安装不同。" }
        return Asset(parsed, match.groupValues[1], expectedVersion, arch, match.groupValues[4])
    }

    /** 显式使用已联网的网络，不改变照片传输持有的进程级局域网绑定。 */
    private fun internetNetwork(): Network {
        val connectivity = app.getSystemService(ConnectivityManager::class.java)
        val active = connectivity.activeNetwork
        return connectivity.allNetworks.sortedBy { if (it == active) 0 else 1 }.firstOrNull {
            val capabilities = connectivity.getNetworkCapabilities(it)
            capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true &&
                capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        } ?: throw IOException("当前没有可访问互联网的网络，请联网后检查更新。")
    }

    private fun allowedRedirect(url: URL): Boolean = url.protocol == "https" && (url.port == -1 || url.port == 443) &&
        url.userInfo == null && url.ref == null && when (url.host) {
            "release-assets.githubusercontent.com", "objects.githubusercontent.com", "github-releases.githubusercontent.com" -> true
            "github.com" -> url.path.startsWith("/YouHanHan/momentnest/releases/download/")
            else -> false
        }

    private fun connect(op: Operation, start: URL, download: Boolean): HttpsURLConnection {
        val network = internetNetwork()
        var url = start
        repeat(6) { index ->
            checkActive(op)
            val connection = network.openConnection(url) as? HttpsURLConnection ?: throw IOException("更新需要 HTTPS 连接。")
            op.connection = connection
            checkActive(op)
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15000
            connection.readTimeout = 20000
            connection.setRequestProperty("User-Agent", "MomentNest-Android-Updater")
            connection.setRequestProperty("Accept", if (download) "application/octet-stream" else "application/vnd.github+json")
            connection.setRequestProperty("Accept-Encoding", "identity")
            try {
                val status = connection.responseCode
                if (status in listOf(301, 302, 303, 307, 308)) {
                    val location = connection.getHeaderField("Location") ?: throw IOException("更新下载地址跳转无效。")
                    val next = URL(url, location)
                    require(download && index < 5 && allowedRedirect(next)) { "更新下载跳转到不受信任的地址。" }
                    connection.disconnect()
                    op.connection = null
                    url = next
                } else {
                    check(status == 200) { when (status) {
                        403, 429 -> "更新服务暂时限流，请稍后重试。"
                        404 -> "暂未找到可用的更新版本。"
                        else -> "更新服务响应异常（$status），请稍后重试。"
                    } }
                    return connection
                }
            } catch (error: Exception) {
                connection.disconnect()
                op.connection = null
                throw error
            }
        }
        throw IOException("更新下载跳转次数过多。")
    }

    private fun latest(op: Operation): String {
        val connection = connect(op, URL("https://api.github.com/repos/YouHanHan/momentnest/releases/latest"), false)
        try {
            require(connection.contentLengthLong <= 2 * 1024 * 1024) { "更新信息过大。" }
            val output = ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer = ByteArray(32 * 1024)
                while (true) {
                    checkActive(op, 45000)
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(output.size() + count <= 2 * 1024 * 1024) { "更新信息过大。" }
                    output.write(buffer, 0, count)
                }
            }
            return output.toString(Charsets.UTF_8.name())
        } finally { connection.disconnect(); op.connection = null }
    }

    private fun updateDirectory(): File {
        val directory = File(app.cacheDir, "updates").canonicalFile
        require(directory.parentFile == app.cacheDir.canonicalFile) { "更新缓存目录无效。" }
        check(directory.isDirectory || directory.mkdir()) { "无法创建更新缓存目录。" }
        return directory
    }

    private fun safeFile(path: String): File {
        val file = File(path).canonicalFile
        require(file.parentFile == updateDirectory() && file.name.matches(Regex("update-[A-Za-z0-9-]+\\.apk")) && file.isFile) { "更新文件不在专用缓存中。" }
        return file
    }

    private fun emitProgress(received: Long, total: Long) { main.post { progress?.success(mapOf("received" to received, "total" to total)) } }

    private fun download(op: Operation, url: String, hash: String, size: Long, version: Long): String {
        require(hash.matches(Regex("[a-fA-F0-9]{64}")) && size in 1..512 * 1024 * 1024L) { "更新包校验信息无效。" }
        val target = asset(url, version)
        val file = File(updateDirectory(), "update-${UUID.randomUUID()}.apk")
        check(file.createNewFile()) { "无法创建更新缓存文件。" }
        var complete = false
        try {
            val connection = connect(op, target.url, true)
            try {
                require(connection.contentLengthLong < 0 || connection.contentLengthLong == size) { "更新包大小与发布记录不符。" }
                val digest = MessageDigest.getInstance("SHA-256")
                var received = 0L
                var lastProgress = 0L
                emitProgress(0, size)
                connection.inputStream.use { input -> file.outputStream().use { output ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        checkActive(op)
                        val count = input.read(buffer)
                        if (count < 0) break
                        received += count
                        require(received <= size) { "更新包超过预期大小。" }
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                        val now = SystemClock.elapsedRealtime()
                        if (now - lastProgress >= 200) { emitProgress(received, size); lastProgress = now }
                    }
                    output.fd.sync()
                } }
                require(received == size && digest.digest().hex().equals(hash, true)) { "更新包校验失败，请重新下载。" }
                emitProgress(size, size)
            } finally { connection.disconnect(); op.connection = null }
            val saved = VerifiedApk(file.canonicalPath, hash.lowercase(), size, target)
            verifyPackage(file, saved.asset)
            checkActive(op)
            verified[saved.path] = saved
            complete = true
            return saved.path
        } finally {
            // 只清理本次创建且尚未通过验证的更新缓存，不接触媒体或其他模块的文件。
            if (!complete && file.parentFile?.canonicalFile == updateDirectory()) file.delete()
        }
    }

    private fun verifyFile(file: File, saved: VerifiedApk, op: Operation) {
        require(file.length() == saved.size) { "更新文件已变化，请重新下载。" }
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                checkActive(op)
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        require(digest.digest().hex() == saved.hash) { "更新文件已变化，请重新下载。" }
        verifyPackage(file, saved.asset)
    }

    @Suppress("DEPRECATION")
    private fun signatures(info: PackageInfo): Set<String> {
        val values = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures
        return values?.map { MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).hex() }?.toSet() ?: emptySet()
    }

    @Suppress("DEPRECATION")
    private fun verifyPackage(file: File, asset: Asset) {
        val archive = app.packageManager.getPackageArchiveInfo(file.absolutePath, signatureFlags())
            ?: throw IllegalArgumentException("下载文件不是可安装的 APK。")
        val current = packageInfo()
        require(archive.packageName == app.packageName && archive.versionName == asset.versionName &&
            versionCode(archive) == asset.versionCode && versionCode(archive) > versionCode(current)) { "更新包身份或版本不符，已拒绝安装。" }
        val installedSignatures = signatures(current)
        require(installedSignatures.isNotEmpty() && signatures(archive) == installedSignatures && channel(archive) == channel(current)) { "更新包签名与当前应用不一致，已拒绝安装。" }
        require(architecture(file) == asset.architecture && asset.architecture == architecture(File(app.applicationInfo.sourceDir))) { "更新包架构与当前应用不一致。" }
    }

    /** 安装必须由当前前台界面打开系统确认，未知来源授权后由用户再次发起。 */
    private fun openInstaller(file: File): String {
        val activity = app.activity?.takeIf { it.taskForeground } ?: throw ForegroundRequiredException()
        if (!app.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${app.packageName}")))
            return "permissionRequired"
        }
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.updates", file)
        activity.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return "installerOpened"
    }

    private fun ByteArray.hex(): String = joinToString("") { "%02x".format(it.toInt() and 0xff) }
}
