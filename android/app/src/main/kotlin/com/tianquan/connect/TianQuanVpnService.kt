package com.tianquan.connect

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.IpPrefix
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File
import java.net.InetAddress
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * 「天泉连接」Android 原生 VPN 前台服务，桥接 sing-box v1.14.9 libbox 核心
 */
class TianQuanVpnService : VpnService(), CommandServerHandler {

    companion object {
        private const val TAG = "TianQuanVpnService"
        const val ACTION_START = "com.tianquan.connect.ACTION_START"
        const val ACTION_STOP = "com.tianquan.connect.ACTION_STOP"
        const val EXTRA_CONFIG_JSON = "configJson"
        const val EXTRA_WORKING_DIR = "workingDir"

        private const val NOTIFICATION_CHANNEL_ID = "tianquan_vpn_channel"
        private const val NOTIFICATION_ID = 1001

        private val libboxInitialized = AtomicBoolean(false)
    }

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    // 严格串行化所有启动/停止操作，彻底杜绝并发启停导致的端口或文件锁竞争
    private val coreMutex = Mutex()
    private val sessionGen = AtomicLong(0L)

    private lateinit var platformInterface: AndroidPlatformInterface

    @Volatile
    private var commandServer: CommandServer? = null

    @Volatile
    private var tunPfd: ParcelFileDescriptor? = null

    override fun onCreate() {
        super.onCreate()
        platformInterface = AndroidPlatformInterface(this)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                val targetGen = sessionGen.incrementAndGet()
                stopVpnInternal(targetGen)
                return START_NOT_STICKY
            }
            ACTION_START -> {
                val configJson = intent.getStringExtra(EXTRA_CONFIG_JSON)
                val workingDir = intent.getStringExtra(EXTRA_WORKING_DIR)
                    ?: File(filesDir, "TianQuanConnect").absolutePath

                if (configJson.isNullOrBlank()) {
                    VpnEventBus.emitStatus("error", "核心配置为空，无法启动 VPN")
                    stopSelf()
                    return START_NOT_STICKY
                }

                val targetGen = sessionGen.incrementAndGet()
                startForegroundWithNotification("正在建立天泉加密隧道...")
                serviceScope.launch {
                    startCore(configJson, workingDir, targetGen)
                }
                return START_STICKY
            }
            else -> return START_NOT_STICKY
        }
    }

    private fun ensureLibboxSetup(workingDir: String) {
        if (libboxInitialized.compareAndSet(false, true)) {
            val baseDir = File(filesDir, "TianQuanConnect").apply { mkdirs() }
            val workDir = File(workingDir).apply { mkdirs() }
            val tempDir = File(cacheDir, "tianquan_tmp").apply { mkdirs() }

            val options = SetupOptions().apply {
                basePath = baseDir.absolutePath
                workingPath = workDir.absolutePath
                tempPath = tempDir.absolutePath
                fixAndroidStack = true
                logMaxLines = 300L
                debug = false
                crashReportSource = "android"
            }
            Libbox.setup(options)
        }
    }

    private suspend fun startCore(configJson: String, workingDir: String, targetGen: Long) {
        coreMutex.withLock {
            // 若排队期间已有更新的启停指令到来，直接放弃过期的启动请求
            if (sessionGen.get() != targetGen) {
                return
            }
            try {
                stopCoreOnly()
                ensureLibboxSetup(workingDir)

                // 清理历史残留的 cache.db，避免旧版本升级后遗留锁文件
                runCatching { File(workingDir, "cache.db").delete() }

                VpnEventBus.emitLog("正在初始化 sing-box v1.14.9 Android 核心...")
                val server = Libbox.newCommandServer(this, platformInterface)
                server.start()
                commandServer = server

                val overrideOptions = OverrideOptions().apply {
                    autoRedirect = false
                }
                server.startOrReloadService(configJson, overrideOptions)

                if (sessionGen.get() != targetGen) {
                    stopCoreOnly()
                    return
                }

                updateNotification("天泉加密保护中")
                VpnEventBus.emitLog("天泉连接 Android VPN 隧道已建立")
                VpnEventBus.emitStatus("connected")
            } catch (e: Exception) {
                Log.e(TAG, "startCore failed", e)
                val errMsg = e.message ?: "启动 Android 核心失败"
                VpnEventBus.emitLog("Android 核心启动失败：$errMsg")
                stopCoreOnly()
                if (sessionGen.get() == targetGen) {
                    VpnEventBus.emitStatus("error", errMsg)
                    stopForegroundCompat()
                    stopSelf()
                }
            }
        }
    }

    /**
     * 由 libbox PlatformInterface.openTun 回调：按 sing-box 参数创建 Android TUN 虚拟网卡
     */
    fun openTunInternal(options: TunOptions): Int {
        if (prepare(this) != null) {
            error("缺少 Android 系统 VPN 授权")
        }

        val builder = Builder()
            .setSession("天泉连接")
            .setMtu(options.mtu)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        val inet4Addr = options.inet4Address
        while (inet4Addr.hasNext()) {
            val prefix = inet4Addr.next()
            builder.addAddress(prefix.address(), prefix.prefix())
        }

        val inet6Addr = options.inet6Address
        while (inet6Addr.hasNext()) {
            val prefix = inet6Addr.next()
            builder.addAddress(prefix.address(), prefix.prefix())
        }

        if (options.autoRoute) {
            if (options.dnsMode.value != Libbox.DNSModeDisabled) {
                val dnsServers = options.dnsServerAddress
                while (dnsServers.hasNext()) {
                    builder.addDnsServer(dnsServers.next())
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val v4Routes = options.inet4RouteAddress
                if (v4Routes.hasNext()) {
                    while (v4Routes.hasNext()) {
                        val p = v4Routes.next()
                        builder.addRoute(IpPrefix(InetAddress.getByName(p.address()), p.prefix()))
                    }
                } else if (options.inet4Address.hasNext()) {
                    builder.addRoute("0.0.0.0", 0)
                }

                val v6Routes = options.inet6RouteAddress
                if (v6Routes.hasNext()) {
                    while (v6Routes.hasNext()) {
                        val p = v6Routes.next()
                        builder.addRoute(IpPrefix(InetAddress.getByName(p.address()), p.prefix()))
                    }
                } else if (options.inet6Address.hasNext()) {
                    builder.addRoute("::", 0)
                }

                val v4Exclude = options.inet4RouteExcludeAddress
                while (v4Exclude.hasNext()) {
                    val p = v4Exclude.next()
                    builder.excludeRoute(IpPrefix(InetAddress.getByName(p.address()), p.prefix()))
                }

                val v6Exclude = options.inet6RouteExcludeAddress
                while (v6Exclude.hasNext()) {
                    val p = v6Exclude.next()
                    builder.excludeRoute(IpPrefix(InetAddress.getByName(p.address()), p.prefix()))
                }
            } else {
                val v4Range = options.inet4RouteRange
                while (v4Range.hasNext()) {
                    val p = v4Range.next()
                    builder.addRoute(p.address(), p.prefix())
                }
                val v6Range = options.inet6RouteRange
                while (v6Range.hasNext()) {
                    val p = v6Range.next()
                    builder.addRoute(p.address(), p.prefix())
                }
            }

            val includePackages = options.includePackage
            while (includePackages.hasNext()) {
                val pkg = includePackages.next()
                try {
                    builder.addAllowedApplication(pkg)
                } catch (_: PackageManager.NameNotFoundException) {
                }
            }

            val excludePackages = options.excludePackage
            while (excludePackages.hasNext()) {
                val pkg = excludePackages.next()
                try {
                    builder.addDisallowedApplication(pkg)
                } catch (_: PackageManager.NameNotFoundException) {
                }
            }
        }

        val pfd = builder.establish()
            ?: error("建立 Android TUN 虚拟网卡失败（授权可能已撤销）")
        tunPfd = pfd
        VpnEventBus.emitLog("TUN 网卡已建立（MTU=${options.mtu}，FD=${pfd.fd}）")
        return pfd.fd
    }

    private fun stopCoreOnly() {
        val srv = commandServer
        commandServer = null
        if (srv != null) {
            try {
                srv.closeService()
            } catch (_: Exception) {
            }
            try {
                srv.close()
            } catch (_: Exception) {
            }
        }

        val pfd = tunPfd
        tunPfd = null
        if (pfd != null) {
            try {
                pfd.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun stopVpnInternal(targetGen: Long) {
        serviceScope.launch {
            coreMutex.withLock {
                VpnEventBus.emitLog("正在停止天泉连接 Android VPN 服务...")
                stopCoreOnly()
                VpnEventBus.emitStatus("disconnected")
                // 仅当期间没有新启动请求到来时才关闭前台服务
                if (sessionGen.get() == targetGen) {
                    stopForegroundCompat()
                    stopSelf()
                }
            }
        }
    }

    override fun onRevoke() {
        VpnEventBus.emitLog("系统撤销了 VPN 权限，已自动安全断开")
        val targetGen = sessionGen.incrementAndGet()
        stopVpnInternal(targetGen)
        super.onRevoke()
    }

    override fun onDestroy() {
        sessionGen.incrementAndGet()
        stopCoreOnly()
        VpnEventBus.emitStatus("disconnected")
        serviceScope.cancel()
        super.onDestroy()
    }

    // --- CommandServerHandler 接口实现（严格对齐 sing-box v1.14.9） ---

    override fun serviceStop() {
        val targetGen = sessionGen.incrementAndGet()
        stopVpnInternal(targetGen)
    }

    override fun serviceReload() {
        // 重载由 Flutter 侧统一重建配置下发
    }

    override fun getSystemProxyStatus(): SystemProxyStatus {
        return SystemProxyStatus().apply {
            available = false
            enabled = false
        }
    }

    override fun setSystemProxyEnabled(enabled: Boolean) {}

    override fun triggerNativeCrash() {}

    override fun writeDebugMessage(message: String?) {
        if (!message.isNullOrBlank()) {
            VpnEventBus.emitLog(message)
        }
    }

    override fun connectSSHAgent(): Int {
        throw UnsupportedOperationException("SSH agent not supported")
    }

    // --- 前台通知栏管理（「天泉连接」） ---

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                "天泉连接安全隧道",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "保持天泉连接后台加密通道稳定运行"
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(contentText: String): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = Intent(this, TianQuanVpnService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, NOTIFICATION_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_vpn_notification)
            .setContentTitle("天泉连接")
            .setContentText(contentText)
            .setOngoing(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(openPending)
            .addAction(0, "断开连接", stopPending)
            .build()
    }

    private fun startForegroundWithNotification(contentText: String) {
        val notification = buildNotification(contentText)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(contentText: String) {
        val nm = getSystemService(NotificationManager::class.java)
        nm?.notify(NOTIFICATION_ID, buildNotification(contentText))
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
    }
}
