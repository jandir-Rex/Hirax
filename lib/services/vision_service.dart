import 'dart:convert';
import 'package:http/http.dart' as http;
import '../utils/constants.dart';

class VisionService {
  // Analiza imagen y devuelve etiquetas crudas
  Future<Map<String, dynamic>> analizarImagen(String base64Image) async {
    final response = await http.post(
      Uri.parse('${AppConstants.googleVisionUrl}?key=${AppConstants.googleVisionApiKey}'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'requests': [
          {
            'image': {'content': base64Image},
            'features': [
              {'type': 'LABEL_DETECTION',     'maxResults': 10},
              {'type': 'TEXT_DETECTION',       'maxResults': 5},
              {'type': 'OBJECT_LOCALIZATION', 'maxResults': 10},
              {'type': 'SAFE_SEARCH_DETECTION'},
            ],
          }
        ]
      }),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final result = data['responses'][0];

      // Extraer etiquetas
      final labels = (result['labelAnnotations'] as List? ?? [])
          .map((l) => l['description'] as String)
          .toList();

      // Extraer texto detectado
      final textos = (result['textAnnotations'] as List? ?? [])
          .take(3)
          .map((t) => t['description'] as String)
          .toList();

      // Extraer objetos
      final objetos = (result['localizedObjectAnnotations'] as List? ?? [])
          .map((o) => o['name'] as String)
          .toSet()
          .toList();

      return {
        'labels':   labels,
        'textos':   textos,
        'objetos':  objetos,
        'exitoso':  true,
      };
    } else {
      return {'exitoso': false, 'error': response.body};
    }
  }
}