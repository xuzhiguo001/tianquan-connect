package com.tianquan.connect

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * 线程安全的状态与日志事件总线：将 TianQuanVpnService 侧的状态与内核日志实时推送到 Flutter EventChannel
 */
object VpnEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val sinkRef = AtomicReference<EventChannel.EventSink?>(null)
    private val stopLatchRef = AtomicReference<CountDownLatch?>(null)
    val isVpnRunning = AtomicBoolean(false)

    fun attachSink(sink: EventChannel.EventSink?) {
        sinkRef.set(sink)
    }

    /**
     * 准备一个停止等待栅栏，供 MainActivity.stopVpn 等待内核彻底释放后再返回给 Flutter
     */
    fun prepareStopLatch(): CountDownLatch {
        val latch = CountDownLatch(1)
        stopLatchRef.set(latch)
        return latch
    }

    fun signalStopped() {
        stopLatchRef.getAndSet(null)?.countDown()
    }

    fun awaitStop(latch: CountDownLatch, timeoutMs: Long = 4000L): Boolean {
        return try {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            false
        }
    }

    fun emitStatus(state: String, error: String? = null) {
        if (state == "connected") {
            isVpnRunning.set(true)
        } else if (state == "disconnected" || state == "error") {
            isVpnRunning.set(false)
            signalStopped()
        }
        val payload = hashMapOf<String, Any?>(
            "type" to "status",
            "state" to state,
            "error" to error,
        )
        postToFlutter(payload)
    }

    fun emitLog(message: String) {
        val trimmed = message.trim()
        if (trimmed.isEmpty()) return
        val payload = hashMapOf<String, Any>(
            "type" to "log",
            "message" to trimmed,
        )
        postToFlutter(payload)
    }

    private fun postToFlutter(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                sinkRef.get()?.success(payload)
            } catch (_: Exception) {
                // EventSink 尚未就绪或已解绑时静默忽略
            }
        }
    }
}
