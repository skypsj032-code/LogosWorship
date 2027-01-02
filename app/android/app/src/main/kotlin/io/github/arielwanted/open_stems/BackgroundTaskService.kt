package io.github.arielwanted.open_stems

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Servicio en primer plano de LogosWorship.
 *
 * Flutter lo controla por el canal "open_stems/background" (ver MainActivity):
 *  - modo "progress": trabajos largos con barra/% y botón Cancelar (separar pistas,
 *    preparar una carpeta importada, analizar pulsos/códigos o transcribir la letra).
 *    Tipo dataSync. Sostiene un WakeLock parcial para que el procesador no se duerma con
 *    la pantalla apagada o en otra app.
 *  - modo "playback": música sonando con la app oculta. Tipo mediaPlayback. El botón
 *    «Pausa» avisa a Flutter con la acción "pause".
 *
 * Al terminar, MainActivity para el servicio (onDestroy suelta el WakeLock) y publica el
 * aviso de terminado; así no queda ninguna notificación colgada.
 */
class BackgroundTaskService : Service() {
    companion object {
        const val CHANNEL_PROGRESS = "logosworship_progress"
        const val CHANNEL_PLAYBACK = "logosworship_playback"
        const val CHANNEL_DONE = "logosworship_done"

        const val NOTIF_PROGRESS = 7101
        const val NOTIF_PLAYBACK = 7102
        const val NOTIF_DONE = 7103

        const val ACTION_SHOW = "io.github.arielwanted.open_stems.BG_SHOW"
        const val ACTION_CANCEL = "io.github.arielwanted.open_stems.BG_CANCEL"
        const val ACTION_PAUSE = "io.github.arielwanted.open_stems.BG_PAUSE"

        const val EXTRA_MODE = "mode"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_PERCENT = "percent"
        const val EXTRA_CANCEL = "cancelLabel"
        const val EXTRA_PAUSE = "pauseLabel"

        /** Flutter registra aquí su llamada para recibir «cancel» / «pause». */
        @Volatile
        var onAction: ((String) -> Unit)? = null

        /** ¿La actividad de Flutter sigue viva? La llevan MainActivity.onCreate/onDestroy. */
        @Volatile
        var hostAlive: Boolean = false

        /** Crea los canales de notificación (API 26+). Se puede llamar varias veces. */
        fun ensureChannels(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val progress = NotificationChannel(
                CHANNEL_PROGRESS,
                context.getString(R.string.bg_channel_progress),
                NotificationManager.IMPORTANCE_LOW,
            )
            progress.setShowBadge(false)
            val playback = NotificationChannel(
                CHANNEL_PLAYBACK,
                context.getString(R.string.bg_channel_playback),
                NotificationManager.IMPORTANCE_LOW,
            )
            playback.setShowBadge(false)
            val done = NotificationChannel(
                CHANNEL_DONE,
                context.getString(R.string.bg_channel_done),
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            nm.createNotificationChannel(progress)
            nm.createNotificationChannel(playback)
            nm.createNotificationChannel(done)
        }

        /** Intención para volver a la app al tocar la notificación. */
        fun openApp(context: Context): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /** Aviso de trabajo terminado: se quita solo al tocarlo y abre la app. */
        fun postDone(context: Context, title: String, text: String) {
            ensureChannels(context)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val n = Notification.Builder(context, CHANNEL_DONE)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setAutoCancel(true)
                .setContentIntent(openApp(context))
                .setCategory(Notification.CATEGORY_STATUS)
                .build()
            nm.notify(NOTIF_DONE, n)
        }
    }

    private var mode: String? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL -> {
                onAction?.invoke("cancel")
                return START_NOT_STICKY
            }
            ACTION_PAUSE -> {
                onAction?.invoke("pause")
                return START_NOT_STICKY
            }
        }
        val m = intent?.getStringExtra(EXTRA_MODE) ?: return START_NOT_STICKY
        if (m != "progress" && m != "playback") return START_NOT_STICKY
        val title = intent.getStringExtra(EXTRA_TITLE) ?: ""
        val text = intent.getStringExtra(EXTRA_TEXT) ?: ""
        val hasPercent = intent.hasExtra(EXTRA_PERCENT)
        val percent = if (hasPercent) intent.getIntExtra(EXTRA_PERCENT, 0) else 0
        val cancelLabel = intent.getStringExtra(EXTRA_CANCEL)
        val pauseLabel = intent.getStringExtra(EXTRA_PAUSE)
        val notif = buildNotification(m, title, text, percent, hasPercent, cancelLabel, pauseLabel)
        val id = if (m == "playback") NOTIF_PLAYBACK else NOTIF_PROGRESS
        // Si se pasa de un modo a otro (p. ej. análisis → reproducción), quita la anterior.
        if (mode != null && mode != m) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(if (mode == "playback") NOTIF_PLAYBACK else NOTIF_PROGRESS)
        }
        mode = m
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(id, notif, foregroundType(m))
            } else {
                startForeground(id, notif)
            }
        } catch (e: Exception) {
            // Android 12+ puede negar el primer plano en segundo plano: mejor parar que
            // fingir que el trabajo sigue protegido.
            stopSelf()
            return START_NOT_STICKY
        }
        holdWakeLock()
        return START_NOT_STICKY
    }

    private fun foregroundType(m: String): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0
        return if (m == "playback") {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        } else {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        }
    }

    private fun buildNotification(
        m: String,
        title: String,
        text: String,
        percent: Int,
        hasPercent: Boolean,
        cancelLabel: String?,
        pauseLabel: String?,
    ): Notification {
        val channel = if (m == "playback") CHANNEL_PLAYBACK else CHANNEL_PROGRESS
        val b = Notification.Builder(this, channel)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(openApp(this))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(
                if (m == "playback") Notification.CATEGORY_TRANSPORT
                else Notification.CATEGORY_PROGRESS
            )
        if (m == "progress") {
            if (hasPercent) {
                b.setProgress(100, percent.coerceIn(0, 100), false)
            } else {
                b.setProgress(0, 0, true)
            }
        }
        if (cancelLabel != null) {
            b.addAction(action(cancelLabel, ACTION_CANCEL, 1))
        }
        if (pauseLabel != null) {
            b.addAction(action(pauseLabel, ACTION_PAUSE, 2))
        }
        return b.build()
    }

    private fun action(label: String, action: String, requestCode: Int): Notification.Action {
        val intent = Intent(this, BackgroundTaskService::class.java).setAction(action)
        val pi = PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val icon = Icon.createWithResource(this, R.drawable.ic_launcher_monochrome)
        return Notification.Action.Builder(icon, label, pi).build()
    }

    /** Con la pantalla apagada el procesador no debe dormirse mientras el trabajo sigue. */
    private fun holdWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "LogosWorship:background",
                ).apply { setReferenceCounted(false) }
            }
            if (wakeLock?.isHeld != true) {
                // Tope de 4 h: si algo se colgara, el WakeLock se suelta solo.
                wakeLock?.acquire(4 * 60 * 60 * 1000L)
            }
        } catch (e: Exception) {
            // Sin WakeLock el servicio sigue en primer plano; solo podría dormirse la CPU.
        }
    }

    override fun onDestroy() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (e: Exception) {
            // Ya no importa.
        }
        wakeLock = null
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Al deslizar la app desde «recientes» Android destruye la actividad y su motor
        // Flutter: ya no hay quien informe del progreso. Se cierra limpio (sin dejar la
        // notificación colgada) solo si el host ya no está vivo. Con la app simplemente en
        // segundo plano (Inicio, otra app, pantalla apagada) esto no se llama.
        main.postDelayed({
            if (!hostAlive) stopSelf()
        }, 600L)
        super.onTaskRemoved(rootIntent)
    }
}
