package works.rainn.tilecam

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Background Audio: while TileCam is out of sight, this media-playback foreground service
 * keeps the process (and the open WebRTC connections) alive, with a notification that
 * says so. It does no work itself; the streams belong to the activity's view model.
 */
class BackgroundAudioService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Background audio", NotificationManager.IMPORTANCE_LOW)
        )
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setContentTitle("TileCam")
            .setContentText("Playing camera sound in the background")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(ID, notification)
            }
        } catch (e: Exception) {
            Log.w("BackgroundAudio", "could not start in the foreground: $e")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val CHANNEL = "background-audio"
        private const val ID = 1

        fun start(context: Context) {
            try {
                context.startForegroundService(Intent(context, BackgroundAudioService::class.java))
            } catch (e: Exception) {
                Log.w("BackgroundAudio", "start refused: $e")
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, BackgroundAudioService::class.java))
        }
    }
}
