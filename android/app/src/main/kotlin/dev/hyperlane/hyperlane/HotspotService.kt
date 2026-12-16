package dev.hyperlane.hyperlane

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException
import java.util.concurrent.Executors

/**
 * Creates and tears down a local-only Wi-Fi hotspot (no internet needed).
 *
 * Hyperlane uses this so two devices can talk without a router: one device
 * hosts, shows SSID and password as a QR code, and the other joins the same
 * network. Once both are on it, normal LAN discovery takes over.
 *
 * Local-only hotspot is available from Android 10 (API 29). Older Androids
 * report that it is unsupported; Wi-Fi Direct would be the fallback there.
 */
class HotspotService(private val context: Context) {
    private val wifi = context.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun attachTo(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.hyperlane/hotspot").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    "startHotspot" -> {
                        val reply = object : WifiManager.LocalOnlyHotspotCallback() {
                            override fun onStarted(hotspot: WifiManager.LocalOnlyHotspotReservation) {
                                main.post {
                                    result.success(mapOf(
                                        "ssid" to hotspot.wifiConfiguration.ssid,
                                        "password" to hotspot.wifiConfiguration.preSharedKey,
                                    ))
                                }
                            }
                            override fun onFailed(reason: Int) {
                                main.post {
                                    result.error("failed", "Hotspot start failed: $reason", null)
                                }
                            }
                        }
                        io.execute {
                            try {
                                wifi.startLocalOnlyHotspot(reply, main)
                            } catch (e: Exception) {
                                main.post { result.error("error", e.message, null) }
                            }
                        }
                    }
                    "stopHotspot" -> {
                        wifi.stopLocalOnlyHotspot()
                        result.success(null)
                    }
                    "joinNetwork" -> {
                        val ssid = call.argument<String>("ssid") ?: ""
                        val password = call.argument<String>("password") ?: ""
                        io.execute {
                            try {
                                val specifier = WifiNetworkSpecifier.Builder()
                                    .setSsid(ssid)
                                    .setWpa2Passphrase(password)
                                    .build()
                                val intent = Intent(WifiManager.ACTION_WIFI_NETWORK_SPECIFIER_CONNECTION)
                                intent.putExtra(WifiManager.EXTRA_WIFI_NETWORK_SPECIFIER, specifier)
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                // This posts a system dialog to the user to confirm joining.
                                context.startActivity(intent)
                                main.post { result.success(null) }
                            } catch (e: Exception) {
                                main.post { result.error("error", e.message, null) }
                            }
                        }
                    }
                    "gatewayAddress" -> result.success(localGatewayAddress())
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        io.shutdown()
    }

    /** The hotspot's gateway address, e.g. 192.168.43.1, for the QR code. */
    private fun localGatewayAddress(): String? {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                val addrs = iface.getInterfaceAddresses()
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement().address
                    if (addr.isSiteLocalAddress && !addr.isLoopbackAddress &&
                        addr.hostAddress.startsWith("192.168.")) {
                        return addr.hostAddress
                    }
                }
            }
            null
        } catch (e: SocketException) {
            null
        }
    }

    companion object {
        const val CHANNEL = "dev.hyperlane/hotspot"
    }
}
