import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../models/user_model.dart';
import '../../services/tts_service.dart';

class QrScreen extends StatefulWidget {
  final UserModel user;
  const QrScreen({super.key, required this.user});

  @override
  State<QrScreen> createState() => _QrScreenState();
}

class _QrScreenState extends State<QrScreen> {
  final _tts = TtsService();

  @override
  void initState() {
    super.initState();
    _anunciar();
  }

  Future<void> _anunciar() async {
    await _tts.hablar(
      'Mostrando tu código QR. Tu código en letras es: '
      '${widget.user.codigoVinculacion.split('').join(', ')}. '
      'Muéstraselo a tu cuidador para que lo escanee.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Mi código QR',
            style: TextStyle(color: Colors.white)),
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Muéstrale este QR a tu cuidador',
              style: TextStyle(color: Colors.grey, fontSize: 15),
            ),
            const SizedBox(height: 32),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: QrImageView(
                data: widget.user.codigoVinculacion,
                version: QrVersions.auto,
                size: 220,
              ),
            ),
            const SizedBox(height: 28),
            // Código en texto grande (accesible)
            Text(
              widget.user.codigoVinculacion,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.bold,
                letterSpacing: 12,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'O dicta este código a tu cuidador',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 40),
            // Botón repetir TTS
            TextButton.icon(
              onPressed: _anunciar,
              icon: const Icon(Icons.volume_up, color: Color(0xFF1E88E5)),
              label: const Text('Escuchar código',
                  style: TextStyle(color: Color(0xFF1E88E5))),
            ),
          ],
        ),
      ),
    );
  }
}
