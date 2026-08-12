import 'package:cloud_firestore/cloud_firestore.dart';

class MensajeModel {
  final String id;
  final String de;
  final String para;
  final String tipo; // 'audio' | 'texto'
  final String url;
  final bool leido;
  final DateTime timestamp;

  MensajeModel({
    required this.id,
    required this.de,
    required this.para,
    required this.tipo,
    this.url = '',
    this.leido = false,
    required this.timestamp,
  });

  factory MensajeModel.fromMap(String id, Map<String, dynamic> data) {
    return MensajeModel(
      id: id,
      de: data['de'] ?? '',
      para: data['para'] ?? '',
      tipo: data['tipo'] ?? 'texto',
      url: data['url'] ?? '',
      leido: data['leido'] ?? false,
      timestamp: (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'de': de,
      'para': para,
      'tipo': tipo,
      'url': url,
      'leido': leido,
      'timestamp': Timestamp.fromDate(timestamp),
    };        
  } 
}     
