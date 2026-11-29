package no.govia.mobile

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import no.govia.mobile.car.CarRideRecordingService
import no.govia.mobile.car.GoViaCarRepository
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** One engine in the main process, shared by Activity, service and recovery job. */
object MediaEngineHost {
    private var engine: FlutterEngine? = null
    val phoneNavigationBridge = PhoneNavigationBridge()
    fun obtain(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val created = FlutterEngine(app)
        engine = created
        MethodChannel(created.dartExecutor.binaryMessenger, "no.govia.mobile/media_transfer_runtime")
            .setMethodCallHandler { call, result ->
                val intent = Intent(app, MediaTransferService::class.java)
                try {
                    when (call.method) {
                        "update" -> {
                            // Register recovery before attempting a foreground start.
                            MediaRecoveryJob.arm(app)
                            intent.putExtra("progress", call.argument<Int>("progress") ?: 0)
                            ContextCompat.startForegroundService(app, intent)
                            result.success(null)
                        }
                        "stop" -> {
                            MediaRecoveryJob.disarm(app)
                            app.stopService(intent)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("media_service_unavailable", error.message, null)
                }
            }
        val mediaSelection = MediaSelectionBridge(app)
        MethodChannel(created.dartExecutor.binaryMessenger, "no.govia.mobile/media_selection")
            .setMethodCallHandler(mediaSelection::handle)
        val offlineMaps = OfflineMapBridge(app)
        MethodChannel(created.dartExecutor.binaryMessenger, "no.govia.mobile/offline")
            .setMethodCallHandler { call, result ->
                offlineMaps.handle(call.method, call.argument<Number>("id")?.toLong(), result)
            }
        MethodChannel(created.dartExecutor.binaryMessenger, "no.govia.mobile/car")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncState" -> {
                        val json = call.arguments as? String
                        if (json.isNullOrBlank()) {
                            result.error("invalid_state", "Android Auto state payload is empty", null)
                        } else {
                            CarBridgeStore(app).writeState(json)
                            result.success(null)
                        }
                    }
                    "drainRecordedRides" -> {
                        result.success(CarBridgeStore(app).drainRecordedRides())
                    }
                    "startRideRecording" -> {
                        val intent = Intent(app, CarRideRecordingService::class.java).apply {
                            action = CarRideRecordingService.ACTION_START
                        }
                        ContextCompat.startForegroundService(app, intent)
                        result.success(true)
                    }
                    "stopRideRecording" -> {
                        app.startService(Intent(app, CarRideRecordingService::class.java).apply {
                            action = CarRideRecordingService.ACTION_STOP
                        })
                        result.success(true)
                    }
                    "isRideRecording" -> {
                        result.success(GoViaCarRepository(app).isRecording())
                    }
                    else -> result.notImplemented()
                }
            }
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return created
    }
}
