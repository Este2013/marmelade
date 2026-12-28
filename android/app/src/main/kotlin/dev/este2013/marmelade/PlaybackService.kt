package dev.este2013.marmelade

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Tells the system that music is playing, so that it leaves the app alone while
 * it is out of sight. The music itself, and everything shown about it, is
 * elsewhere: see [MediaControls].
 */
class PlaybackService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = this
    }

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int,
    ): Int {
        val controls = MediaControls.instance
        if (controls == null) {
            // A button on a notification that outlived the app: the player it
            // was for is gone.
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    MediaControls.NOTIFICATION_ID,
                    controls.notification(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(MediaControls.NOTIFICATION_ID, controls.notification())
            }
        } catch (error: IllegalStateException) {
            // Refused, out of sight. What was asked for is still worth doing.
            Log.w("MarmeladeMedia", "could not go to the foreground", error)
        }
        controls.onServiceStarted(intent?.action)
        // Started again by the system, it would have nothing to play.
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        MediaControls.instance?.onAppSwipedAway()
    }

    override fun onDestroy() {
        running = null
        MediaControls.instance?.onServiceStopped()
        super.onDestroy()
    }

    companion object {
        private var running: PlaybackService? = null

        /** Stops the service and leaves its notification where it is. */
        fun release() {
            val service = running ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                service.stopForeground(STOP_FOREGROUND_DETACH)
            }
            service.stopSelf()
        }
    }
}
