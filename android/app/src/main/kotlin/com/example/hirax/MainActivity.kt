package com.example.hirax

import android.content.Intent
import android.media.AudioManager
import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity actualizada.
 *
 * CAMBIOS respecto a la versión anterior:
 *  - Registra el EventChannel "com.example.hirax/stt_events"
 *    que HiraxAudioService usa para mandar texto reconocido a Flutter.
 *  - Agrega métodos "iniciarServicio" y "detenerServicio" al MethodChannel
 *    existente "com.example.hirax/audio".
 *  - Conserva los métodos "silenciarSonidoStt" y "restaurarSonidoStt"
 *    que ya tenías (no se rompe nada).
 */
class MainActivity : FlutterActivity() {

    private val METHOD_CHANNEL = "com.example.hirax/audio"
    private val EVENT_CHANNEL  = "com.example.hirax/stt_events"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ── MethodChannel (ya existía + nuevos métodos) ────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager

                when (call.method) {

                    // ← YA EXISTÍAN, no tocar
                    "silenciarSonidoStt" -> {
                        audioManager.adjustStreamVolume(
                            AudioManager.STREAM_SYSTEM,
                            AudioManager.ADJUST_MUTE, 0
                        )
                        result.success(null)
                    }
                    "restaurarSonidoStt" -> {
                        audioManager.adjustStreamVolume(
                            AudioManager.STREAM_SYSTEM,
                            AudioManager.ADJUST_UNMUTE, 0
                        )
                        result.success(null)
                    }

                    // ← NUEVOS: control del ForegroundService
                    "iniciarServicio" -> {
                        val intent = Intent(this, HiraxAudioService::class.java)
                        startForegroundService(intent)
                        result.success(null)
                    }
                    "detenerServicio" -> {
                        val intent = Intent(this, HiraxAudioService::class.java)
                        stopService(intent)
                        result.success(null)
                    }
                    "pausarServicio" -> {
                        val intent = Intent(this, HiraxAudioService::class.java).apply {
                            action = "PAUSAR"
                        }
                        startService(intent)
                        result.success(null)
                    }
                    "reanudarServicio" -> {
                        val intent = Intent(this, HiraxAudioService::class.java).apply {
                            action = "REANUDAR"
                        }
                        startService(intent)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        // ── EventChannel (nuevo): recibe texto del ForegroundService ───────
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    // Guardamos el sink en el companion object del servicio
                    // para que pueda enviar eventos directamente
                    HiraxAudioService.eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    HiraxAudioService.eventSink = null
                }
            })
    }
}