package com.example.hirax

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import io.flutter.plugin.common.EventChannel
import java.util.Locale
import kotlin.math.min

class HiraxAudioService : Service() {

    companion object {
        const val TAG = "HiraxAudioService"
        const val CHANNEL_ID = "hirax_audio_channel"
        const val NOTIF_ID = 1001
        const val MAX_DIST = 2

        val WAKE_VARIANTS = listOf(
            "hirax", "hirac", "hirak", "hirack", "hiracks", "hiracs",
            "hierax", "hierac", "hierak", "hierack",
            "hyrax", "hyrac", "hyrak",
            "herax", "herac", "herak", "herack",
            "hirap", "hirav", "hiraks",
            "irax", "irac", "irak", "irack", "iracks", "iraks",
            "iraq", "iraqs", "airax",
            "yerax", "yerac", "yerak", "yerack",
            "jirax", "jirac", "jirak", "jirack",
            "jerax", "jerac", "jerak",
            "airax", "airac", "airak",
            "eirax", "eirac", "eirak",
        )

        @Volatile var eventSink: EventChannel.EventSink? = null
    }

    private var activo  = false
    private var pausado = false

    private var stt: SpeechRecognizer? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private lateinit var audioManager: AudioManager

    private var volSystem = -1
    private var volRing   = -1
    private var volNotif  = -1

    private var audioFocusRequest: AudioFocusRequest? = null
    private var reiniciarRunnable: Runnable? = null

    // ── Ciclo de vida ─────────────────────────────────────────────────────

    override fun onCreate() {
        super.onCreate()
        audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
        crearCanalNotificacion()
        adquirirWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            "PAUSAR" -> {
                pausado = true
                cancelarReinicio()
                detenerStt()
                liberarFocoAudio()
                Log.d(TAG, "Pausado para TTS.")
            }
            "REANUDAR" -> {
                pausado = false
                mainHandler.postDelayed({
                    if (!pausado) escuchar()
                }, 1500)
                Log.d(TAG, "Reanudado.")
            }
            else -> {
                if (!activo) {
                    startForeground(NOTIF_ID, construirNotificacion())
                    activo = true
                    escuchar()
                    Log.d(TAG, "Servicio iniciado.")
                }
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        activo = false
        cancelarReinicio()
        destruirStt()
        liberarFocoAudio()
        restaurarTodo()
        wakeLock?.release()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // ── SpeechRecognizer ──────────────────────────────────────────────────

    private fun escuchar() {
        if (!activo || pausado) return

        pedirFocoAudio()
        silenciarTodo()

        if (stt == null) {
            stt = SpeechRecognizer.createSpeechRecognizer(this).also {
                it.setRecognitionListener(listener)
            }
        }

        val sttIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                     RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "es-PE")
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "es-PE")
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 3500L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2500L)
        }

        try {
            stt?.startListening(sttIntent)

            mainHandler.postDelayed({ if (!pausado) silenciarTodo() }, 80)
            mainHandler.postDelayed({ if (!pausado) silenciarTodo() }, 200)
            mainHandler.postDelayed({ if (!pausado) silenciarTodo() }, 350)

            Log.d(TAG, "Escuchando…")
        } catch (e: Exception) {
            Log.e(TAG, "startListening error: ${e.message}")
            liberarFocoAudio()
            restaurarTodo()
            reiniciarTras(600)
        }
    }

    private fun detenerStt() {
        try { stt?.stopListening() } catch (_: Exception) {}
        restaurarTodo()
    }

    private fun destruirStt() {
        try {
            stt?.stopListening()
            stt?.destroy()
            stt = null
        } catch (_: Exception) {}
        restaurarTodo()
    }

    private fun reiniciarTras(ms: Long) {
        cancelarReinicio()
        reiniciarRunnable = Runnable {
            reiniciarRunnable = null
            if (!pausado) escuchar()
        }.also { mainHandler.postDelayed(it, ms) }
    }

    private fun cancelarReinicio() {
        reiniciarRunnable?.let { mainHandler.removeCallbacks(it) }
        reiniciarRunnable = null
    }

    // ── AudioFocus ────────────────────────────────────────────────────────

    private fun pedirFocoAudio() {
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()

            audioFocusRequest = AudioFocusRequest.Builder(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE
            )
                .setAudioAttributes(attrs)
                .setAcceptsDelayedFocusGain(false)
                .setOnAudioFocusChangeListener { }
                .build()

            audioManager.requestAudioFocus(audioFocusRequest!!)
        } catch (e: Exception) {
            Log.w(TAG, "pedirFocoAudio error: ${e.message}")
        }
    }

    private fun liberarFocoAudio() {
        try {
            audioFocusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            audioFocusRequest = null
        } catch (e: Exception) {
            Log.w(TAG, "liberarFocoAudio error: ${e.message}")
        }
    }

    // ── Listener ──────────────────────────────────────────────────────────

    private val listener = object : RecognitionListener {

        override fun onReadyForSpeech(params: Bundle?) {
            if (!pausado) silenciarTodo()
            mainHandler.postDelayed({ if (!pausado) silenciarTodo() }, 150)
        }

        override fun onBeginningOfSpeech() {
            liberarFocoAudio()
            restaurarTodo()
        }

        override fun onEndOfSpeech() {
            try { stt?.stopListening() } catch (_: Exception) {}
        }

        override fun onResults(results: Bundle?) {
            restaurarTodo()

            val candidatos = results
                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?.map { normalizar(it) }
                ?: emptyList()

            Log.d(TAG, "Candidatos: $candidatos")

            val mejorMatch = candidatos
                .map { texto -> texto to distanciaMinWakeWord(texto) }
                .filter { (_, dist) -> dist <= MAX_DIST }
                .minByOrNull { (_, dist) -> dist }
                ?.first

            if (mejorMatch != null) {
                Log.d(TAG, "Wake word detectado en: \"$mejorMatch\"")
                enviarTexto(mejorMatch)
            } else {
                Log.d(TAG, "Sin wake word en candidatos.")
            }

            reiniciarTras(300)
        }

        override fun onError(error: Int) {
            restaurarTodo()
            Log.w(TAG, "STT error código: $error")

            val delay = when (error) {
                SpeechRecognizer.ERROR_NO_MATCH,
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT    -> 300L

                SpeechRecognizer.ERROR_RECOGNIZER_BUSY   -> {
                    destruirStt()
                    liberarFocoAudio()
                    1200L
                }

                SpeechRecognizer.ERROR_NETWORK,
                SpeechRecognizer.ERROR_SERVER            -> 2500L

                else                                     -> 600L
            }
            reiniciarTras(delay)
        }

        override fun onPartialResults(partialResults: Bundle?) {}
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    // ── Wake word fuzzy (Levenshtein) ─────────────────────────────────────

    private fun distanciaMinWakeWord(texto: String): Int {
        val tokens = texto.split(" ").filter { it.isNotEmpty() }
        var minDist = Int.MAX_VALUE
        for (token in tokens) {
            for (variante in WAKE_VARIANTS) {
                val d = levenshtein(token, variante)
                if (d < minDist) minDist = d
                if (minDist == 0) return 0
            }
        }
        return minDist
    }

    private fun levenshtein(a: String, b: String): Int {
        if (a == b) return 0
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length

        val dp = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) dp[i][0] = i
        for (j in 0..b.length) dp[0][j] = j

        for (i in 1..a.length) {
            for (j in 1..b.length) {
                dp[i][j] = if (a[i - 1] == b[j - 1]) {
                    dp[i - 1][j - 1]
                } else {
                    1 + min(dp[i - 1][j - 1], min(dp[i - 1][j], dp[i][j - 1]))
                }
            }
        }
        return dp[a.length][b.length]
    }

    // ── Silencio — sin ringerMode para evitar error DND ───────────────────

    private fun silenciarTodo() {
        if (volSystem == -1) {
            try { volSystem = audioManager.getStreamVolume(AudioManager.STREAM_SYSTEM) } catch (_: Exception) {}
        }
        if (volRing == -1) {
            try { volRing = audioManager.getStreamVolume(AudioManager.STREAM_RING) } catch (_: Exception) {}
        }
        if (volNotif == -1) {
            try { volNotif = audioManager.getStreamVolume(AudioManager.STREAM_NOTIFICATION) } catch (_: Exception) {}
        }

        listOf(
            AudioManager.STREAM_SYSTEM,
            AudioManager.STREAM_RING,
            AudioManager.STREAM_NOTIFICATION,
            AudioManager.STREAM_DTMF,
        ).forEach { stream ->
            try { audioManager.adjustStreamVolume(stream, AudioManager.ADJUST_MUTE, 0) } catch (_: Exception) {}
        }

        try {
            audioManager.setStreamVolume(
                AudioManager.STREAM_SYSTEM, 0,
                AudioManager.FLAG_REMOVE_SOUND_AND_VIBRATE
            )
        } catch (_: Exception) {}
    }

    private fun restaurarTodo() {
        listOf(
            AudioManager.STREAM_SYSTEM,
            AudioManager.STREAM_RING,
            AudioManager.STREAM_NOTIFICATION,
            AudioManager.STREAM_DTMF,
        ).forEach { stream ->
            try { audioManager.adjustStreamVolume(stream, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
        }

        if (volSystem != -1) {
            try { audioManager.setStreamVolume(AudioManager.STREAM_SYSTEM, volSystem, 0) } catch (_: Exception) {}
            volSystem = -1
        }
        if (volRing != -1) {
            try { audioManager.setStreamVolume(AudioManager.STREAM_RING, volRing, 0) } catch (_: Exception) {}
            volRing = -1
        }
        if (volNotif != -1) {
            try { audioManager.setStreamVolume(AudioManager.STREAM_NOTIFICATION, volNotif, 0) } catch (_: Exception) {}
            volNotif = -1
        }
    }

    // ── Helpers ───────────────────────────────────────────────────────────

    private fun normalizar(texto: String): String = texto
        .lowercase(Locale.getDefault()).trim()
        .replace('á', 'a').replace('é', 'e').replace('í', 'i')
        .replace('ó', 'o').replace('ú', 'u').replace('ü', 'u')
        .replace('ñ', 'n')
        .replace(Regex("[¿?¡!,.]"), "")

    private fun enviarTexto(texto: String) {
        mainHandler.post {
            try { eventSink?.success(texto) }
            catch (e: Exception) { Log.e(TAG, "enviarTexto error: ${e.message}") }
        }
    }

    // ── Notificación ──────────────────────────────────────────────────────

    private fun crearCanalNotificacion() {
        val channel = NotificationChannel(
            CHANNEL_ID, "Hirax — Asistente activo",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Hirax escuchando en segundo plano."
            setShowBadge(false)
        }
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
            .createNotificationChannel(channel)
    }

    private fun construirNotificacion(): Notification {
        val pi = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Hirax escuchando")
            .setContentText("Di «Hirax» seguido de un comando")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(pi)
            .setOngoing(true)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private fun adquirirWakeLock() {
        wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Hirax::AudioWakeLock")
            .also { it.acquire() }
    }
}