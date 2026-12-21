package mg.netconfig.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "netconfig/systeme")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Opens the system installer on an APK that Dart already checked against the
                    // signed release description. Android also requires the app's signing key.
                    "installer" -> {
                        val file = File(call.argument<String>("chemin") ?: "")
                        val updates = File(cacheDir, "updates").canonicalFile
                        if (file.canonicalFile.parentFile != updates || !file.isFile) {
                            result.error("chemin", "fichier hors du dossier des mises à jour", null)
                        } else if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            // Without the permission, open its setting: the user grants it, then retries.
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
                            )
                            result.success(false)
                        } else {
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                            @Suppress("DEPRECATION")
                            startActivity(
                                Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                                },
                            )
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
