package io.github.rivasmario.open_thermal_print

import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Receives images shared from other apps ("Share > Thermal Print") and hands the bytes to Dart. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "otp/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeShared" -> {
                        result.success(pending)
                        pending = null
                    }
                    "shareText" -> {
                        val text = call.argument<String>("text") ?: ""
                        val subject = call.argument<String>("subject") ?: "Open Thermal Print Log"
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        startActivity(Intent.createChooser(send, "Share log"))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        handle(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
        if (pending != null) channel?.invokeMethod("shared", null)
    }

    private fun handle(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type?.startsWith("image/") != true) return
        val uri: Uri? = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        uri ?: return
        pending = contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }
}
