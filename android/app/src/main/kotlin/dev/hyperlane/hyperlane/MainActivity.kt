package dev.hyperlane.hyperlane

import android.Manifest
import android.content.ActivityNotFoundException
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import dev.hyperlane.hyperlane.HotspotService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var storageReply: MethodChannel.Result? = null
    private var folderReply: MethodChannel.Result? = null
    private var androidChannel: MethodChannel? = null
    private var hotspotService: HotspotService? = null
    private val files by lazy { SharedFiles(applicationContext) }
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var resumed = false

    /** Files shared to Hyperlane before Dart was ready to take them. */
    private var pendingShare: List<Uri> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Notifications.createChannels(this)
        if (savedInstanceState == null) {
            files.clearCopies()
            pendingShare = sharedUris(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val uris = sharedUris(intent)
        if (uris.isEmpty()) return
        openAsync(uris) { list -> androidChannel?.invokeMethod("shared", list) }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        // The user is looking at the app now: the prompt is on screen.
        Notifications.cancel(this, Notifications.ID_INCOMING)
        Notifications.cancel(this, Notifications.ID_FINISHED)
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    /** URIs from a "Share to Hyperlane" intent. */
    private fun sharedUris(intent: Intent?): List<Uri> {
        if (intent == null) return emptyList()
        val uris = when (intent.action) {
            Intent.ACTION_SEND ->
                listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE ->
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    ?.filterNotNull() ?: emptyList()
            else -> return emptyList()
        }
        if (uris.isNotEmpty()) return uris
        val clip = intent.clipData ?: return emptyList()
        return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
    }

    /** Opens [uris] on a background thread and hands the result back on the main thread. */
    private fun openAsync(uris: List<Uri>, done: (List<Map<String, Any>>) -> Unit) {
        io.execute {
            val list = files.open(uris)
            main.post { done(list) }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        androidChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.hyperlane/android").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    // Picked files: content:// URIs to readable paths.
                    "openUris" -> {
                        val uris = (call.argument<List<String>>("uris") ?: emptyList()).map(Uri::parse)
                        openAsync(uris) { result.success(it) }
                    }

                    // Files shared to Hyperlane at launch, once.
                    "takeShared" -> {
                        val uris = pendingShare
                        pendingShare = emptyList()
                        if (uris.isEmpty()) result.success(emptyList<Any>()) else openAsync(uris) { result.success(it) }
                    }

                    // The system folder picker; the files inside are opened in place.
                    "pickFolder" -> {
                        if (folderReply != null) {
                            result.error("busy", "already picking", null)
                        } else {
                            folderReply = result
                            try {
                                @Suppress("DEPRECATION")
                                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), FOLDER_REQUEST)
                            } catch (e: ActivityNotFoundException) {
                                folderReply = null
                                result.error("nopicker", "This device has no folder picker.", null)
                            }
                        }
                    }

                    "release" -> {
                        files.release(call.argument<List<String>>("paths") ?: emptyList())
                        result.success(null)
                    }

                    // Asked once, on Android 13 and newer.
                    "requestNotifications" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            val prefs = getSharedPreferences("hyperlane", Context.MODE_PRIVATE)
                            if (!prefs.getBoolean("askedNotifications", false)) {
                                prefs.edit().putBoolean("askedNotifications", true).apply()
                                ActivityCompat.requestPermissions(
                                    this@MainActivity,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    NOTIFICATION_REQUEST,
                                )
                            }
                        }
                        result.success(null)
                    }

                    "transferActive" -> {
                        val ok = TransferService.startOrUpdate(
                            this@MainActivity,
                            call.argument<String>("title") ?: "Hyperlane",
                            call.argument<String>("text") ?: "",
                            call.argument<Int>("progress") ?: -1,
                        )
                        result.success(ok)
                    }

                    "transferIdle" -> {
                        TransferService.stop(this@MainActivity)
                        result.success(null)
                    }

                    // Only shown when the app is not on screen; otherwise the
                    // in-app prompt already asks.
                    "notifyIncoming" -> {
                        if (!resumed) {
                            Notifications.showIncoming(
                                this@MainActivity,
                                call.argument<String>("title") ?: "Incoming files",
                                call.argument<String>("text") ?: "",
                            )
                        }
                        result.success(null)
                    }

                    "clearIncoming" -> {
                        Notifications.cancel(this@MainActivity, Notifications.ID_INCOMING)
                        result.success(null)
                    }

                    "notifyFinished" -> {
                        if (!resumed) {
                            Notifications.showFinished(
                                this@MainActivity,
                                call.argument<String>("title") ?: "Transfer finished",
                                call.argument<String>("text") ?: "",
                            )
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        hotspotService = HotspotService(this)
        hotspotService?.attachTo(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.hyperlane/platform")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // A TV, and whether this device has the system file and
                    // folder pickers (many TVs ship without them).
                    "traits" -> {
                        val ui = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                        val tv = ui.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                        val open = Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("*/*")
                        val get = Intent(Intent.ACTION_GET_CONTENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("*/*")
                        val tree = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                        fun handled(i: Intent) = i.resolveActivity(packageManager) != null
                        result.success(
                            mapOf(
                                "tv" to tv,
                                "canPickFiles" to (handled(open) || handled(get)),
                                "canPickFolder" to handled(tree),
                            ),
                        )
                    }

                    // The name the user gave the phone (Settings > About), else the model.
                    "deviceName" -> {
                        val name = try {
                            Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
                        } catch (e: Exception) {
                            null
                        }
                        result.success(if (name.isNullOrBlank()) Build.MODEL else name)
                    }

                    // Many phones drop multicast packets unless an app holds this lock.
                    "acquireMulticastLock" -> {
                        if (multicastLock == null) {
                            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                            multicastLock = wifi.createMulticastLock("hyperlane-discovery").apply {
                                setReferenceCounted(false)
                                acquire()
                            }
                        }
                        result.success(null)
                    }

                    "releaseMulticastLock" -> {
                        multicastLock?.release()
                        multicastLock = null
                        result.success(null)
                    }

                    // The shared Download folder, where received files go.
                    "downloadsDir" -> result.success(
                        Environment.getExternalStoragePublicDirectory(
                            Environment.DIRECTORY_DOWNLOADS,
                        ).absolutePath,
                    )

                    // Space left where received files go.
                    "freeSpace" -> {
                        val path = call.argument<String>("path")
                        try {
                            result.success(StatFs(path).availableBytes)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }

                    // An app-private folder that is always writable, used if
                    // the shared one is not.
                    "privateFilesDir" -> result.success(
                        (getExternalFilesDir(null) ?: filesDir).absolutePath,
                    )

                    // Android 11 and newer let apps add files to Download
                    // without a permission. Older versions ask once.
                    "requestStorage" -> {
                        val granted = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ||
                            ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.WRITE_EXTERNAL_STORAGE,
                            ) == PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            result.success(true)
                        } else if (storageReply != null) {
                            result.error("busy", "already asking", null)
                        } else {
                            storageReply = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                STORAGE_REQUEST,
                            )
                        }
                    }

                    // Opens a received file in whatever app handles its type.
                    "openFile" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("args", "path missing", null)
                        } else {
                            try {
                                val file = File(path)
                                val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                                val ext = file.extension.lowercase()
                                val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                                val intent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, type)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                                result.success(null)
                            } catch (e: ActivityNotFoundException) {
                                result.error("noapp", "No app can open this file.", null)
                            } catch (e: Exception) {
                                result.error("open", e.message, null)
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.hyperlane/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // The first ABI is the one the device prefers.
                    "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")

                    // Android 8+ asks the user once per app before it may install APKs.
                    "canInstall" -> result.success(packageManager.canRequestPackageInstalls())

                    "openInstallSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ),
                        )
                        result.success(null)
                    }

                    // Hands the downloaded APK to the system installer. Android
                    // only accepts it if it is signed with the same key as the
                    // installed app.
                    "install" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("args", "path missing", null)
                        } else {
                            try {
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.updates",
                                    File(path),
                                )
                                val intent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(
                                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                            Intent.FLAG_ACTIVITY_NEW_TASK,
                                    )
                                }
                                startActivity(intent)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("install", e.message, null)
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != FOLDER_REQUEST) return
        val reply = folderReply ?: return
        folderReply = null
        val tree = data?.data
        if (resultCode != RESULT_OK || tree == null) {
            reply.success(null)
            return
        }
        io.execute {
            val opened = try {
                files.openTree(tree)
            } catch (e: Exception) {
                null
            }
            main.post {
                if (opened == null) reply.error("folder", "Could not read that folder.", null) else reply.success(opened)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (hotspotService?.onPermissionResult(requestCode) == true) return
        if (requestCode == STORAGE_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            storageReply?.success(granted)
            storageReply = null
        }
    }

    override fun onDestroy() {
        multicastLock?.release()
        multicastLock = null
        hotspotService?.detach()
        hotspotService = null
        // The transfers live in this activity's Flutter engine, which goes
        // away now: drop the service and its locks with it.
        if (isFinishing) TransferService.stop(this)
        androidChannel = null
        io.shutdown()
        super.onDestroy()
    }
}

private const val STORAGE_REQUEST = 4201
private const val NOTIFICATION_REQUEST = 4202
private const val FOLDER_REQUEST = 4203
