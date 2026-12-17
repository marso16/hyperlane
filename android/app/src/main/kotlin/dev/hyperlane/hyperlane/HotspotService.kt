package dev.hyperlane.hyperlane

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Creates and tears down a local-only Wi-Fi hotspot (no internet needed), and
 * joins one hosted by another device.
 *
 * Hyperlane uses this so two devices can talk without a router: one device
 * hosts, shows the network name and password as a QR code, and the other
 * joins the same network. Once both are on it, normal LAN discovery takes
 * over.
 *
 * Both need Android 10 (API 29) or newer. Older Androids report that it is
 * unsupported.
 */
class HotspotService(private val activity: Activity) {
    private val wifi = activity.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val net = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var joined: ConnectivityManager.NetworkCallback? = null

    // A hotspot start waiting for the user to grant the permission it needs.
    private var waiting: MethodChannel.Result? = null

    fun attachTo(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.hyperlane/hotspot").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    "startHotspot" -> startHotspot(result)
                    "stopHotspot" -> {
                        reservation?.close()
                        reservation = null
                        result.success(null)
                    }
                    "joinNetwork" -> joinNetwork(
                        call.argument<String>("ssid") ?: "",
                        call.argument<String>("password") ?: "",
                        result,
                    )
                    "leaveNetwork" -> {
                        leaveNetwork()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    // ------------------------------------------------------------ hosting

    /** Android 13 asks for "Nearby devices"; older versions for location. */
    private val hotspotPermission: String
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            Manifest.permission.ACCESS_FINE_LOCATION
        }

    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", "A hotspot without internet needs Android 10 or later.", null)
            return
        }
        if (reservation != null) {
            result.error("busy", "A hotspot is already running.", null)
            return
        }
        if (ContextCompat.checkSelfPermission(activity, hotspotPermission) != PackageManager.PERMISSION_GRANTED) {
            if (waiting != null) {
                result.error("busy", "Already asking for permission.", null)
                return
            }
            waiting = result
            // Android 12 only grants fine location when coarse is asked for too.
            val ask = if (hotspotPermission == Manifest.permission.ACCESS_FINE_LOCATION) {
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
            } else {
                arrayOf(hotspotPermission)
            }
            ActivityCompat.requestPermissions(activity, ask, HOTSPOT_PERMISSION_REQUEST)
            return
        }
        openHotspot(result)
    }

    /** Called by [MainActivity] with the answer to the permission request. */
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != HOTSPOT_PERMISSION_REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        if (ContextCompat.checkSelfPermission(activity, hotspotPermission) == PackageManager.PERMISSION_GRANTED) {
            openHotspot(result)
        } else {
            result.error(
                "permission",
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    "Hyperlane needs the Nearby devices permission to open a hotspot."
                } else {
                    "Hyperlane needs the location permission to open a hotspot. Android asks for it for any hotspot."
                },
                null,
            )
        }
        return true
    }

    private fun openHotspot(result: MethodChannel.Result) {
        val reply = object : WifiManager.LocalOnlyHotspotCallback() {
            override fun onStarted(res: WifiManager.LocalOnlyHotspotReservation) {
                reservation = res
                val (ssid, password) = credentialsOf(res)
                result.success(mapOf("ssid" to ssid, "password" to password))
            }

            override fun onFailed(reason: Int) {
                result.error("failed", failure(reason), null)
            }
        }
        try {
            wifi.startLocalOnlyHotspot(reply, main)
        } catch (e: SecurityException) {
            result.error("permission", "Android refused to open a hotspot: ${e.message}", null)
        } catch (e: IllegalStateException) {
            result.error("busy", "Another hotspot is already running on this phone.", null)
        }
    }

    private fun credentialsOf(res: WifiManager.LocalOnlyHotspotReservation): Pair<String, String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val ap = res.softApConfiguration
            val name = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ap.wifiSsid?.toString()
            } else {
                @Suppress("DEPRECATION")
                ap.ssid
            }
            return (name ?: "").trim('"') to (ap.passphrase ?: "")
        }
        @Suppress("DEPRECATION")
        val config = res.wifiConfiguration
        @Suppress("DEPRECATION")
        return (config?.SSID ?: "").trim('"') to (config?.preSharedKey ?: "")
    }

    private fun failure(reason: Int): String = when (reason) {
        WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL -> "No free Wi-Fi channel for a hotspot."
        WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED -> "This phone does not allow hotspots."
        WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE ->
            "Turn off the phone's own hotspot first, then try again."
        else -> "The hotspot could not start (error $reason)."
    }

    // ------------------------------------------------------------ joining

    /**
     * Asks Android to join [ssid]. Android shows its own dialog for the user
     * to confirm. Once joined, this app's connections go over that network
     * (it has no internet) until [leaveNetwork].
     */
    private fun joinNetwork(ssid: String, password: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", "Joining a network this way needs Android 10 or later.", null)
            return
        }
        if (ssid.isEmpty()) {
            result.error("args", "No network name.", null)
            return
        }
        leaveNetwork()
        val specifier = WifiNetworkSpecifier.Builder().setSsid(ssid).apply {
            if (password.isNotEmpty()) setWpa2Passphrase(password)
        }.build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specifier)
            .build()

        var answered = false
        fun answer(block: () -> Unit) = main.post {
            if (!answered) {
                answered = true
                block()
            }
        }

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                net.bindProcessToNetwork(network)
                answer { result.success(true) }
            }

            override fun onUnavailable() {
                if (joined === this) joined = null
                answer { result.error("failed", "Could not join $ssid.", null) }
            }

            override fun onLost(network: Network) {
                net.bindProcessToNetwork(null)
            }
        }
        joined = callback
        try {
            net.requestNetwork(request, callback, JOIN_TIMEOUT_MS)
        } catch (e: Exception) {
            joined = null
            answer { result.error("error", e.message, null) }
        }
    }

    private fun leaveNetwork() {
        val callback = joined ?: return
        joined = null
        net.bindProcessToNetwork(null)
        try {
            net.unregisterNetworkCallback(callback)
        } catch (_: IllegalArgumentException) {
            // Already gone.
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        waiting = null
        reservation?.close()
        reservation = null
        leaveNetwork()
    }
}

private const val HOTSPOT_PERMISSION_REQUEST = 4204
private const val JOIN_TIMEOUT_MS = 60_000
