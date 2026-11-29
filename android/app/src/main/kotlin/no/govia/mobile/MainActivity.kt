package no.govia.mobile

import android.app.PictureInPictureParams
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val navigationChannel = "no.govia.mobile/navigation"
    private var navigationActive = false
    private val phoneNavigationBridge get() = MediaEngineHost.phoneNavigationBridge

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, navigationChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setNavigationActive" -> {
                        navigationActive = call.argument<Boolean>("active") == true
                        updatePipParams()
                        result.success(null)
                    }
                    "enterPip" -> result.success(enterNavigationPip())
                    "startNavigationRuntime" -> runCatching {
                        phoneNavigationBridge.start(call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
                    }.onSuccess { value -> result.success(value) }
                        .onFailure { error -> result.error("navigation_start_failed", error.message, null) }
                    "updateNavigationFix" -> runCatching {
                        phoneNavigationBridge.updateFix(call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
                    }.onSuccess { value -> result.success(value) }
                        .onFailure { error -> result.error("navigation_update_failed", error.message, null) }
                    "replaceNavigationRoute" -> runCatching {
                        phoneNavigationBridge.replaceRoute(call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
                    }.onSuccess { value -> result.success(value) }
                        .onFailure { error -> result.error("navigation_replace_failed", error.message, null) }
                    "stopNavigationRuntime" -> { phoneNavigationBridge.stop(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, navigationChannel).setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun provideFlutterEngine(context: android.content.Context): FlutterEngine =
        MediaEngineHost.obtain(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (navigationActive && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            enterNavigationPip()
        }
    }


    private fun updatePipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(9, 16))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setAutoEnterEnabled(navigationActive)
        setPictureInPictureParams(builder.build())
    }

    private fun enterNavigationPip(): Boolean {
        if (!navigationActive || Build.VERSION.SDK_INT < Build.VERSION_CODES.O || isInPictureInPictureMode) return false
        return enterPictureInPictureMode(
            PictureInPictureParams.Builder().setAspectRatio(Rational(9, 16)).build()
        )
    }
}
