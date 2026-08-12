import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../models/mensaje_model.dart';
import '../utils/constants.dart';

class MensajeService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  // Subir audio a Cloudinary y guardar mensaje en Firestore
  Future<void> enviarAudio({
    required String archivoPath,
    required String deUid,
    required String paraUid,
  }) async {
    try {
      final uri = Uri.parse(
        'https://api.cloudinary.com/v1_1/${AppConstants.cloudinaryCloudName}/upload',
      );

      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = AppConstants.cloudinaryUploadPreset
        ..fields['folder'] = 'hirax/audios'
        ..fields['resource_type'] = 'video'
        ..files.add(await http.MultipartFile.fromPath('file', archivoPath));

      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);

      print('▶ [CLOUDINARY] Status: ${response.statusCode}');

      if (response.statusCode != 200) {
        print('▶ [CLOUDINARY] Error body: ${response.body}');
        throw Exception('Cloudinary error ${response.statusCode}: ${response.body}');
      }

      final data = jsonDecode(response.body);
      final secureUrl = data['secure_url'] as String;
      print('▶ [CLOUDINARY] URL subida: $secureUrl');

      await _db.collection(AppConstants.colMensajes).add({
        'de': deUid,
        'para': paraUid,
        'tipo': 'audio',
        'url': secureUrl,
        'leido': false,
        'timestamp': Timestamp.now(),
      });
      print('▶ [FIRESTORE] Mensaje guardado OK');
    } catch (e) {
      print('▶ [CLOUDINARY] Excepción: $e');
      rethrow;
    }
  }

  // Solo mensajes NO leídos — para notificaciones en InvidenteHome
  Stream<List<MensajeModel>> escucharMensajes(String paraUid) {
    return _db
        .collection(AppConstants.colMensajes)
        .where('para', isEqualTo: paraUid)
        .where('leido', isEqualTo: false)
        .snapshots()
        .map((snap) {
          final lista = snap.docs
              .map((doc) => MensajeModel.fromMap(doc.id, doc.data()))
              .toList();
          lista.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          return lista;
        });
  }

  // TODOS los mensajes — para MensajesInvidenteScreen (sin orderBy → sin índice)
  Stream<List<MensajeModel>> escucharTodosMensajes(String paraUid) {
    return _db
        .collection(AppConstants.colMensajes)
        .where('para', isEqualTo: paraUid)
        .snapshots()
        .map((snap) {
          print('▶ [FIRESTORE] escucharTodosMensajes recibió ${snap.docs.length} docs');
          final lista = snap.docs
              .map((doc) => MensajeModel.fromMap(doc.id, doc.data()))
              .toList();
          // Ordenar por timestamp descendente en Dart
          lista.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          return lista;
        });
  }

  // Marcar mensaje como leído
  Future<void> marcarLeido(String mensajeId) async {
    await _db
        .collection(AppConstants.colMensajes)
        .doc(mensajeId)
        .update({'leido': true});
  }

  // Historial paginado
  Future<List<MensajeModel>> obtenerHistorial(String uid) async {
    final snap = await _db
        .collection(AppConstants.colMensajes)
        .where('para', isEqualTo: uid)
        .limit(20)
        .get();

    final lista = snap.docs
        .map((doc) => MensajeModel.fromMap(doc.id, doc.data()))
        .toList();
    lista.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return lista;
  }
}