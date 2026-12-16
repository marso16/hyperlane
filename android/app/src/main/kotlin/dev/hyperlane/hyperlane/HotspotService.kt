package dev.hyperlane.hyperlane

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
 * report that it is unsupported.
 */
class HotspotService(private val context: Context) {
    private val wifi = context.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null

    fun attachTo(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.hyperlane/hotspot").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    "startHotspot" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.error("unsupported", "Local-only hotspot requires Android 10 or later.", null)
                            return@setMethodCallHandler
                        }
                        if (reservation != null) {
                            result.error("busy", "A hotspot is already running.", null)
                            return@setMethodCallHandler
                        }
                        val reply = object : WifiManager.LocalOnlyHotspotCallback() {
                            override fun onStarted(res: WifiManager.LocalOnlyHotspotReservation) {
                                main.post {
                                    reservation = res
                                    val config = res.wifiConfiguration
                                    val ssid = config.ssid?.toString()?.trimStart('"')?.trimEnd('"') ?: ""
                                    val password = config.preSharedKey ?: ""
                                    result.success(mapOf("ssid" to ssid, "password" to password))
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
                        reservation?.close()
                        reservation = null
                        result.success(null)
                    }
                    "joinNetwork" -> {
                        val ssid = call.argument<String>("ssid") ?: ""
                        val password = call.argument<String>("password") ?: ""
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.error("unsupported", "Joining a network this way requires Android 10 or later.", null)
                            return@setMethodCallHandler
                        }
                        io.execute {
                            try {
                                val specifier = WifiNetworkSpecifier.Builder()
                                    .setSsid(ssid)
                                    .setWpa2Passphrase(password)
                                    .build()
                                val intent = Intent(WifiManager.ACTION_WIFI_NETWORK_SPECIFIER_CONNECTION)
                                intent.putExtra(WifiManager.EXTRA_WIFI_NETWORK_SPECIFIER, specifier)
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                main.post {
                                    context.startActivity(intent)
                                    result.success(null)
                                }
                            } catch (e: Exception) {
                                main.post { result.error("error", e.message, null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        reservation?.close()
        reservation = null
        io.shutdown()
    }
}
