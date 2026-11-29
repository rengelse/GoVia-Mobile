package no.govia.mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/** Keeps the shared transfer engine scheduled and restores it after a sticky restart. */
class MediaTransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("govia_media_transfer", "GoVia medieoverføring", NotificationManager.IMPORTANCE_LOW))
        }
        val progress = intent?.getIntExtra("progress", 0)?.coerceIn(0, 100) ?: 0
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification: Notification = NotificationCompat.Builder(this, "govia_media_transfer")
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("GoVia – medieoverføring")
            .setContentText("$progress % bekreftet")
            .setProgress(100, progress, false)
            .setContentIntent(open).setOnlyAlertOnce(true).setOngoing(true).build()
        startForeground(16201, notification)
        if (wakeLock?.isHeld != true) {
            wakeLock = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "GoVia:MediaTransfer").apply {
                setReferenceCounted(false)
                acquire(6 * 60 * 60 * 1000L)
            }
        }
        MediaEngineHost.obtain(applicationContext)
        return START_STICKY
    }
    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }
    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
