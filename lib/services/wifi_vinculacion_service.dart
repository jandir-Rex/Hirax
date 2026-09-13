// lib/services/wifi_vinculacion_service.dart
//
// WifiVinculacionService — Singleton
// Maneja el envío (rol cuidador) y recepción (rol invidente) de
// credenciales WiFi, con historial y deduplicación en Firestore.
// Sigue el mismo patrón de colección raíz + query por campo que MensajeService.

import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/wifi_config_model.dart';
import '../utils/constants.dart';

class WifiVinculacionService {
  static final WifiVinculacionService _instance = WifiVinculacionService._internal();
  factory WifiVinculacionService() => _instance;
  WifiVinculacionService._internal();

  final _db = FirebaseFirestore.instance;
  final _secureStorage = const FlutterSecureStorage();

  // ===========================================================================
  //  LADO CUIDADOR — enviar credenciales
  // ===========================================================================

  Future<String?> enviarCredencialesQr(
    String rawQr, {
    required String tipo,
    bool forzarReemplazo = false,
  }) async {
    final parsed = WifiQrParser.parse(rawQr);
    if (parsed == null) return 'Ese código no es un QR de WiFi válido';

    return enviarCredenciales(
      ssid: parsed['ssid']!,
      pass: parsed['pass']!,
      tipo: tipo,
      origen: 'qr',
      forzarReemplazo: forzarReemplazo,
    );
  }

  Future<String?> enviarCredenciales({
    required String ssid,
    required String pass,
    required String tipo,
    String origen = 'manual',
    bool forzarReemplazo = false,
  }) async {
    final cuidadorUid = FirebaseAuth.instance.currentUser?.uid;
    if (cuidadorUid == null) return 'No hay sesión activa';

    final cuidadorDoc = await _db.collection(AppConstants.colUsers).doc(cuidadorUid).get();
    final cuidador = cuidadorDoc.data();
    final invidenteUid = cuidador?['invidenteref'] as String?;
    final nombreCuidador = cuidador?['nombre'] as String? ?? 'Tu cuidador';

    if (invidenteUid == null || invidenteUid.isEmpty) {
      return 'No estás vinculado a ningún invidente todavía';
    }

    // Deduplicación — mismo SSID+pass ya guardado para este invidente
    final existentes = await _db
        .collection(AppConstants.colWifiHistorial)
        .where('para', isEqualTo: invidenteUid)
        .where('ssid', isEqualTo: ssid)
        .where('pass', isEqualTo: pass)
        .limit(1)
        .get();

    if (existentes.docs.isNotEmpty) {
      return 'Esta red ya estaba guardada, no se envió de nuevo';
    }

    // Si es hotspot, revisar si ya hay uno activo con otro SSID
    if (tipo == 'hotspot' && !forzarReemplazo) {
      final actual = await _db
          .collection(AppConstants.colWifiConfig)
          .where('para', isEqualTo: invidenteUid)
          .where('tipo', isEqualTo: 'hotspot')
          .limit(1)
          .get();

      if (actual.docs.isNotEmpty && actual.docs.first.data()['ssid'] != ssid) {
        return 'CONFIRMAR_REEMPLAZO';
      }
    }

    final cred = WifiCredModel(
      de: cuidadorUid,
      deNombre: nombreCuidador,
      para: invidenteUid,
      ssid: ssid,
      pass: pass,
      tipo: tipo,
      origen: origen,
      estado: 'pendiente',
      timestamp: DateTime.now(),
    );

    // Siempre queda en histórico
    await _db.collection(AppConstants.colWifiHistorial).add(cred.toMap());

    // Si es hotspot, además actualiza/crea el doc "activo" (borrando el anterior si existía)
    if (tipo == 'hotspot') {
      final actual = await _db
          .collection(AppConstants.colWifiConfig)
          .where('para', isEqualTo: invidenteUid)
          .where('tipo', isEqualTo: 'hotspot')
          .get();
      for (final doc in actual.docs) {
        await doc.reference.delete();
      }
      await _db.collection(AppConstants.colWifiConfig).add(cred.toMap());
    }

    return null; // éxito
  }

  // ===========================================================================
  //  LADO INVIDENTE — escuchar credenciales pendientes (mismo patrón que MensajeService)
  // ===========================================================================

  /// Solo credenciales pendientes — igual que escucharMensajes() con leido:false
  Stream<List<WifiCredModel>> escucharCredencialesPendientes(String paraUid) {
    return _db
        .collection(AppConstants.colWifiConfig)
        .where('para', isEqualTo: paraUid)
        .where('estado', isEqualTo: 'pendiente')
        .snapshots()
        .map((snap) {
          final lista = snap.docs
              .map((doc) => WifiCredModel.fromMap(doc.id, doc.data()))
              .toList();
          lista.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          return lista;
        });
  }

  Future<void> guardarLocalYMarcar(WifiCredModel cred, String nuevoEstado) async {
    await _secureStorage.write(key: 'wifi_hotspot_ssid', value: cred.ssid);
    await _secureStorage.write(key: 'wifi_hotspot_pass', value: cred.pass);
    await _db.collection(AppConstants.colWifiConfig).doc(cred.id).update({'estado': nuevoEstado});
  }

  Future<void> marcarEstado(String credId, String nuevoEstado) async {
    await _db.collection(AppConstants.colWifiConfig).doc(credId).update({'estado': nuevoEstado});
  }

  Future<Map<String, String>?> credencialesGuardadasLocal() async {
    final ssid = await _secureStorage.read(key: 'wifi_hotspot_ssid');
    final pass = await _secureStorage.read(key: 'wifi_hotspot_pass');
    if (ssid == null || pass == null) return null;
    return {'ssid': ssid, 'pass': pass};
  }
}