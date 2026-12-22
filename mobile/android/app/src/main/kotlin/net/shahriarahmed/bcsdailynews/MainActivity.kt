package net.shahriarahmed.bcsdailynews

import android.app.Activity
import android.app.ActivityManager
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.Settings
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.URI
import java.util.concurrent.Executors

/** Lets a PDF reader open a finished PDF from the cache, and nothing else. */
class PdfFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private companion object {
        const val SAVE_PDF = 4201
        const val SAVING = "savingPdf"
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** The PDF the reader is choosing a place for, and who waits for the answer. */
    private var saving: File? = null
    private var savingResult: MethodChannel.Result? = null

    private var system: MethodChannel? = null

    /**
     * Tells the app of every connection the phone finds while it is open, and
     * once more when that one proves to lead to the internet: a Wi-Fi may want
     * to be logged in to first.
     */
    private val connections = object : ConnectivityManager.NetworkCallback() {
        private var proven: Network? = null

        override fun onAvailable(network: Network) = online()

        override fun onCapabilitiesChanged(network: Network, can: NetworkCapabilities) {
            if (!can.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                if (proven == network) proven = null
            } else if (proven != network) {
                proven = network
                online()
            }
        }

        private fun online() {
            main.post { system?.invokeMethod("online", null) }
        }
    }
    private var listening = false

    // A phone short of memory may end the app while the reader is elsewhere, and
    // starts it again as it was first started. If that was by a tap on a notice,
    // the tap has been answered: they come back to where they were.
    // The same while they pick a folder: the file is then still written.
    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState != null) {
            intent = Intent(this, javaClass).setAction(Intent.ACTION_MAIN)
        } else if (isSecond()) {
            // Leaving comes first, or the notice would be given to this one.
            finish()
            if (intent.action != Intent.ACTION_MAIN) startActivity(Intent(intent).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        super.onCreate(savedInstanceState)
        savedInstanceState?.getString(SAVING)?.let { saving = pdf(it) }
    }

    /**
     * Whether the app lies open below, under a news report. Once a notice has
     * started it, Android takes a tap on its icon for a start of another kind,
     * and would put a second copy on top of the report. The reader wants the
     * report back, and what a notice says is for the first one.
     *
     * An update of the app ends the one below and leaves the report: then this
     * is the only one, and would wait for the other by starting itself for ever.
     */
    private fun isSecond(): Boolean = !isTaskRoot && runCatching {
        getSystemService(ActivityManager::class.java).appTasks.any { task ->
            task.taskInfo?.let { it.persistentId == taskId && it.baseActivity == componentName } == true
        }
    }.getOrDefault(false)

    override fun onStart() {
        super.onStart()
        // Android refuses it to an app that asks too often, and some versions
        // now and then for no reason. The app then looks when it is opened.
        listening = runCatching { getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(connections) }.isSuccess
    }

    override fun onStop() {
        if (listening) runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(connections) }
        listening = false
        super.onStop()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        saving?.let { outState.putString(SAVING, it.name) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bcs/pdf").setMethodCallHandler { call, result ->
            when (call.method) {
                "make" -> make(call.arguments as Map<*, *>, result)
                "open" -> open(pdf(call.argument<String>("name")), result)
                "save" -> save(pdf(call.argument<String>("name")), result)
                else -> result.notImplemented()
            }
        }
        val system = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bcs/system")
        this.system = system
        system.setMethodCallHandler { call, result ->
            when (call.method) {
                "appSettings" -> result.success(start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))))
                "batterySettings" -> result.success(battery())
                "proxy" -> result.success(proxy(call.arguments as String))
                "theme" -> {
                    theme(call.arguments)
                    result.success(null)
                }
                "state" -> result.success(
                    mapOf(
                        "maker" to Build.MANUFACTURER.lowercase(),
                        "sdk" to Build.VERSION.SDK_INT,
                        "free" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName),
                        "restricted" to (Build.VERSION.SDK_INT >= 28 && getSystemService(ActivityManager::class.java).isBackgroundRestricted),
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    // Some networks, such as those of university halls, let nothing out but
    // through a proxy the reader has entered in the phone's settings.
    private fun proxy(address: String): String? = ProxySelector.getDefault()
        ?.select(URI(address))
        ?.firstOrNull { it.type() == Proxy.Type.HTTP }
        ?.let { it.address() as? InetSocketAddress }
        ?.let { "${it.hostString}:${it.port}" }

    // The launch screen is Android's. From version 12 on it can be told to be
    // as dark or light as the app, not as the phone.
    private fun theme(name: Any?) {
        if (Build.VERSION.SDK_INT < 31) return
        getSystemService(UiModeManager::class.java).setApplicationNightMode(
            when (name) {
                "dark" -> UiModeManager.MODE_NIGHT_YES
                "light" -> UiModeManager.MODE_NIGHT_NO
                else -> UiModeManager.MODE_NIGHT_AUTO
            },
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        system = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    /** cache/pdf/[name]; a name is a plain file name, never a path. */
    private fun pdf(name: String?): File = File(File(cacheDir, "pdf"), File(name ?: "edition.pdf").name)

    private fun make(spec: Map<*, *>, result: MethodChannel.Result) {
        val file = pdf(spec["name"] as? String)
        val loader = FlutterInjector.instance().flutterLoader()
        worker.execute {
            val outcome = runCatching { PdfMaker(assets, loader::getLookupKeyForAsset).make(spec, file) }
            main.post {
                outcome.fold(
                    { pages -> result.success(mapOf("path" to file.path, "pages" to pages)) },
                    { e -> result.error("pdf", e.toString(), null) },
                )
            }
        }
    }

    private fun open(file: File, result: MethodChannel.Result) {
        val uri = FileProvider.getUriForFile(this, "$packageName.pdf", file)
        result.success(start(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/pdf").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)))
    }

    private fun save(file: File, result: MethodChannel.Result) {
        if (saving != null) return result.error("busy", "another save is open", null)
        saving = file
        savingResult = result
        val pick = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("application/pdf").putExtra(Intent.EXTRA_TITLE, file.name)
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(pick, SAVE_PDF)
        } catch (e: ActivityNotFoundException) {
            saving = null
            savingResult = null
            result.error("none", "no app can save a file", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_PDF) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        val file = saving ?: return
        val result = savingResult
        saving = null
        savingResult = null
        val target = data?.data
        if (resultCode != Activity.RESULT_OK || target == null) {
            result?.success(false)
            return
        }
        worker.execute {
            val outcome = runCatching {
                val out = checkNotNull(contentResolver.openOutputStream(target, "wt"))
                out.use { o -> file.inputStream().use { it.copyTo(o) } }
            }
            // The phone has made the file already; an empty one helps nobody.
            if (outcome.isFailure) runCatching { DocumentsContract.deleteDocument(contentResolver, target) }
            main.post {
                if (result == null) {
                    // Nobody in the app waits any more (see onCreate).
                    Toast.makeText(this, if (outcome.isSuccess) R.string.pdf_saved else R.string.pdf_not_saved, Toast.LENGTH_LONG).show()
                } else {
                    outcome.fold({ result.success(true) }, { e -> result.error("save", e.toString(), null) })
                }
            }
        }
    }

    /**
     * Where the reader frees the app from the phone's battery saving: since
     * Android 12 on the app's own page, before that in a list of all apps.
     */
    private fun battery(): Boolean {
        val own = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
        val all = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        return if (Build.VERSION.SDK_INT >= 31) start(own) || start(all) else start(all) || start(own)
    }

    private fun start(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    }
}
