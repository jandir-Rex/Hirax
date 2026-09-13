import 'dart:async';
import 'package:flutter_tts/flutter_tts.dart';

class TtsService {
  static final TtsService _instance = TtsService._internal();
  factory TtsService() => _instance;
  TtsService._internal();

  final FlutterTts _tts = FlutterTts();
  bool _inicializado = false;

  Future<void> inicializar() async {
    if (_inicializado) return;
    await _tts.awaitSpeakCompletion(true);
    await _tts.setLanguage('es-PE');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    _inicializado = true;
  }

  /// Habla y ESPERA a que el audio termine completamente antes de retornar.
  Future<void> hablar(String texto) async {
    await inicializar();
    await _tts.stop();

    final completer = Completer<void>();

    _tts.setCompletionHandler(() {
      if (!completer.isCompleted) completer.complete();
    });

    // Por si el TTS falla o es interrumpido
    _tts.setCancelHandler(() {
      if (!completer.isCompleted) completer.complete();
    });

    _tts.setErrorHandler((msg) {
      if (!completer.isCompleted) completer.complete();
    });

    await _tts.speak(texto);

    // Espera a que termine, con timeout de seguridad de 30 segundos
    await completer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {},
    );
  }

  Future<void> detener() async {
    await _tts.stop();
  }

  Future<void> hablarConPausa(List<String> frases) async {
    for (final frase in frases) {
      await hablar(frase);
      await Future.delayed(const Duration(milliseconds: 800));
    }
  }

  Future<void> anunciarBienvenida(String nombre) async {
    await hablar(
      'Bienvenido $nombre. Soy Hirax, tu asistente. '
      'Di Hirax seguido de un comando para empezar. '
      'Por ejemplo: Hirax, muéstrame el QR.',
    );
  }

  Future<void> anunciarSosEnviado() async {
    await hablar(
      'Alerta de emergencia enviada. '
      'Tu cuidador ha sido notificado con tu ubicación.',
    );
  }

  Future<void> anunciarMensaje(String nombreRemitente) async {
    await hablar(
      'Tienes un nuevo mensaje de audio de $nombreRemitente. '
      'Reproduciendo ahora.',
    );
  }

  void dispose() {
    _tts.stop();
  }
}