package com.tianquan.connect

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 「天泉连接」Android 主入口：向 Flutter 暴露 MethodChannel 与 EventChannel
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val METHOD_CHANNEL = "com.tianquan.connect/vpn"
        private const val EVENT_CHANNEL = "com.tianquan.connect/vpn_events"
        private const val REQ_VPN_PERMISSION = 2026
    }

    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingConfigJson: String? = null
    private var pendingWorkingDir: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    VpnEventBus.attachSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    VpnEventBus.attachSink(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startVpn" -> {
                val configJson = call.argument<String>("configJson")
                val workingDir = call.argument<String>("workingDir")
                if (configJson.isNullOrBlank()) {
                    result.error("INVALID_CONFIG", "核心配置为空", null)
                    return
                }
                requestPermissionAndStartVpn(configJson, workingDir, result)
            }
            "stopVpn" -> {
                if (!VpnEventBus.isVpnRunning.get()) {
                    result.success(true)
                    return
                }
                val latch = VpnEventBus.prepareStopLatch()
                val stopIntent = Intent(this, TianQuanVpnService::class.java).apply {
                    action = TianQuanVpnService.ACTION_STOP
                }
                startService(stopIntent)
                // 在后台线程等待内核真正关闭并释放资源后再回调 Flutter，避免重连竞态
                Thread {
                    VpnEventBus.awaitStop(latch, 4000L)
                    runOnUiThread {
                        result.success(true)
                    }
                }.start()
            }
            "isVpnRunning" -> {
                result.success(VpnEventBus.isVpnRunning.get())
            }
            "getInstalledApps" -> {
                result.success(queryInstalledApps())
            }
            else -> result.notImplemented()
        }
    }

    private fun requestPermissionAndStartVpn(
        configJson: String,
        workingDir: String?,
        result: MethodChannel.Result,
    ) {
        val prepareIntent = VpnService.prepare(this)
        if (prepareIntent != null) {
            pendingStartResult = result
            pendingConfigJson = configJson
            pendingWorkingDir = workingDir
            @Suppress("DEPRECATION")
            startActivityForResult(prepareIntent, REQ_VPN_PERMISSION)
            return
        }
        launchVpnService(configJson, workingDir)
        result.success(true)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VPN_PERMISSION) {
            val callback = pendingStartResult
            val config = pendingConfigJson
            val workDir = pendingWorkingDir
            pendingStartResult = null
            pendingConfigJson = null
            pendingWorkingDir = null

            if (resultCode == Activity.RESULT_OK && !config.isNullOrBlank()) {
                launchVpnService(config, workDir)
                callback?.success(true)
            } else {
                callback?.success(false)
            }
        }
    }

    private fun launchVpnService(configJson: String, workingDir: String?) {
        val intent = Intent(this, TianQuanVpnService::class.java).apply {
            action = TianQuanVpnService.ACTION_START
            putExtra(TianQuanVpnService.EXTRA_CONFIG_JSON, configJson)
            if (!workingDir.isNullOrBlank()) {
                putExtra(TianQuanVpnService.EXTRA_WORKING_DIR, workingDir)
            }
        }
        ContextCompat.startForegroundService(this, intent)
    }

    /**
     * 查询已安装可启动应用（供「分应用绕过」界面筛选排除国内办公与银行 App）
     */
    private fun queryInstalledApps(): List<Map<String, Any>> {
        val pm = packageManager
        val installed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledApplications(0)
        }

        val items = mutableListOf<Map<String, Any>>()
        for (app in installed) {
            if (app.packageName == packageName) continue
            val isSystem = (app.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            // 过滤无桌面入口的纯后台系统组件，仅保留用户应用与可启动应用
            if (isSystem && pm.getLaunchIntentForPackage(app.packageName) == null) {
                continue
            }
            val label = try {
                pm.getApplicationLabel(app).toString().trim()
            } catch (_: Exception) {
                app.packageName
            }
            items.add(
                hashMapOf(
                    "packageName" to app.packageName,
                    "appName" to (if (label.isEmpty()) app.packageName else label),
                    "isSystemApp" to isSystem,
                ),
            )
        }

        items.sortBy { (it["appName"] as String).lowercase() }
        return items
    }
}
