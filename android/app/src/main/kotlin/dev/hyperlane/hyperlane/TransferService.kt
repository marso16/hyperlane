package dev.hyperlane.hyperlane

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps Hyperlane running while files move.
 *
 * The transfer itself runs in the app's Dart engine. This foreground service
 * only makes Android treat the app as busy: it shows the progress
 * notification, holds a CPU wake lock so a transfer goes on with the screen
 * off, and holds Wi-Fi locks so the radio does not drop into power saving,
 * which costs speed on many phones.
 */
class TransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLocks: List<WifiManager.WifiLock> = emptyList()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = Notifications.ongoing(
            this,
            intent?.getStringExtra(EXTRA_TITLE) ?: "Hyperlane",
            intent?.getStringExtra(EXTRA_TEXT) ?: "Transferring files",
            intent?.getIntExtra(EXTRA_PROGRESS, -1) ?: -1,
        )
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            0
        }
        ServiceCompat.startForeground(this, Notifications.ID_ONGOING, notification, type)
        running = true
        acquireLocks()
        return START_NOT_STICKY
    }

    private fun acquireLocks() {
        if (wakeLock == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hyperlane:transfer").apply {
                setReferenceCounted(false)
                acquire(MAX_LOCK_MS)
            }
        }
        if (wifiLocks.isEmpty()) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val modes = buildList {
                // Low latency works on Android 10+ while the app is in front;
                // high performance covers older versions and the background.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) add(WifiManager.WIFI_MODE_FULL_LOW_LATENCY)
                @Suppress("DEPRECATION")
                add(WifiManager.WIFI_MODE_FULL_HIGH_PERF)
            }
            wifiLocks = modes.mapNotNull { mode ->
                try {
                    wifi.createWifiLock(mode, "hyperlane:transfer:$mode").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
                } catch (e: Exception) {
                    null
                }
            }
        }
    }

    // Android 15 limits how long a data-sync service may run per day.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        wifiLocks.forEach { if (it.isHeld) it.release() }
        wifiLocks = emptyList()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_PROGRESS = "progress"

        /** A safety net in case the app never says it is done. */
        private const val MAX_LOCK_MS = 6L * 60 * 60 * 1000

        @Volatile
        var running = false
            private set

        /**
         * Starts the service, or only refreshes its notification when it
         * already runs (Android does not allow restarting it from the
         * background). Returns false if Android refused to start it.
         */
        fun startOrUpdate(context: Context, title: String, text: String, progress: Int): Boolean {
            if (running) {
                Notifications.updateOngoing(context, title, text, progress)
                return true
            }
            val intent = Intent(context, TransferService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
                .putExtra(EXTRA_PROGRESS, progress)
            return try {
                ContextCompat.startForegroundService(context, intent)
                true
            } catch (e: Exception) {
                // For example ForegroundServiceStartNotAllowedException when
                // the app is already in the background.
                false
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, TransferService::class.java))
        }
    }
}
