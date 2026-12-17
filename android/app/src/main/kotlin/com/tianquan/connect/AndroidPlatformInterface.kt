package com.tianquan.connect

import android.annotation.SuppressLint
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Process
import android.system.OsConstants
import android.util.Log
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.ExchangeContext
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.InterfaceAddress
import java.net.NetworkInterface
import io.nekohasekai.libbox.NetworkInterface as LibboxNetworkInterface

/**
 * sing-box v1.14.9 libbox.PlatformInterface 的完整 Android 原生实现
 */
class AndroidPlatformInterface(
    private val service: TianQuanVpnService,
) : PlatformInterface {

    companion object {
        private const val TAG = "TianQuanPlatform"
    }

    private val connectivityManager: ConnectivityManager by lazy {
        service.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    }

    private var defaultNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var activeListener: InterfaceUpdateListener? = null
    private var monitorThread: android.os.HandlerThread? = null

    private val localDns = object : LocalDNSTransport {
        override fun raw(): Boolean = false

        override fun lookup(ctx: ExchangeContext?, network: String?, domain: String?) {
            if (ctx == null || domain.isNullOrBlank()) return
            try {
                val addresses = InetAddress.getAllByName(domain).filter { addr ->
                    when (network) {
                        "ip4" -> addr is Inet4Address
                        "ip6" -> addr is Inet6Address
                        else -> true
                    }
                }
                if (addresses.isEmpty()) {
                    ctx.errorCode(3) // NXDOMAIN
                } else {
                    ctx.success(addresses.mapNotNull { it.hostAddress }.joinToString("\n"))
                }
            } catch (e: Exception) {
                Log.w(TAG, "local dns lookup failed for $domain: ${e.message}")
                ctx.errorCode(2) // SERVFAIL
            }
        }

        override fun exchange(ctx: ExchangeContext?, message: ByteArray?) {
            throw UnsupportedOperationException("raw local DNS exchange not used")
        }
    }

    override fun localDNSTransport(): LocalDNSTransport = localDns

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        service.protect(fd)
    }

    override fun openTun(options: TunOptions?): Int {
        requireNotNull(options) { "TunOptions cannot be null" }
        return service.openTunInternal(options)
    }

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String?,
        sourcePort: Int,
        destinationAddress: String?,
        destinationPort: Int,
    ): ConnectionOwner {
        val src = sourceAddress ?: ""
        val dst = destinationAddress ?: ""
        val owner = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val uid = connectivityManager.getConnectionOwnerUid(
                ipProtocol,
                InetSocketAddress(src, sourcePort),
                InetSocketAddress(dst, destinationPort),
            )
            if (uid == Process.INVALID_UID) {
                error("android: connection owner not found")
            }
            ConnectionOwner().apply { userId = uid }
        } else {
            Libbox.findConnectionOwner(ipProtocol, src, sourcePort, dst, destinationPort)
        }
        val packages = service.packageManager.getPackagesForUid(owner.userId)?.toList().orEmpty()
        owner.userName = packages.firstOrNull() ?: ""
        owner.setAndroidPackageNames(SimpleStringIterator(packages))
        return owner
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener?) {
        closeDefaultInterfaceMonitor(null)
        activeListener = listener
        if (listener == null) return

        val thread = android.os.HandlerThread("tq-net-monitor").apply { start() }
        monitorThread = thread
        val handler = android.os.Handler(thread.looper)

        // 先在后台线程探测当前物理出口网络（严格排除 VPN 自身接口）
        handler.post {
            val active = connectivityManager.activeNetwork
            if (active != null && isPhysicalNetwork(active)) {
                reportDefaultNetwork(active, listener)
            } else {
                val physical = connectivityManager.allNetworks.firstOrNull { isPhysicalNetwork(it) }
                if (physical != null) {
                    reportDefaultNetwork(physical, listener)
                }
            }
        }

        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (isPhysicalNetwork(network)) {
                    activeListener?.let { reportDefaultNetwork(network, it) }
                }
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                if (networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) {
                    activeListener?.let { reportDefaultNetwork(network, it) }
                }
            }

            override fun onLost(network: Network) {
                val fallback = connectivityManager.allNetworks.firstOrNull {
                    it != network && isPhysicalNetwork(it)
                }
                activeListener?.let { reportDefaultNetwork(fallback, it) }
            }
        }
        defaultNetworkCallback = callback
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                connectivityManager.registerBestMatchingNetworkCallback(
                    request,
                    callback,
                    handler,
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                connectivityManager.requestNetwork(request, callback, handler)
            } else {
                connectivityManager.registerNetworkCallback(request, callback)
            }
        } catch (e: Exception) {
            Log.w(TAG, "registerDefaultNetworkCallback fallback: ${e.message}")
            try {
                connectivityManager.registerNetworkCallback(request, callback)
            } catch (_: Exception) {
            }
        }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener?) {
        activeListener = null
        val cb = defaultNetworkCallback
        defaultNetworkCallback = null
        if (cb != null) {
            try {
                connectivityManager.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        monitorThread?.quitSafely()
        monitorThread = null
    }

    private fun isPhysicalNetwork(network: Network): Boolean {
        val caps = connectivityManager.getNetworkCapabilities(network) ?: return false
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return false
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) return false
        val ifName = connectivityManager.getLinkProperties(network)?.interfaceName ?: return false
        return !ifName.startsWith("tun")
    }

    private fun reportDefaultNetwork(network: Network?, listener: InterfaceUpdateListener) {
        if (network == null) {
            listener.updateDefaultInterface("", -1, false, false)
            return
        }
        for (attempt in 0 until 10) {
            val linkProperties = connectivityManager.getLinkProperties(network)
            val capabilities = connectivityManager.getNetworkCapabilities(network)
            val ifName = linkProperties?.interfaceName
            if (linkProperties == null || capabilities == null || ifName.isNullOrBlank()) {
                try {
                    Thread.sleep(100)
                } catch (_: InterruptedException) {
                    return
                }
                continue
            }
            if (!capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                ifName.startsWith("tun")
            ) {
                return
            }
            val ifIndex = try {
                NetworkInterface.getByName(ifName)?.index ?: -1
            } catch (_: Exception) {
                -1
            }
            if (ifIndex < 0) {
                try {
                    Thread.sleep(100)
                } catch (_: InterruptedException) {
                    return
                }
                continue
            }
            val isExpensive = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            listener.updateDefaultInterface(ifName, ifIndex, isExpensive, false)
            VpnEventBus.emitLog("默认物理出口网卡：$ifName (index=$ifIndex)")
            return
        }
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        val networks = connectivityManager.allNetworks
        val sysInterfaces = try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        } catch (_: Exception) {
            emptyList()
        }
        val result = mutableListOf<LibboxNetworkInterface>()

        for (network in networks) {
            val linkProperties = connectivityManager.getLinkProperties(network) ?: continue
            val capabilities = connectivityManager.getNetworkCapabilities(network) ?: continue
            val ifName = linkProperties.interfaceName ?: continue
            val netIf = sysInterfaces.find { it.name == ifName } ?: continue

            val boxIf = LibboxNetworkInterface().apply {
                name = ifName
                index = netIf.index
                runCatching { mtu = netIf.mtu }
                dnsServer = SimpleStringIterator(
                    linkProperties.dnsServers.mapNotNull { it.hostAddress },
                )
                gateway = SimpleStringIterator(
                    linkProperties.routes
                        .filter { it.destination.prefixLength == 0 }
                        .mapNotNull { it.gateway }
                        .filterNot { it.isAnyLocalAddress }
                        .mapNotNull { it.hostAddress },
                )
                type = when {
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
                    else -> Libbox.InterfaceTypeOther
                }
                val cidrAddresses = netIf.interfaceAddresses
                    .map { it.toCidrPrefix() }
                    .ifEmpty {
                        linkProperties.linkAddresses.mapNotNull { la ->
                            val rawHost = if (la.address is Inet6Address) {
                                InetAddress.getByAddress(la.address.address).hostAddress
                            } else {
                                la.address.hostAddress
                            }
                            rawHost?.let { "$it/${la.prefixLength}" }
                        }
                    }
                addresses = SimpleStringIterator(cidrAddresses)
                var dumpFlags = 0
                if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                    dumpFlags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
                }
                if (netIf.isLoopback) {
                    dumpFlags = dumpFlags or OsConstants.IFF_LOOPBACK
                }
                if (netIf.isPointToPoint) {
                    dumpFlags = dumpFlags or OsConstants.IFF_POINTOPOINT
                }
                if (netIf.supportsMulticast()) {
                    dumpFlags = dumpFlags or OsConstants.IFF_MULTICAST
                }
                flags = dumpFlags
                metered = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }
            result.add(boxIf)
        }

        return SimpleInterfaceIterator(result)
    }

    override fun underNetworkExtension(): Boolean = false

    override fun underAppStore(): Boolean = false

    override fun includeAllNetworks(): Boolean = false

    override fun readWIFIState(): WIFIState? = null

    override fun clearDNSCache() {}

    override fun sendNotification(notification: Notification?) {
        if (notification != null) {
            VpnEventBus.emitLog("[内核通知] ${notification.title}: ${notification.body}")
        }
    }

    override fun cancelNotification(identifier: String?, typeID: Int) {}

    override fun startNeighborMonitor(listener: NeighborUpdateListener?) {}

    override fun closeNeighborMonitor(listener: NeighborUpdateListener?) {}

    override fun registerMyInterface(name: String?) {}

    override fun usePlatformShell(): Boolean = false

    override fun checkPlatformShell() {
        throw UnsupportedOperationException("platform shell is not enabled")
    }

    override fun openShellSession(
        user: PlatformUser?,
        command: String?,
        environ: StringIterator?,
        term: String?,
        rows: Int,
        cols: Int,
    ): ShellSession {
        throw UnsupportedOperationException("platform shell is not enabled")
    }

    override fun lookupUser(username: String?): PlatformUser {
        throw UnsupportedOperationException("lookupUser is not enabled")
    }

    override fun lookupSFTPServer(): String {
        throw UnsupportedOperationException("SFTP server is not enabled")
    }

    override fun readSystemSSHHostKey(): String {
        throw UnsupportedOperationException("SSH host key is not enabled")
    }

    override fun tailscaleHostname(): String = "${Build.MANUFACTURER} ${Build.MODEL}"

    override fun usePlatformBridge(): Boolean = false

    override fun createBridge(options: BridgeOptions?): BridgeSession {
        throw UnsupportedOperationException("platform bridge is not enabled")
    }

    @SuppressLint("NewApi")
    private fun InterfaceAddress.toCidrPrefix(): String {
        val host = if (address is Inet6Address) {
            InetAddress.getByAddress(address.address).hostAddress
        } else {
            address.hostAddress
        }
        return "$host/$networkPrefixLength"
    }

    class SimpleStringIterator(private val items: List<String>) : StringIterator {
        private var cursor = 0
        override fun len(): Int = items.size
        override fun hasNext(): Boolean = cursor < items.size
        override fun next(): String = items[cursor++]
    }

    private class SimpleInterfaceIterator(
        private val items: List<LibboxNetworkInterface>,
    ) : NetworkInterfaceIterator {
        private var cursor = 0
        override fun hasNext(): Boolean = cursor < items.size
        override fun next(): LibboxNetworkInterface = items[cursor++]
    }
}
