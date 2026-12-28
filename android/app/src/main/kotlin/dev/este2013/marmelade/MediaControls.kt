package dev.este2013.marmelade

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** What is playing, as the Dart side last described it. */
data class NowPlaying(
    val title: String,
    val artist: String,
    val album: String?,
    val artPath: String?,
    val durationMs: Long,
    val positionMs: Long,
    val speed: Float,
    val playing: Boolean,
    val canGoNext: Boolean,
)

/**
 * The app's side of the system's media controls: the notification, the lock
 * screen, headset buttons, and giving way to other sounds.
 *
 * Dart plays the music and owns the queue. This only shows what it is told, and
 * passes on what is asked for: nothing here changes what it shows until Dart has
 * done it and says so.
 *
 * Lives as long as the process, like the Flutter engine it talks to. Everything
 * here runs on the main thread, but for decoding covers.
 */
class MediaControls private constructor(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "marmelade/media_session")
    private val main = Handler(Looper.getMainLooper())
    private val decoder = Executors.newSingleThreadExecutor()
    private val audio = context.getSystemService(AudioManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    private var now: NowPlaying? = null
    private var art: Bitmap? = null
    private var artPath: String? = null

    /** Whether the service is up and holding the app in the foreground. */
    private var foreground = false

    init {
        channel.setMethodCallHandler(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                // Low: it is there to be reached for, never to make a sound.
                NotificationChannel(CHANNEL_ID, "Now playing", NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) },
            )
        }
    }

    private val session =
        MediaSession(context, "marmelade").apply {
            setCallback(
                object : MediaSession.Callback() {
                    override fun onPlay() = ask("play")

                    override fun onPause() = ask("pause")

                    override fun onSkipToNext() = ask("next")

                    override fun onSkipToPrevious() = ask("previous")

                    override fun onStop() = ask("pause")

                    override fun onSeekTo(pos: Long) = ask("seek", pos)
                },
                main,
            )
            setSessionActivity(openApp())
        }

    private fun ask(
        command: String,
        argument: Any? = null,
    ) = channel.invokeMethod(command, argument)

    // ------------------------------------------------------------ from Dart

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "update" -> {
                update(
                    NowPlaying(
                        title = call.argument<String>("title") ?: "",
                        artist = call.argument<String>("artist") ?: "",
                        album = call.argument<String>("album"),
                        artPath = call.argument<String>("artPath"),
                        durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0,
                        positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0,
                        speed = call.argument<Number>("speed")?.toFloat() ?: 1f,
                        playing = call.argument<Boolean>("playing") ?: false,
                        canGoNext = call.argument<Boolean>("canGoNext") ?: false,
                    ),
                )
                result.success(null)
            }
            "clear" -> {
                clear()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun update(next: NowPlaying) {
        // Paused, and never shown: the notification is for something that has
        // been playing, not for whatever was open last week.
        if (now == null && !next.playing) return
        now = next
        loadArt(next.artPath)
        describe()
        session.isActive = true

        if (next.playing) {
            main.removeCallbacks(rest)
            listenForUnplugging(true)
            holdAwake(true)
            if (foreground) {
                show()
                takeFocus()
            } else {
                // Focus waits until the service is up: from Android 17, asking
                // for it out of sight without one is refused.
                startService()
            }
        } else {
            listenForUnplugging(false)
            holdAwake(false)
            // Paused by a call: the request is what will say when it is over.
            if (!resumeAfterInterruption) giveUpFocus()
            show()
            if (foreground) {
                main.removeCallbacks(rest)
                main.postDelayed(rest, REST_AFTER_MS)
            }
        }
    }

    /** Nothing is loaded any more, so there is nothing to control. */
    private fun clear() {
        now = null
        resumeAfterInterruption = false
        main.removeCallbacks(rest)
        listenForUnplugging(false)
        holdAwake(false)
        giveUpFocus()
        session.isActive = false
        // Asked to start but not up yet, it has to get there before it may stop:
        // [onServiceStarted] finds nothing to play and comes back here.
        if (foreground) context.stopService(Intent(context, PlaybackService::class.java))
        notifications.cancel(NOTIFICATION_ID)
    }

    // ------------------------------------------------------ what it looks like

    private fun describe() {
        val now = now ?: return
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, now.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, now.artist)
                .putString(MediaMetadata.METADATA_KEY_ALBUM, now.album)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, now.durationMs)
                .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art)
                .build(),
        )
        var actions =
            PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_SEEK_TO or
                // Always: on the first song it goes back to its start.
                PlaybackState.ACTION_SKIP_TO_PREVIOUS
        if (now.canGoNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                // The system moves the playhead by itself from here on.
                .setState(
                    if (now.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    now.positionMs,
                    if (now.playing) now.speed else 0f,
                    SystemClock.elapsedRealtime(),
                )
                .build(),
        )
    }

    fun notification(): Notification {
        val now = now
        val builder =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
        // Android 13 and later draw the buttons from the session's state
        // instead; these are for the versions before it.
        builder.addAction(button(R.drawable.ic_media_previous, "Previous", "previous"))
        if (now?.playing == true) {
            builder.addAction(button(R.drawable.ic_media_pause, "Pause", "pause"))
        } else {
            builder.addAction(button(R.drawable.ic_media_play, "Play", "play"))
        }
        val canGoNext = now?.canGoNext == true
        if (canGoNext) builder.addAction(button(R.drawable.ic_media_next, "Next", "next"))
        val style = Notification.MediaStyle().setMediaSession(session.sessionToken)
        if (canGoNext) {
            style.setShowActionsInCompactView(0, 1, 2)
        } else {
            style.setShowActionsInCompactView(0, 1)
        }
        return builder
            .setSmallIcon(R.drawable.ic_media_note)
            .setLargeIcon(art)
            .setContentTitle(now?.title)
            .setContentText(now?.artist)
            .setSubText(now?.album)
            .setContentIntent(openApp())
            .setDeleteIntent(command("dismiss"))
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setOngoing(now?.playing == true)
            .setStyle(style)
            .build()
    }

    private fun show() {
        if (now != null) notifications.notify(NOTIFICATION_ID, notification())
    }

    private fun button(
        icon: Int,
        label: String,
        name: String,
    ): Notification.Action =
        Notification.Action.Builder(Icon.createWithResource(context, icon), label, command(name)).build()

    private fun command(name: String): PendingIntent =
        PendingIntent.getService(
            context,
            name.hashCode(),
            Intent(context, PlaybackService::class.java).setAction(name),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun openApp(): PendingIntent =
        PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    /** Reads the cover off the main thread, once per cover, and shows it when it is there. */
    private fun loadArt(path: String?) {
        if (path == artPath) return
        artPath = path
        art = null
        if (path == null) return
        decoder.execute {
            val bitmap = runCatching { decode(path) }.getOrNull()
            main.post {
                // Another song may have started meanwhile.
                if (artPath == path && now != null && bitmap != null) {
                    art = bitmap
                    describe()
                    show()
                }
            }
        }
    }

    /** No larger than it needs to be: it is copied to the system on every change. */
    private fun decode(path: String): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        if (longest <= 0) return null
        var sample = 1
        while (longest / (sample * 2) >= ART_SIZE) sample *= 2
        val decoded =
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
                ?: return null
        val largest = maxOf(decoded.width, decoded.height)
        if (largest <= ART_SIZE) return decoded
        val scale = ART_SIZE.toFloat() / largest
        return Bitmap.createScaledBitmap(
            decoded,
            (decoded.width * scale).toInt().coerceAtLeast(1),
            (decoded.height * scale).toInt().coerceAtLeast(1),
            true,
        )
    }

    // ------------------------------------------------------------ the service

    private fun startService() {
        val intent = Intent(context, PlaybackService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (error: IllegalStateException) {
            // Refused, because the app is out of sight. The music goes on for as
            // long as the system lets it, with its controls.
            Log.w(TAG, "could not start the playback service", error)
            show()
            takeFocus()
        }
    }

    /** The service is up, and may already be told to do something. */
    fun onServiceStarted(action: String?) {
        foreground = true
        when {
            action == "dismiss" -> dismiss()
            action != null -> ask(action)
        }
        when {
            now == null -> clear()
            now?.playing == true -> takeFocus()
            // Woken by a button on a notification left behind by [rest].
            else -> {
                main.removeCallbacks(rest)
                main.postDelayed(rest, REST_AFTER_MS)
            }
        }
    }

    fun onServiceStopped() {
        foreground = false
    }

    /** The app was swiped away from the list of recent ones. */
    fun onAppSwipedAway() {
        if (now?.playing != true) clear()
    }

    private fun dismiss() {
        ask("pause")
        clear()
    }

    /**
     * Long enough paused to let the system have the app back if it needs it. The
     * notification stays, and can still start the music again.
     */
    private val rest =
        Runnable {
            if (now?.playing == true) return@Runnable
            PlaybackService.release()
        }

    // ------------------------------------------------------------ other sounds

    private var hasFocus = false

    /** Whether something else paused the music and is expected to give it back. */
    private var resumeAfterInterruption = false

    private val onFocusChange =
        AudioManager.OnAudioFocusChangeListener { change ->
            when (change) {
                AudioManager.AUDIOFOCUS_GAIN -> {
                    hasFocus = true
                    if (resumeAfterInterruption) {
                        resumeAfterInterruption = false
                        ask("play")
                    }
                }
                // Another player started: this one is done until asked again.
                AudioManager.AUDIOFOCUS_LOSS -> {
                    hasFocus = false
                    resumeAfterInterruption = false
                    ask("pause")
                }
                // A call, an alarm, a voice message.
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                    if (now?.playing == true) {
                        resumeAfterInterruption = true
                        ask("pause")
                    }
                }
                // A notification sound: the system turns the music down by itself.
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> Unit
            }
        }

    private val focusRequest: AudioFocusRequest? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setOnAudioFocusChangeListener(onFocusChange, main)
                .build()
        } else {
            null
        }

    private fun takeFocus() {
        // Playing again by hand settles whatever had interrupted it.
        val interrupted = resumeAfterInterruption
        resumeAfterInterruption = false
        if (hasFocus && !interrupted) return
        val answer =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audio.requestAudioFocus(focusRequest!!)
            } else {
                @Suppress("DEPRECATION")
                audio.requestAudioFocus(onFocusChange, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
            }
        hasFocus = answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        // In the middle of a call, say.
        if (!hasFocus) ask("pause")
    }

    private fun giveUpFocus() {
        if (!hasFocus) return
        hasFocus = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audio.abandonAudioFocusRequest(focusRequest!!)
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(onFocusChange)
        }
    }

    // ------------------------------------------------- headphones and the screen

    /** Headphones pulled out: without this the room hears the rest of the song. */
    private val onUnplugged =
        object : BroadcastReceiver() {
            override fun onReceive(
                context: Context,
                intent: Intent,
            ) = ask("pause")
        }
    private var listening = false

    private fun listenForUnplugging(on: Boolean) {
        if (on == listening) return
        listening = on
        if (!on) return context.unregisterReceiver(onUnplugged)
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(onUnplugged, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(onUnplugged, filter)
        }
    }

    /** Keeps the processor going with the screen off, to load the next song. */
    private val wakeLock =
        context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "marmelade:playback")
            .apply { setReferenceCounted(false) }

    private fun holdAwake(on: Boolean) {
        // The limit is a safety net, renewed with every song.
        if (on) wakeLock.acquire(WAKE_LIMIT_MS) else if (wakeLock.isHeld) wakeLock.release()
    }

    companion object {
        const val NOTIFICATION_ID = 1
        private const val CHANNEL_ID = "now_playing"
        private const val TAG = "MarmeladeMedia"
        private const val ART_SIZE = 512
        private const val REST_AFTER_MS = 10 * 60 * 1000L
        private const val WAKE_LIMIT_MS = 3 * 60 * 60 * 1000L

        /** Null until the app itself has been opened in this process. */
        var instance: MediaControls? = null
            private set

        fun attach(
            context: Context,
            messenger: BinaryMessenger,
        ) {
            if (instance == null) instance = MediaControls(context.applicationContext, messenger)
        }
    }
}
