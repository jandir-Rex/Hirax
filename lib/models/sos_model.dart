import 'package:cloud_firestore/cloud_firestore.dart';

class SosModel {
  final String id;
  final String uid;
  final double lat;
  final double lng;
  final double accuracy;     // precisión GPS en metros
  final String atendidoPor;
  final DateTime timestamp;

  SosModel({
    required this.id,
    required this.uid,
    required this.lat,
    required this.lng,
    this.accuracy    = 20.0, // fallback razonable si el campo no existe
    this.atendidoPor = '',
    required this.timestamp,
  });

  factory SosModel.fromMap(String id, Map<String, dynamic> data) {
    return SosModel(
      id:           id,
      uid:          data['uid']          ?? '',
      lat:          (data['lat']         ?? 0).toDouble(),
      lng:          (data['lng']         ?? 0).toDouble(),
      accuracy:     (data['accuracy']    ?? 20).toDouble(),
      atendidoPor:  data['atendidoPor']  ?? '',
      timestamp:    (data['timestamp']   as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'uid':         uid,
      'lat':         lat,
      'lng':         lng,
      'accuracy':    accuracy,
      'atendidoPor': atendidoPor,
      'timestamp':   Timestamp.fromDate(timestamp),
    };
  }

  /// Copia con campos modificados — útil para tests y actualizaciones parciales
  SosModel copyWith({
    String?   id,
    String?   uid,
    double?   lat,
    double?   lng,
    double?   accuracy,
    String?   atendidoPor,
    DateTime? timestamp,
  }) {
    return SosModel(
      id:           id           ?? this.id,
      uid:          uid          ?? this.uid,
      lat:          lat          ?? this.lat,
      lng:          lng          ?? this.lng,
      accuracy:     accuracy     ?? this.accuracy,
      atendidoPor:  atendidoPor  ?? this.atendidoPor,
      timestamp:    timestamp    ?? this.timestamp,
    );
  }
}