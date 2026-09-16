// lib/services/nfc_service.dart
//
// NfcService — Singleton
//
// El tag NFC (NTAG215) no guarda ninguna credencial WiFi — solo guarda un
// marcador de texto fijo ("HIRAX_PAIR_BASTON"). Su único trabajo es ser
// un disparador físico alterno del mismo flujo que ya dispara la voz:
// "intentar enviar las credenciales guardadas al bastón por BLE".
//
// Dos responsabilidades separadas:
//  1. CONFIGURACIÓN (rol cuidador): escribir el marcador en un tag nuevo,
//     una sola vez por bastón.
//  2. DISPARADOR (rol invidente): escuchar continuamente mientras la app
//     está abierta, y disparar el callback cuando detecta el tag correcto.

import 'dart:convert';
import 'dart:typed_data';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:nfc_manager_ndef/nfc_manager_ndef.dart';

class NfcService {
  static final NfcService _instance = NfcService._internal();
  factory NfcService() => _instance;
  NfcService._internal();

  /// Texto fijo que identifica un tag como "tag de vinculación de Hirax".
  /// No es secreto ni sensible — es solo un marcador de reconocimiento.
  static const String marcadorVinculacion = 'HIRAX_PAIR_BASTON';

  bool _escuchandoContinuo = false;

  Future<bool> disponible() async {
    try {
      return await NfcManager.instance.isAvailable();
    } catch (_) {
      return false;
    }
  }

  // ===========================================================================
  //  CONFIGURACIÓN — escribir el tag (rol cuidador, una vez por bastón)
  // ===========================================================================

  /// Inicia una sesión de una sola escritura. Llama [onExito] si se
  /// escribió correctamente, o [onError] con un mensaje legible si algo
  /// falla (tag no compatible, no escribible, etc.).
  Future<void> escribirTagVinculacion({
    required void Function() onExito,
    required void Function(String mensaje) onError,
  }) async {
    final ok = await disponible();
    if (!ok) {
      onError('NFC no está disponible en este dispositivo.');
      return;
    }

    try {
      await NfcManager.instance.startSession(
        pollingOptions: {
          NfcPollingOption.iso14443, // NTAG21x (el que ya tienes) usa este modo
        },
        onDiscovered: (NfcTag tag) async {
          final ndef = Ndef.from(tag);
          if (ndef == null) {
            await NfcManager.instance.stopSession();
            onError('Este tag no es compatible con NDEF.');
            return;
          }
          if (!ndef.isWritable) {
            await NfcManager.instance.stopSession();
            onError('Este tag no se puede escribir (puede estar bloqueado).');
            return;
          }

          try {
            final registro = _crearRegistroTexto(marcadorVinculacion);
            await ndef.write(message: NdefMessage(records: [registro]));
            await NfcManager.instance.stopSession();
            onExito();
          } catch (e) {
            await NfcManager.instance.stopSession();
            onError('Error escribiendo el tag: $e');
          }
        },
      );
    } catch (e) {
      onError('Error iniciando sesión NFC: $e');
    }
  }

  // ===========================================================================
  //  DISPARADOR — escucha continua (rol invidente)
  // ===========================================================================

  /// Arranca una escucha "continua": cada vez que detecta un tag, lo lee,
  /// y si el contenido coincide con [marcadorVinculacion] llama a
  /// [onDisparo]. Luego de procesar cualquier tag (coincida o no), vuelve
  /// a abrir una nueva sesión automáticamente, para seguir escuchando
  /// mientras la app está en primer plano — hasta que se llame
  /// [detenerEscuchaContinua].
  Future<void> iniciarEscuchaContinua({
    required void Function() onDisparo,
  }) async {
    if (_escuchandoContinuo) return;
    _escuchandoContinuo = true;
    await _cicloEscucha(onDisparo);
  }

  Future<void> _cicloEscucha(void Function() onDisparo) async {
    if (!_escuchandoContinuo) return;

    final ok = await disponible();
    if (!ok) {
      print('▶ [NFC] No disponible en este dispositivo, escucha continua cancelada.');
      _escuchandoContinuo = false;
      return;
    }

    try {
      await NfcManager.instance.startSession(
        pollingOptions: {
          NfcPollingOption.iso14443,
        },
        onDiscovered: (NfcTag tag) async {
          final texto = await _leerTextoDelTag(tag);
          await NfcManager.instance.stopSession();

          if (texto == marcadorVinculacion) {
            print('▶ [NFC] Tag de vinculación detectado.');
            onDisparo();
          } else {
            print('▶ [NFC] Tag detectado pero no coincide con el marcador.');
          }

          // Reabrir la sesión para seguir "escuchando" el próximo toque.
          if (_escuchandoContinuo) {
            await Future.delayed(const Duration(milliseconds: 400));
            _cicloEscucha(onDisparo);
          }
        },
      );
    } catch (e) {
      print('▶ [NFC] Error en sesión continua: $e');
      // Reintenta tras una pausa corta en vez de morir silenciosamente.
      if (_escuchandoContinuo) {
        await Future.delayed(const Duration(seconds: 2));
        _cicloEscucha(onDisparo);
      }
    }
  }

  Future<void> detenerEscuchaContinua() async {
    _escuchandoContinuo = false;
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }

  // ===========================================================================
  //  Helpers — construcción/lectura de un registro NDEF de tipo texto
  //  (implementado a mano, sin depender de constructores de conveniencia
  //  que puedan variar entre versiones del paquete)
  // ===========================================================================

  NdefRecord _crearRegistroTexto(String texto, {String idioma = 'es'}) {
    final idiomaBytes = utf8.encode(idioma);
    final textoBytes = utf8.encode(texto);
    final statusByte = idiomaBytes.length; // bit alto en 0 = UTF-8
    final payload = Uint8List.fromList([statusByte, ...idiomaBytes, ...textoBytes]);

    return NdefRecord(
      typeNameFormat: TypeNameFormat.wellKnown,
      type: Uint8List.fromList([0x54]), // 'T' — Text Record
      identifier: Uint8List(0),
      payload: payload,
    );
  }

  Future<String?> _leerTextoDelTag(NfcTag tag) async {
    try {
      final ndef = Ndef.from(tag);
      if (ndef == null) return null;

      final mensaje = ndef.cachedMessage;
      if (mensaje == null || mensaje.records.isEmpty) return null;

      final registro = mensaje.records.first;
      final payload = registro.payload;
      if (payload.isEmpty) return null;

      final statusByte = payload[0];
      final longitudIdioma = statusByte & 0x3F;
      final inicioTexto = 1 + longitudIdioma;
      if (inicioTexto >= payload.length) return null;

      return utf8.decode(payload.sublist(inicioTexto));
    } catch (e) {
      print('▶ [NFC] Error leyendo tag: $e');
      return null;
    }
  }
}