package com.example.hirax

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import io.flutter.plugin.common.EventChannel
import kotlin.math.min
import kotlin.math.sqrt

/**
 * HiraxAudioService — v3 (activación por gesto + wake word "Hirax")
 *
 * HISTORIAL:
 * v1: loop continuo llamando a startListening() cada ~4-5s, esperando
 *     escuchar "Hirax". Cada ciclo disparaba el beep del sistema — por eso
 *     sonaba constantemente durante todo el día.
 * v2: se reemplazó el loop por detección de agitado (acelerómetro). El
 *     servicio queda en reposo y solo llama a startListening() cuando el
 *     usuario agita el celular. Se quitó también el requisito de decir
 *     "Hirax" — lo que se dijera tras agitar se mandaba directo como
 *     comando.
 * v3 (ESTA VERSIÓN): se mantiene el gesto de agitar de v2 (resuelve el
 *     problema real del beep constante), pero se restaura el wake word
 *     "Hirax" — es una decisión de marca, no técnica: Hirax se está
 *     construyendo con miras a un futuro registro/patente, y decir su
 *     nombre en cada interacción refuerza esa identidad.
 *
 *     Flujo v3: el usuario agita el celular → vibración de confirmación →
 *     se abre el micrófono (beep del sistema, una sola vez por gesto) →
 *     el usuario dice "Hirax, <comando>" → si se detecta "Hirax" al
 *     inicio (con tolerancia a errores de transcripción), se extrae y
 *     envía solo el <comando> a Flutter. Si no se detecta "Hirax", el
 *     servicio vuelve a reposo sin ejecutar nada — el usuario debe
 *     agitar de nuevo e intentarlo.
 *
 * NOTA (pendiente a futuro, no implementado aún): la arquitectura de dos
 * motores con Sherpa-ONNX detectando "Hirax" localmente (sin pasar por
 * SpeechRecognizer de Android) eliminaría el beep del todo sin perder
 * nada de la marca, pero requiere más tiempo de implementación.
 */
class HiraxAudioService : Service(), SensorEventListener {

    companion object {
        const val TAG = "HiraxAudioService"
        const val CHANNEL_ID = "hirax_audio_channel"
        const val NOTIF_ID = 1001

        // ── Umbral de detección de agitado ──────────────────────────────
        // 2.7g es un valor típico para diferenciar un agitado deliberado
        // de movimientos normales (caminar, sacar el celular del bolsillo).
        // Si en las pruebas se dispara muy fácil o muy difícil, este es el
        // número a ajustar.
        const val SHAKE_THRESHOLD_GRAVITY = 2.7f
        const val SHAKE_DEBOUNCE_MS = 1200L // tiempo mínimo entre agitados válidos

        // ── Wake word "Hirax" ────────────────────────────────────────────
        // El STT de Android suele transcribir mal nombres inventados. Estas
        // son variantes típicas que se han visto (o son previsibles) para
        // "Hirax" en es-PE. Si en pruebas reales aparecen otras variantes
        // frecuentes, agrégalas aquí.
        val WAKE_VARIANTS = listOf(
            "hirax", "hiraxs", "hira", "hirak", "hilax", "hidrax",
            "irax", "iraq", "iris", "jirax", "girax", "hairax",
            "highrax", "hirats", "hiratx", "hiraz"
        )

        // Distancia de Levenshtein máxima para considerar que una palabra
        // "es" la wake word (tolera errores de transcripción sin abrir la
        // puerta a falsos positivos con palabras comunes).
        const val DISTANCIA_MIN_WAKE_WORD = 2

        @Volatile var eventSink: EventChannel.EventSink? = null
    }

    private var activo  = false
    private var pausado = false
    private var enSesionEscucha = false // true mientras el SpeechRecognizer está activo

    private var stt: SpeechRecognizer? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private lateinit var audioManager: AudioManager
    private lateinit var sensorManager: SensorManager
    private var acelerometro: Sensor? = null
    private var vibrador: Vibrator? = null

    private var audioFocusRequest: AudioFocusRequest? = null
    private var reiniciarRunnable: Runnable? = null
    private var reanudarRunnable: Runnable? = null

    private var ultimoAgitado = 0L

    // ── Ciclo de vida ─────────────────────────────────────────────────────

    override fun onCreate() {
        super.onCreate()
        audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
        sensorManager = getSystemService(SENSOR_SERVICE) as SensorManager
        acelerometro = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        vibrador = getSystemService(VIBRATOR_SERVICE) as? Vibrator
        crearCanalNotificacion()
        adquirirWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            "PAUSAR" -> {
                pausado = true
                cancelarReinicio()
                cancelarReanudacion()
                detenerStt()
                liberarFocoAudio()
                enSesionEscucha = false
                Log.d(TAG, "Pausado para TTS.")
            }
            "REANUDAR" -> {
                cancelarReanudacion()
                // Pequeño margen antes de volver a aceptar gestos, para no
                // capturar una sacudida accidental justo cuando el usuario
                // deja de sostener el celular tras el TTS.
                reanudarRunnable = Runnable {
                    reanudarRunnable = null
                    pausado = false
                }.also { mainHandler.postDelayed(it, 400) }
                Log.d(TAG, "Reanudado — esperando gesto de agitar.")
            }
            else -> {
                if (!activo) {
                    startForeground(NOTIF_ID, construirNotificacion())
                    activo = true
                    registrarSensor()
                    Log.d(TAG, "Servicio iniciado — esperando gesto de agitar.")
                }
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        activo = false
        cancelarReinicio()
        cancelarReanudacion()
        desregistrarSensor()
        destruirStt()
        liberarFocoAudio()
        wakeLock?.release()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // ── Sensor de agitado ────────────────────────────────────────────────

    private fun registrarSensor() {
        acelerometro?.let {
            sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
        } ?: Log.w(TAG, "Este dispositivo no tiene acelerómetro disponible.")
    }

    private fun desregistrarSensor() {
        sensorManager.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null) return
        if (!activo || pausado || enSesionEscucha) return

        val x = event.values[0]
        val y = event.values[1]
        val z = event.values[2]

        val gForce = sqrt((x * x + y * y + z * z).toDouble()) / SensorManager.GRAVITY_EARTH

        if (gForce > SHAKE_THRESHOLD_GRAVITY) {
            val ahora = System.currentTimeMillis()
            if (ahora - ultimoAgitado < SHAKE_DEBOUNCE_MS) return
            ultimoAgitado = ahora

            Log.d(TAG, "Agitado detectado (${"%.1f".format(gForce)}g) — iniciando escucha.")
            vibrarConfirmacion()
            escuchar()
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun vibrarConfirmacion() {
        try {
            val v = vibrador ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                v.vibrate(VibrationEffect.createOneShot(120, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                v.vibrate(120)
            }
        } catch (e: Exception) {
            Log.w(TAG, "vibrarConfirmacion error: ${e.message}")
        }
    }

    // Vibración corta y doble para indicar "te escuché pero no dijiste
    // Hirax" — feedback útil para que el usuario sepa que debe reintentar
    // (agitando de nuevo) en vez de pensar que Hirax no funcionó.
    private fun vibrarSinWakeWord() {
        try {
            val v = vibrador ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val pattern = longArrayOf(0, 60, 80, 60)
                v.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                v.vibrate(longArrayOf(0, 60, 80, 60), -1)
            }
        } catch (e: Exception) {
            Log.w(TAG, "vibrarSinWakeWord error: ${e.message}")
        }
    }

    // ── SpeechRecognizer — "single-shot", disparado solo por gesto ────────

    private fun escuchar() {
        if (!activo || pausado) return
        enSesionEscucha = true

        pedirFocoAudio()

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
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2500L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
        }

        try {
            stt?.startListening(sttIntent)
            Log.d(TAG, "Escuchando — esperando \"Hirax, <comando>\"…")
        } catch (e: Exception) {
            Log.e(TAG, "startListening error: ${e.message}")
            liberarFocoAudio()
            enSesionEscucha = false
        }
    }

    private fun detenerStt() {
        try { stt?.cancel() } catch (_: Exception) {}
    }

    private fun destruirStt() {
        try {
            stt?.stopListening()
            stt?.destroy()
            stt = null
        } catch (_: Exception) {}
    }

    // Solo se usa para reintentos técnicos puntuales (recognizer ocupado /
    // en mal estado) — NO para volver a escuchar automáticamente tras un
    // "no escuché nada" o "no dijiste Hirax", eso requiere un nuevo
    // agitado del usuario.
    private fun reintentarTecnico(ms: Long) {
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

    private fun cancelarReanudacion() {
        reanudarRunnable?.let { mainHandler.removeCallbacks(it) }
        reanudarRunnable = null
    }

    // ── AudioFocus ────────────────────────────────────────────────────────

    private fun pedirFocoAudio() {
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()

            audioFocusRequest = AudioFocusRequest.Builder(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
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

    // ── Wake word "Hirax" ────────────────────────────────────────────────

    /**
     * Intenta extraer el comando de un texto reconocido, exigiendo que
     * empiece con la wake word "Hirax" (tolerando errores típicos de
     * transcripción). Devuelve el comando (sin la wake word) si hubo
     * match, o null si el texto no empieza con algo parecido a "Hirax".
     */
    private fun extraerComando(textoOriginal: String): String? {
        val texto = textoOriginal.trim()
        if (texto.isEmpty()) return null

        // Separadores comunes tras decir "Hirax": coma, dos puntos, o
        // simplemente un espacio antes del resto del comando.
        val palabras = texto.split(Regex("[\\s,:;]+")).filter { it.isNotBlank() }
        if (palabras.isEmpty()) return null

        // 1) Probar la primera palabra sola contra las variantes.
        if (esWakeWord(palabras[0])) {
            return texto.substring(palabras[0].length).trim(' ', ',', ':', ';')
        }

        // 2) Probar las dos primeras palabras juntas (por si el STT separó
        //    "Hirax" en dos tokens, ej. "hi rax").
        if (palabras.size >= 2) {
            val juntas = palabras[0] + palabras[1]
            if (esWakeWord(juntas)) {
                val prefijoLen = palabras[0].length + 1 + palabras[1].length
                return texto.substring(min(prefijoLen, texto.length)).trim(' ', ',', ':', ';')
            }
        }

        return null
    }

    private fun esWakeWord(palabra: String): Boolean {
        val normalizada = quitarTildes(palabra.lowercase())
        for (variante in WAKE_VARIANTS) {
            if (levenshtein(normalizada, variante) <= DISTANCIA_MIN_WAKE_WORD) return true
        }
        return false
    }

    private fun quitarTildes(s: String): String {
        return s
            .replace('á', 'a').replace('é', 'e').replace('í', 'i')
            .replace('ó', 'o').replace('ú', 'u').replace('ñ', 'n')
    }

    private fun levenshtein(a: String, b: String): Int {
        val dp = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) dp[i][0] = i
        for (j in 0..b.length) dp[0][j] = j
        for (i in 1..a.length) {
            for (j in 1..b.length) {
                val costo = if (a[i - 1] == b[j - 1]) 0 else 1
                dp[i][j] = minOf(
                    dp[i - 1][j] + 1,      // borrar
                    dp[i][j - 1] + 1,      // insertar
                    dp[i - 1][j - 1] + costo // sustituir
                )
            }
        }
        return dp[a.length][b.length]
    }

    // ── Listener ──────────────────────────────────────────────────────────

    private val listener = object : RecognitionListener {

        override fun onReadyForSpeech(params: Bundle?) {}

        override fun onBeginningOfSpeech() {
            liberarFocoAudio()
        }

        override fun onEndOfSpeech() {
            try { stt?.stopListening() } catch (_: Exception) {}
        }

        override fun onResults(results: Bundle?) {
            enSesionEscucha = false

            val candidatos = results
                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?: arrayListOf()

            Log.d(TAG, "Candidatos: $candidatos")

            // Se prueba cada candidato del STT hasta encontrar uno que
            // empiece con "Hirax" — así, si el mejor candidato transcribió
            // mal la wake word pero una alternativa sí la reconoció bien,
            // igual se acepta el comando.
            var comando: String? = null
            for (candidato in candidatos) {
                comando = extraerComando(candidato)
                if (comando != null) break
            }

            if (!comando.isNullOrBlank()) {
                Log.d(TAG, "Wake word detectada — comando: \"$comando\"")
                enviarTexto(comando)
            } else {
                Log.d(TAG, "No se detectó \"Hirax\" al inicio — se descarta.")
                vibrarSinWakeWord()
            }
            // Sin reinicio automático — el servicio vuelve a reposo hasta
            // el próximo agitado.
        }

        override fun onError(error: Int) {
            enSesionEscucha = false
            liberarFocoAudio()
            Log.w(TAG, "STT error código: $error")

            when (error) {
                // Errores técnicos genuinos: vale la pena un reintento
                // corto y silencioso (sin esperar otro agitado), porque
                // no es que el usuario no dijo nada, es que el
                // reconocedor quedó en mal estado.
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
                SpeechRecognizer.ERROR_CLIENT -> {
                    destruirStt()
                    reintentarTecnico(1000)
                }
                // Todo lo demás (sin habla, timeout, red, etc.) — no
                // reintenta solo. El usuario tendrá que agitar de nuevo.
                else -> { /* vuelve a reposo */ }
            }
        }

        override fun onPartialResults(partialResults: Bundle?) {}
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    // ── Helpers ───────────────────────────────────────────────────────────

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
            description = "Hirax esperando el gesto de agitar."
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
            .setContentTitle("Hirax listo")
            .setContentText("Agita el celular y di \"Hirax, tu comando\"")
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