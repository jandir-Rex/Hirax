import 'package:cloud_firestore/cloud_firestore.dart';

class WifiCredModel {
  final String id;
  final String de;         // uid del cuidador que envió
  final String deNombre;   // nombre del cuidador (para el TTS)
  final String para;       // uid del invidente destinatario
  final String ssid;
  final String pass;
  final String tipo;       // 'hotspot' | 'casa' | 'otro'
  final String origen;     // 'qr' | 'manual'
  final String estado;     // 'pendiente' | 'enviado_ble' | 'confirmado_esp32'
  final DateTime timestamp;

  WifiCredModel({
    this.id = '',
    required this.de,
    required this.deNombre,
    required this.para,
    required this.ssid,
    required this.pass,
    required this.tipo,
    required this.origen,
    this.estado = 'pendiente',
    required this.timestamp,
  });

  factory WifiCredModel.fromMap(String id, Map<String, dynamic> data) => WifiCredModel(
        id: id,
        de: data['de'] ?? '',
        deNombre: data['deNombre'] ?? 'Tu cuidador',
        para: data['para'] ?? '',
        ssid: data['ssid'] ?? '',
        pass: data['pass'] ?? '',
        tipo: data['tipo'] ?? 'otro',
        origen: data['origen'] ?? 'manual',
        estado: data['estado'] ?? 'pendiente',
        timestamp: (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now(),
      );

  Map<String, dynamic> toMap() => {
        'de': de,
        'deNombre': deNombre,
        'para': para,
        'ssid': ssid,
        'pass': pass,
        'tipo': tipo,
        'origen': origen,
        'estado': estado,
        'timestamp': Timestamp.fromDate(timestamp),
      };
}

/// Parser del formato estándar de QR de routers: WIFI:T:WPA;S:mired;P:miclave;;
class WifiQrParser {
  static Map<String, String>? parse(String raw) {
    if (!raw.startsWith('WIFI:')) return null;

    final ssidMatch = RegExp(r'S:((?:\\.|[^;])*);').firstMatch(raw);
    final passMatch = RegExp(r'P:((?:\\.|[^;])*);').firstMatch(raw);
    if (ssidMatch == null || ssidMatch.group(1)!.isEmpty) return null;

    String unescape(String s) => s
        .replaceAll(r'\;', ';')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\:', ':')
        .replaceAll(r'\\', r'\');

    return {
      'ssid': unescape(ssidMatch.group(1) ?? ''),
      'pass': unescape(passMatch?.group(1) ?? ''),
    };
  }
}