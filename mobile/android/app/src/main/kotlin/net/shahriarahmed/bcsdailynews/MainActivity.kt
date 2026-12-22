package net.shahriarahmed.bcsdailynews

import android.app.Activity
import android.app.ActivityManager
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Intent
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

    // A phone short of memory may end the app while the reader picks a folder.
    // The file is then written all the same when they come back.
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        savedInstanceState?.getString(SAVING)?.let { saving = pdf(it) }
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bcs/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "appSettings" -> result.success(start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))))
                "batterySettings" -> result.success(battery())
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
