import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../utils/constants.dart';

class OpenAiService {
  static final OpenAiService _instance = OpenAiService._internal();
  factory OpenAiService() => _instance;
  OpenAiService._internal();

  static const String _url   = 'https://api.openai.com/v1/chat/completions';
  static const String _model = 'gpt-4o-mini';  // visión + barato

  // ── Cabeceras ──────────────────────────────────────────────────────────────
  Map<String, String> get _headers => {
    'Content-Type':  'application/json',
    'Authorization': 'Bearer ${AppConstants.openAiApiKey}',
  };

  // ══════════════════════════════════════════════════════════════════════════
  //  1. DESCRIBIR ENTORNO — recibe bytes JPEG del ESP32-CAM
  //     Retorna descripción lista para TTS, con distancia incluida
  // ══════════════════════════════════════════════════════════════════════════
  Future<String> describirEntorno({
    required Uint8List imagenJpeg,
    double? distanciaMetros,  // viene del sensor VL53L0X
  }) async {
    final base64Img = base64Encode(imagenJpeg);

    final distanciaTexto = distanciaMetros != null
        ? 'El sensor indica que el obstáculo más cercano está a '
          '${distanciaMetros.toStringAsFixed(1)} metros.'
        : '';

    final prompt =
        'Eres Hirax, asistente para personas invidentes. '
        'Describe lo que ves en la imagen en máximo 2 oraciones, '
        'en español, de forma directa y útil para navegar con seguridad. '
        'Menciona obstáculos primero. No digas "en la imagen veo", '
        'habla directo: "Frente a ti hay...". $distanciaTexto';

    try {
      final response = await http.post(
        Uri.parse(_url),
        headers: _headers,
        body: jsonEncode({
          'model':      _model,
          'max_tokens': 120,
          'messages': [
            {
              'role': 'user',
              'content': [
                {'type': 'text',       'text': prompt},
                {
                  'type':      'image_url',
                  'image_url': {
                    'url':    'data:image/jpeg;base64,$base64Img',
                    'detail': 'low',  // más barato, suficiente para descripción
                  },
                },
              ],
            }
          ],
        }),
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['choices'][0]['message']['content'].toString().trim();
      }

      // Error de API → mensaje útil para el invidente
      return 'No pude analizar la imagen. Intenta de nuevo.';

    } catch (e) {
      return 'Sin conexión para describir el entorno.';
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  2. DESCRIBIR OBJETO — "Hirax, ¿qué objeto tengo en la mano?"
  // ══════════════════════════════════════════════════════════════════════════
  Future<String> describirObjeto({required Uint8List imagenJpeg}) async {
    final base64Img = base64Encode(imagenJpeg);

    const prompt =
        'Eres Hirax, asistente para personas invidentes. '
        'Identifica el objeto principal en la imagen. '
        'Responde en una sola oración directa en español. '
        'Ejemplo: "Tienes en la mano una botella de agua azul."';

    try {
      final response = await http.post(
        Uri.parse(_url),
        headers: _headers,
        body: jsonEncode({
          'model':      _model,
          'max_tokens': 60,
          'messages': [
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': prompt},
                {
                  'type':      'image_url',
                  'image_url': {
                    'url':    'data:image/jpeg;base64,$base64Img',
                    'detail': 'low',
                  },
                },
              ],
            }
          ],
        }),
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['choices'][0]['message']['content'].toString().trim();
      }
      return 'No pude identificar el objeto.';
    } catch (e) {
      return 'Sin conexión para identificar el objeto.';
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  3. LEER TEXTO — "Hirax, ¿qué dice esto?"
  // ══════════════════════════════════════════════════════════════════════════
  Future<String> leerTexto({required Uint8List imagenJpeg}) async {
    final base64Img = base64Encode(imagenJpeg);

    const prompt =
        'Eres Hirax, asistente para personas invidentes. '
        'Lee todo el texto visible en la imagen y repórtalo. '
        'Si no hay texto, di "No veo texto en esta imagen." '
        'Responde solo con el texto leído, sin explicaciones.';

    try {
      final response = await http.post(
        Uri.parse(_url),
        headers: _headers,
        body: jsonEncode({
          'model':      _model,
          'max_tokens': 200,
          'messages': [
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': prompt},
                {
                  'type':      'image_url',
                  'image_url': {
                    'url':    'data:image/jpeg;base64,$base64Img',
                    'detail': 'high',  // high para leer texto pequeño
                  },
                },
              ],
            }
          ],
        }),
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['choices'][0]['message']['content'].toString().trim();
      }
      return 'No pude leer el texto.';
    } catch (e) {
      return 'Sin conexión para leer texto.';
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  4. ASISTENTE CONVERSACIONAL — preguntas generales
  //     Historial de conversación para contexto
  // ══════════════════════════════════════════════════════════════════════════
  final List<Map<String, String>> _historial = [];

  Future<String> preguntar(String pregunta) async {
    // Mantener historial corto (últimas 6 interacciones)
    if (_historial.length > 12) {
      _historial.removeRange(0, 2);
    }

    _historial.add({'role': 'user', 'content': pregunta});

    try {
      final response = await http.post(
        Uri.parse(_url),
        headers: _headers,
        body: jsonEncode({
          'model':      _model,
          'max_tokens': 150,
          'messages': [
            {
              'role':    'system',
              'content': 'Eres Hirax, asistente de voz para personas invidentes. '
                         'Responde siempre en español peruano, de forma breve y clara. '
                         'Máximo 2 oraciones. Nunca uses markdown ni listas.',
            },
            ..._historial,
          ],
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data     = jsonDecode(response.body);
        final respuesta = data['choices'][0]['message']['content'].toString().trim();
        _historial.add({'role': 'assistant', 'content': respuesta});
        return respuesta;
      }
      return 'No pude responder en este momento.';
    } catch (e) {
      return 'Sin conexión para responder.';
    }
  }

  void limpiarHistorial() => _historial.clear();
}