package io.github.wh3lh01.unraidpilot

import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "unraid_app/screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // The full-screen dashboard keeps the screen on while it is shown.
                    "keepOn" -> {
                        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(null)
                    }
                    // The wallpaper's accent colour (Material You), Android 12 and later.
                    "accentColor" -> result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            getColor(android.R.color.system_accent1_500).toLong() and 0xFFFFFFFFL
                        } else {
                            null
                        }
                    )
                    else -> result.notImplemented()
                }
            }
    }
}
