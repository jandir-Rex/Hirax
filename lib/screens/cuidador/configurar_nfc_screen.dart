// lib/screens/cuidador/configurar_nfc_screen.dart
//
// Pantalla del rol cuidador para "grabar" el tag NFC (NTAG215) que luego
// el invidente usará como disparador físico alterno (tocar el mango del
// bastón con el celular) para reintentar el envío de credenciales WiFi
// por BLE. Se hace una sola vez por bastón, no hace falta repetirlo.

import 'package:flutter/material.dart';
import '../../services/nfc_service.dart';

class ConfigurarNfcScreen extends StatefulWidget {
  const ConfigurarNfcScreen({super.key});

  @override
  State<ConfigurarNfcScreen> createState() => _ConfigurarNfcScreenState();
}

class _ConfigurarNfcScreenState extends State<ConfigurarNfcScreen> {
  final _nfc = NfcService();

  bool _escribiendo = false;
  bool _exito = false;
  String? _error;

  Future<void> _escribirTag() async {
    setState(() {
      _escribiendo = true;
      _error = null;
      _exito = false;
    });

    await _nfc.escribirTagVinculacion(
      onExito: () {
        if (!mounted) return;
        setState(() {
          _escribiendo = false;
          _exito = true;
        });
      },
      onError: (mensaje) {
        if (!mounted) return;
        setState(() {
          _escribiendo = false;
          _error = mensaje;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Configurar tag NFC',
            style: TextStyle(color: Colors.white)),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const Icon(Icons.nfc, color: Color(0xFF1E88E5), size: 64),
            const SizedBox(height: 16),
            const Text(
              'Pega el tag NFC (NTAG215) en el mango del bastón. '
              'Esto solo se hace una vez.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 14),
            ),
            const SizedBox(height: 28),

            if (_exito)
              _resultado(
                icono: Icons.check_circle,
                color: Colors.green,
                titulo: '¡Tag configurado!',
                subtitulo: 'Ya puedes pegarlo al bastón. El invidente podrá '
                    'tocarlo con su celular para reconectar el WiFi.',
              )
            else if (_error != null)
              _resultado(
                icono: Icons.error_outline,
                color: Colors.red,
                titulo: 'No se pudo escribir',
                subtitulo: _error!,
              )
            else
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.grey.shade800),
                ),
                child: Column(
                  children: [
                    if (_escribiendo) ...[
                      const CircularProgressIndicator(color: Color(0xFF1E88E5)),
                      const SizedBox(height: 16),
                      const Text(
                        'Acerca el tag NFC a la parte trasera del celular…',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white),
                      ),
                    ] else
                      const Text(
                        'Presiona el botón y luego acerca el tag NFC '
                        'al celular para grabarlo.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                  ],
                ),
              ),

            const SizedBox(height: 28),

            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: _escribiendo ? null : _escribirTag,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E88E5),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  _exito ? 'Grabar otro tag' : 'Grabar tag',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultado({
    required IconData icono,
    required Color color,
    required String titulo,
    required String subtitulo,
  }) {
    return Column(
      children: [
        Icon(icono, color: color, size: 56),
        const SizedBox(height: 12),
        Text(titulo,
            style: TextStyle(
                color: color, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text(subtitulo,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey, fontSize: 13)),
      ],
    );
  }
}