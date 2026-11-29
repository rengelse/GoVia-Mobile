package no.govia.mobile

import android.app.PictureInPictureParams
import android.os.Build
import android.content.Intent
import androidx.core.content.ContextCompat
import no.govia.mobile.car.CarRideRecordingService
import no.govia.mobile.car.GoViaCarRepository
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val navigationChannel = "no.govia.mobile/navigation"
    private val carChannel = "no.govia.mobile/car"
    private var navigationActive = false
    private val phoneNavigationBridge = PhoneNavigationBridge()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val appContext = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "no.govia.mobile/media_transfer_runtime")
            .setMethodCallHandler { call, result ->
                val intent = Intent(appContext, MediaTransferService::class.java)
                try {
                    when (call.method) {
                        "update" -> {
                            intent.putExtra("progress", call.argument<Int>("progress") ?: 0)
                            ContextCompat.startForegroundService(appContext, intent)
                            result.success(null)
                        }
                        "stop" -> { appContext.stopService(intent); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("media_service_unavailable", error.message, null)
                }
            }
        val mediaSelection = MediaSelectionBridge(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "no.govia.mobile/media_selection")
            .setMethodCallHandler(mediaSelection::handle)
        val offlineMaps = OfflineMapBridge(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "no.govia.mobile/offline")
            .setMethodCallHandler { call, result ->
                offlineMaps.handle(call.method, call.argument<Number>("id")?.toLong(), result)
            }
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, carChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncState" -> {
                        val json = call.arguments as? String
                        if (json.isNullOrBlank()) {
                            result.error("invalid_state", "Android Auto state payload is empty", null)
                        } else {
                            CarBridgeStore(this).writeState(json)
                            result.success(null)
                        }
                    }
                    "drainRecordedRides" -> {
                        result.success(CarBridgeStore(this).drainRecordedRides())
                    }
                    "startRideRecording" -> {
                        val intent = Intent(this, CarRideRecordingService::class.java).apply {
                            action = CarRideRecordingService.ACTION_START
                        }
                        ContextCompat.startForegroundService(this, intent)
                        result.success(true)
                    }
                    "stopRideRecording" -> {
                        startService(Intent(this, CarRideRecordingService::class.java).apply {
                            action = CarRideRecordingService.ACTION_STOP
                        })
                        result.success(true)
                    }
                    "isRideRecording" -> {
                        result.success(GoViaCarRepository(this).isRecording())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        applicationContext.stopService(Intent(applicationContext, MediaTransferService::class.java))
        super.cleanUpFlutterEngine(flutterEngine)
    }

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
